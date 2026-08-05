"""Tests for the metrics module (pure Python, no GPU)."""

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent.parent))

import pytest

from xavier_lite.metrics import InferenceMetrics, _percentile, render_prometheus


class TestPercentile:
    """Percentile helper (no numpy dependency)."""

    def test_empty(self):
        assert _percentile([], 50) == 0.0

    def test_single_value(self):
        assert _percentile([42.0], 50) == 42.0
        assert _percentile([42.0], 99) == 42.0

    def test_two_values(self):
        assert _percentile([1.0, 2.0], 50) == 1.5

    def test_many_values(self):
        values = list(range(100))
        p50 = _percentile(values, 50)
        p99 = _percentile(values, 99)
        assert 49 <= p50 <= 51
        assert 98 <= p99 <= 100


class TestInferenceMetrics:
    """InferenceMetrics thread-safe collector."""

    def test_initial_snapshot(self):
        m = InferenceMetrics()
        snap = m.snapshot()
        assert snap["total_requests"] == 0
        assert snap["total_tokens_generated"] == 0
        assert snap["uptime_s"] >= 0

    def test_record_request(self):
        m = InferenceMetrics()
        m.record_request(prompt_tokens=10, generated_tokens=50, duration_s=1.5)
        m.record_request(prompt_tokens=20, generated_tokens=30, duration_s=2.0)
        snap = m.snapshot()
        assert snap["total_requests"] == 2
        assert snap["total_prefill_tokens"] == 30
        assert snap["total_tokens_generated"] == 80
        assert snap["avg_request_duration_s"] == 1.75

    def test_record_token_latency(self):
        m = InferenceMetrics()
        for lat in [10.0, 20.0, 30.0, 40.0, 50.0]:
            m.record_token_latency(lat)
        snap = m.snapshot()
        assert snap["p50_token_latency_ms"] == 30.0
        assert snap["p99_token_latency_ms"] <= 50.0

    def test_record_batch_size(self):
        m = InferenceMetrics()
        for bs in [1, 2, 3, 4]:
            m.record_batch_size(bs)
        snap = m.snapshot()
        assert snap["avg_batch_size"] == 2.5

    def test_thread_safety(self):
        """Concurrent record_request calls don't corrupt the counter."""
        import threading
        m = InferenceMetrics()
        def worker():
            for _ in range(100):
                m.record_request(1, 1, 0.01)
        threads = [threading.Thread(target=worker) for _ in range(8)]
        for t in threads: t.start()
        for t in threads: t.join()
        snap = m.snapshot()
        assert snap["total_requests"] == 800

    def test_rates_positive(self):
        m = InferenceMetrics()
        time.sleep(0.05)
        m.record_request(10, 100, 0.5)
        snap = m.snapshot()
        assert snap["requests_per_min"] > 0
        assert snap["tokens_per_min"] > 0


class TestPrometheusFormat:
    """render_prometheus produces valid text-format metrics."""

    def test_render_basic(self):
        out = render_prometheus({"foo": 42, "bar": 3.14})
        assert "# TYPE xavier_lite_foo gauge" in out
        assert "xavier_lite_foo 42" in out
        assert "xavier_lite_bar 3.14" in out

    def test_render_empty(self):
        out = render_prometheus({})
        assert out == "" or out == "\n"


if __name__ == "__main__":
    sys.exit(pytest.main([__file__, "-v", "-W", "ignore"]))
