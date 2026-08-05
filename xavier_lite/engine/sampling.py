"""Token sampling for xavier_lite.

Implements standard sampling strategies: greedy, top-k, top-p (nucleus),
and temperature scaling. All operations are pure PyTorch — no CUDA kernels
needed (sampling is lightweight compared to GEMM/attention).
"""

import torch
import torch.nn.functional as F
from typing import Optional


def sample_token(
    logits: torch.Tensor,
    temperature: float = 1.0,
    top_k: int = 0,
    top_p: float = 1.0,
    greedy: bool = False,
) -> int:
    """Sample one token from a logits vector.

    Args:
        logits: [vocab_size] float tensor (raw logits, NOT softmaxed)
        temperature: Sampling temperature. 0.0 or values <= 0 → greedy.
            1.0 = no change. Higher = more random.
        top_k: Keep only top-k tokens with highest probability.
            0 = no top-k filtering.
        top_p: Keep smallest set of tokens whose cumulative probability
            >= top_p (nucleus sampling). 1.0 = no top-p filtering.
        greedy: If True, always return argmax (overrides temperature/top_k/top_p).

    Returns:
        Sampled token ID (int).
    """
    if greedy or temperature <= 0.0:
        return int(logits.argmax().item())

    scaled = logits / temperature

    if top_k > 0:
        k = min(top_k, scaled.size(-1))
        kth_vals = torch.kthvalue(scaled, k).values
        scaled = torch.where(scaled < kth_vals, torch.full_like(scaled, float("-inf")), scaled)

    probs = F.softmax(scaled, dim=-1)

    if top_p < 1.0:
        sorted_probs, sorted_idx = torch.sort(probs, descending=True)
        cumulative = torch.cumsum(sorted_probs, dim=-1)
        sorted_mask = cumulative > top_p
        sorted_mask[..., 1:] = sorted_mask[..., :-1].clone()
        sorted_mask[..., 0] = False
        keep = torch.zeros_like(probs, dtype=torch.bool)
        keep.scatter_(-1, sorted_idx, ~sorted_mask)
        probs = torch.where(keep, probs, torch.zeros_like(probs))
        probs = probs / probs.sum()

    token_id = int(torch.multinomial(probs, num_samples=1).item())
    return token_id


def batched_sample(
    logits: torch.Tensor,
    temperatures: torch.Tensor,
    top_ks: torch.Tensor,
    top_ps: torch.Tensor,
) -> torch.Tensor:
    """Sample one token per slot from a [batch, vocab] logits tensor.

    Args:
        logits: [batch, vocab_size] float tensor
        temperatures: [batch] float — per-slot temperature
        top_ks: [batch] long — per-slot top-k (0 = disabled)
        top_ps: [batch] float — per-slot top-p (1.0 = disabled)

    Returns:
        [batch] long tensor of sampled token IDs
    """
    batch_size = logits.size(0)
    tokens = torch.empty(batch_size, dtype=torch.long, device=logits.device)
    for i in range(batch_size):
        tokens[i] = sample_token(
            logits[i],
            temperature=float(temperatures[i].item()),
            top_k=int(top_ks[i].item()),
            top_p=float(top_ps[i].item()),
        )
    return tokens
