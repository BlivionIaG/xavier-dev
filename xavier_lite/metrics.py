"""Lightweight metrics for xavier_lite.

Tracks inference throughput, latency, and scheduler stats in-process.
Exposed via the /metrics endpoint when run with the HTTP server.
"""

import time
import threading
from collections import deque
from dataclasses import dataclass, field
from typing import Dict, List


@dataclass
class InferenceMetrics:
    """Aggregate metrics for the inference server."""

    total_requests: int = 0
    total_tokens_generated: int = 0
    total_prefill_tokens: int = 0
    request_durations: deque = field(default_factory=lambda: deque(maxlen=100))
    per_token_latencies: deque = field(default_factory=lambda: deque(maxlen=1000))
    batch_sizes: deque = field(default_factory=lambda: deque(maxlen=1000))
    start_time: float = field(default_factory=time.time)
    _lock: threading.Lock = field(default_factory=threading.Lock)

    def record_request(self, prompt_tokens: int, generated_tokens: int, duration_s: float) -> None:
        with self._lock:
            self.total_requests += 1
            self.total_prefill_tokens += prompt_tokens
            self.total_tokens_generated += generated_tokens
            self.request_durations.append(duration_s)

    def record_token_latency(self, latency_ms: float) -> None:
        with self._lock:
            self.per_token_latencies.append(latency_ms)

    def record_batch_size(self, size: int) -> None:
        with self._lock:
            self.batch_sizes.append(size)

    def snapshot(self) -> Dict:
        with self._lock:
            uptime_s = time.time() - self.start_time
            durations = list(self.request_durations)
            latencies = list(self.per_token_latencies)
            batches = list(self.batch_sizes)
            avg_duration = sum(durations) / len(durations) if durations else 0.0
            p50_latency = _percentile(latencies, 50) if latencies else 0.0
            p99_latency = _percentile(latencies, 99) if latencies else 0.0
            avg_batch = sum(batches) / len(batches) if batches else 0.0
            return {
                "uptime_s": round(uptime_s, 1),
                "total_requests": self.total_requests,
                "total_prefill_tokens": self.total_prefill_tokens,
                "total_tokens_generated": self.total_tokens_generated,
                "avg_request_duration_s": round(avg_duration, 3),
                "p50_token_latency_ms": round(p50_latency, 2),
                "p99_token_latency_ms": round(p99_latency, 2),
                "avg_batch_size": round(avg_batch, 2),
                "requests_per_min": round(self.total_requests / max(uptime_s / 60, 1e-6), 2),
                "tokens_per_min": round(self.total_tokens_generated / max(uptime_s / 60, 1e-6), 2),
            }


def _percentile(values: List[float], p: int) -> float:
    """Simple percentile (no numpy dependency)."""
    if not values:
        return 0.0
    sorted_vals = sorted(values)
    k = (len(sorted_vals) - 1) * (p / 100.0)
    f = int(k)
    c = min(f + 1, len(sorted_vals) - 1)
    if f == c:
        return sorted_vals[f]
    return sorted_vals[f] + (sorted_vals[c] - sorted_vals[f]) * (k - f)


def render_prometheus(metrics: Dict) -> str:
    """Render metrics in Prometheus text format (for /metrics endpoint)."""
    lines = []
    for key, value in metrics.items():
        lines.append(f"# TYPE xavier_lite_{key} gauge")
        lines.append(f"xavier_lite_{key} {value}")
    return "\n".join(lines) + "\n"
