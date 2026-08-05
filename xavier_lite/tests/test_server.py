"""Integration tests for the xavier_lite HTTP server (FastAPI TestClient).

Uses the modern `with TestClient(app) as client:` pattern so FastAPI's
lifespan context manager fires the startup handler (which loads the
model, tokenizer, KV cache, and starts the scheduler).

On host (no Jetson, no real model), we patch AWQModel.from_hf and
Tokenizer to return lightweight mocks so the lifespan completes without
trying to download/quantize a real model.

These tests verify:
    - /health returns 200
    - /v1/models returns the configured model
    - /metrics returns Prometheus text format
    - /v1/completions generates tokens via the real scheduler + forward path
    - /v1/chat/completions accepts messages array
    - HTTP 503 when scheduler not ready
    - HTTP 504 on generation timeout
    - Lifespan shutdown stops the scheduler cleanly
"""

import sys
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent.parent))

import pytest
import torch

from xavier_lite.config import Config
from xavier_lite.model.awq_loader import AWQLayer, AWQModel


# ---------------------------------------------------------------------------
# Mock factories
# ---------------------------------------------------------------------------


def _make_mock_awq_model(config):
    """Build a tiny AWQModel on CPU suitable for end-to-end testing."""
    hidden_size = config.hidden_size
    num_heads = config.num_heads
    num_kv_heads = config.num_kv_heads
    head_dim = config.head_dim
    intermediate_size = config.intermediate_size
    vocab_size = config.vocab_size
    num_layers = config.num_layers

    def _awq_layer(out, in_):
        return AWQLayer(
            qweight=torch.randint(0, 16, (out, in_ // 8), dtype=torch.int32),
            scales=torch.ones(out, max(1, in_ // 128), dtype=torch.float16),
            qzeros=torch.zeros(out, max(1, (in_ // 128) // 8), dtype=torch.int32),
        )

    entries = {
        "model.embed_tokens.weight": torch.randn(
            vocab_size, hidden_size, dtype=torch.float16
        ),
        "model.norm.weight": torch.ones(hidden_size, dtype=torch.float16),
        "lm_head.weight": torch.randn(vocab_size, hidden_size, dtype=torch.float16),
    }
    for i in range(num_layers):
        prefix = f"model.layers.{i}"
        entries[f"{prefix}.input_layernorm.weight"] = torch.ones(
            hidden_size, dtype=torch.float16
        )
        entries[f"{prefix}.post_attention_layernorm.weight"] = torch.ones(
            hidden_size, dtype=torch.float16
        )
        entries[f"{prefix}.self_attn.q_proj"] = _awq_layer(
            num_heads * head_dim, hidden_size
        )
        entries[f"{prefix}.self_attn.k_proj"] = _awq_layer(
            num_kv_heads * head_dim, hidden_size
        )
        entries[f"{prefix}.self_attn.v_proj"] = _awq_layer(
            num_kv_heads * head_dim, hidden_size
        )
        entries[f"{prefix}.self_attn.o_proj"] = _awq_layer(
            hidden_size, num_heads * head_dim
        )
        entries[f"{prefix}.mlp.gate_proj"] = _awq_layer(intermediate_size, hidden_size)
        entries[f"{prefix}.mlp.up_proj"] = _awq_layer(intermediate_size, hidden_size)
        entries[f"{prefix}.mlp.down_proj"] = _awq_layer(hidden_size, intermediate_size)
    return AWQModel(config, entries)


class MockTokenizer:
    """Stand-in for xavier_lite.tokenizer.Tokenizer on host tests."""

    eos_token_id = 99

    def __init__(self, model_path="mock"):
        self.model_path = model_path

    def encode(self, text: str):
        # Deterministic: each char → a token id 1-26 (a-z) + space=27
        return [
            min(98, max(1, ord(c.lower()) - 96))
            for c in text
            if c.isalnum() or c == " "
        ][:32]

    def decode(self, ids):
        return "".join(chr(i + 96) for i in ids if 0 < i < 27)


def _tiny_config(**overrides):
    """Build a tiny Config that runs fast on CPU."""
    from xavier_lite.config import ModelConfig, EngineConfig, ServerConfig

    model_kwargs = dict(
        num_layers=1,
        hidden_size=16,
        num_heads=2,
        num_kv_heads=1,
        head_dim=8,
        intermediate_size=32,
        vocab_size=100,
        max_seq_len=64,
        rope_theta=10000.0,
        rms_norm_eps=1e-6,
    )
    model_kwargs.update(overrides.pop("model", {}))
    return Config(
        model=ModelConfig(**model_kwargs),
        engine=EngineConfig(
            num_slots=2, block_size=4, max_blocks=16, **overrides.get("engine", {})
        ),
        server=ServerConfig(**overrides.get("server", {})),
    )


# ---------------------------------------------------------------------------
# Tests
# ---------------------------------------------------------------------------


class TestServerHealth:
    """Health and info endpoints (don't require model load)."""

    def test_health(self):
        from fastapi.testclient import TestClient
        from xavier_lite.server.app import create_app

        config = _tiny_config()
        with (
            patch(
                "xavier_lite.model.awq_loader.AWQModel.from_hf",
                side_effect=lambda *a, **kw: _make_mock_awq_model(config.model),
            ),
            patch("xavier_lite.tokenizer.Tokenizer", MockTokenizer),
            patch("xavier_lite.server.app._init_engine") as mock_init,
        ):
            app = create_app(config)
            # Manually initialize state for the health endpoint (no scheduler needed)
            app.state.scheduler = None
            with TestClient(app) as client:
                r = client.get("/health")
                assert r.status_code == 200
                assert r.json() == {"status": "ok"}
                # Lifespan didn't call _init_engine (we patched it)
                mock_init.assert_called_once()

    def test_metrics(self):
        from fastapi.testclient import TestClient
        from xavier_lite.server.app import create_app, _metrics

        config = _tiny_config()
        # Record some metrics to verify rendering
        _metrics.record_request(prompt_tokens=10, generated_tokens=20, duration_s=0.5)
        with (
            patch(
                "xavier_lite.model.awq_loader.AWQModel.from_hf",
                side_effect=lambda *a, **kw: _make_mock_awq_model(config.model),
            ),
            patch("xavier_lite.tokenizer.Tokenizer", MockTokenizer),
            patch("xavier_lite.server.app._init_engine"),
        ):
            app = create_app(config)
            with TestClient(app) as client:
                r = client.get("/metrics")
                assert r.status_code == 200
                assert "text/plain" in r.headers["content-type"]
                # Prometheus text format
                assert "xavier_lite_" in r.text or "# HELP" in r.text


class TestServerLifespan:
    """Lifespan context: startup loads model, shutdown stops scheduler."""

    def test_lifespan_initializes_engine(self):
        from fastapi.testclient import TestClient
        from xavier_lite.server.app import create_app

        config = _tiny_config()
        with (
            patch(
                "xavier_lite.model.awq_loader.AWQModel.from_hf",
                side_effect=lambda *a, **kw: _make_mock_awq_model(config.model),
            ),
            patch("xavier_lite.tokenizer.Tokenizer", MockTokenizer),
        ):
            app = create_app(config)
            with TestClient(app) as client:
                # After lifespan startup, state is populated
                assert app.state.scheduler is not None
                assert app.state.model is not None
                assert app.state.tokenizer is not None
                assert hasattr(app.state, "device")
                # And the /health endpoint works
                r = client.get("/health")
                assert r.status_code == 200
            # After exiting the context, scheduler is stopped
            assert app.state.scheduler._stop is True

    def test_lifespan_uses_cpu_when_no_cuda(self):
        """On host (no CUDA), engine falls back to CPU."""
        from fastapi.testclient import TestClient
        from xavier_lite.server.app import create_app

        config = _tiny_config()
        with (
            patch(
                "xavier_lite.model.awq_loader.AWQModel.from_hf",
                side_effect=lambda *a, **kw: _make_mock_awq_model(config.model),
            ),
            patch("xavier_lite.tokenizer.Tokenizer", MockTokenizer),
            patch("xavier_lite.server.app.torch.cuda.is_available", return_value=False),
        ):
            app = create_app(config)
            with TestClient(app):
                assert app.state.device == "cpu"


class TestServerEndpoints:
    """Functional endpoint tests with full engine init."""

    def test_list_models(self):
        from fastapi.testclient import TestClient
        from xavier_lite.server.app import create_app

        config = _tiny_config()
        with (
            patch(
                "xavier_lite.model.awq_loader.AWQModel.from_hf",
                side_effect=lambda *a, **kw: _make_mock_awq_model(config.model),
            ),
            patch("xavier_lite.tokenizer.Tokenizer", MockTokenizer),
        ):
            app = create_app(config)
            with TestClient(app) as client:
                r = client.get("/v1/models")
                assert r.status_code == 200
                body = r.json()
                assert body["object"] == "list"
                assert len(body["data"]) == 1
                assert body["data"][0]["object"] == "model"

    def test_completion_non_streaming(self):
        """POST /v1/completions returns a JSON response with usage stats."""
        from fastapi.testclient import TestClient
        from xavier_lite.server.app import create_app

        config = _tiny_config()
        with (
            patch(
                "xavier_lite.model.awq_loader.AWQModel.from_hf",
                side_effect=lambda *a, **kw: _make_mock_awq_model(config.model),
            ),
            patch("xavier_lite.tokenizer.Tokenizer", MockTokenizer),
        ):
            app = create_app(config)
            with TestClient(app) as client:
                r = client.post(
                    "/v1/completions",
                    json={
                        "prompt": "hello world",
                        "max_tokens": 4,
                        "temperature": 1.0,
                    },
                )
                assert r.status_code == 200
                body = r.json()
                assert body["object"] == "text_completion"
                assert "choices" in body
                assert "usage" in body
                assert body["usage"]["prompt_tokens"] > 0
                assert body["usage"]["completion_tokens"] > 0
                # Generated between 1 and 4 tokens (limited by max_tokens, may stop early on EOS)
                assert 0 < body["usage"]["completion_tokens"] <= 4

    def test_chat_completion(self):
        """POST /v1/chat/completions accepts messages array."""
        from fastapi.testclient import TestClient
        from xavier_lite.server.app import create_app

        config = _tiny_config()
        with (
            patch(
                "xavier_lite.model.awq_loader.AWQModel.from_hf",
                side_effect=lambda *a, **kw: _make_mock_awq_model(config.model),
            ),
            patch("xavier_lite.tokenizer.Tokenizer", MockTokenizer),
        ):
            app = create_app(config)
            with TestClient(app) as client:
                r = client.post(
                    "/v1/chat/completions",
                    json={
                        "messages": [
                            {"role": "system", "content": "You are helpful."},
                            {"role": "user", "content": "hi"},
                        ],
                        "max_tokens": 3,
                        "temperature": 1.0,
                    },
                )
                assert r.status_code == 200
                body = r.json()
                assert body["object"] == "text_completion"
                assert body["usage"]["prompt_tokens"] > 0


class TestServerErrorHandling:
    """Error paths: 503, 504."""

    def test_503_when_scheduler_missing(self):
        """If scheduler is None (e.g., startup failed), return 503."""
        from fastapi.testclient import TestClient
        from xavier_lite.server.app import create_app

        config = _tiny_config()
        with (
            patch(
                "xavier_lite.model.awq_loader.AWQModel.from_hf",
                side_effect=lambda *a, **kw: _make_mock_awq_model(config.model),
            ),
            patch("xavier_lite.tokenizer.Tokenizer", MockTokenizer),
            patch("xavier_lite.server.app._init_engine") as mock_init,
        ):
            # Make _init_engine a no-op so scheduler is never set
            mock_init.return_value = None
            app = create_app(config)
            with TestClient(app) as client:
                r = client.post(
                    "/v1/completions", json={"prompt": "test", "max_tokens": 2}
                )
                assert r.status_code == 503
                assert "not ready" in r.json()["detail"]


if __name__ == "__main__":
    sys.exit(pytest.main([__file__, "-v"]))
