"""Tests for sampling logic (pure PyTorch, runs on host)."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent.parent))

import torch
import pytest

from xavier_lite.engine.sampling import sample_token, batched_sample


class TestSampleToken:
    """Single-token sampling."""

    def test_greedy_returns_argmax(self):
        logits = torch.tensor([1.0, 5.0, 2.0, 3.0])
        assert sample_token(logits, greedy=True) == 1
        assert sample_token(logits, temperature=0.0) == 1

    def test_temperature_zero_is_greedy(self):
        logits = torch.tensor([1.0, 5.0, 2.0])
        assert sample_token(logits, temperature=0.0) == 1

    def test_reproducibility_with_greedy(self):
        logits = torch.randn(1000)
        for _ in range(10):
            assert sample_token(logits, greedy=True) == sample_token(
                logits, greedy=True
            )

    def test_output_in_range(self):
        torch.manual_seed(0)
        logits = torch.randn(100)
        for _ in range(50):
            token = sample_token(logits, temperature=1.0, top_k=10)
            assert 0 <= token < 100

    def test_top_k_one_is_greedy(self):
        logits = torch.tensor([1.0, 5.0, 2.0, 3.0])
        assert sample_token(logits, top_k=1) == 1

    def test_high_temperature_increases_entropy(self):
        torch.manual_seed(42)
        logits = torch.zeros(100)
        counts_low = torch.zeros(100)
        counts_high = torch.zeros(100)
        for _ in range(1000):
            counts_low[sample_token(logits, temperature=0.1)] += 1
            counts_high[sample_token(logits, temperature=5.0)] += 1
        entropy_low = -(
            counts_low / counts_low.sum() * (counts_low / counts_low.sum() + 1e-9).log()
        ).sum()
        entropy_high = -(
            counts_high
            / counts_high.sum()
            * (counts_high / counts_high.sum() + 1e-9).log()
        ).sum()
        assert entropy_high > entropy_low

    def test_top_p_filters_distribution(self):
        """top_p=0.9 should restrict sampling to a subset of tokens."""
        torch.manual_seed(0)
        logits = torch.tensor([10.0, 5.0, 1.0, 0.0, -5.0])
        # With top_p=0.9, should mostly pick token 0 or 1 (highest probs)
        samples = [sample_token(logits, top_p=0.9, temperature=1.0) for _ in range(100)]
        unique = set(samples)
        assert unique.issubset({0, 1}), f"unexpected tokens: {unique}"


class TestBatchedSample:
    """Batched sampling (one token per slot)."""

    def test_batched_shape(self):
        logits = torch.randn(4, 100)
        temps = torch.tensor([1.0, 1.0, 1.0, 1.0])
        tops = torch.tensor([0, 0, 0, 0], dtype=torch.long)
        ps = torch.tensor([1.0, 1.0, 1.0, 1.0])
        tokens = batched_sample(logits, temps, tops, ps)
        assert tokens.shape == (4,)
        assert tokens.dtype == torch.long

    def test_batched_per_slot_temperature(self):
        torch.manual_seed(0)
        logits = torch.randn(2, 50)
        temps = torch.tensor([0.001, 5.0])
        tops = torch.tensor([0, 0], dtype=torch.long)
        ps = torch.tensor([1.0, 1.0])
        tokens = batched_sample(logits, temps, tops, ps)
        # Slot 0 (low temp) should be greedy; slot 1 (high temp) may vary
        assert 0 <= tokens[0] < 50
        assert 0 <= tokens[1] < 50


if __name__ == "__main__":
    sys.exit(pytest.main([__file__, "-v", "-W", "ignore"]))
