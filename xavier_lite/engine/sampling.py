"""Token sampling for xavier_lite.

Implements standard sampling strategies: greedy, top-k, top-p (nucleus),
temperature scaling, OpenAI-style repetition penalty (presence + frequency),
and optional seeding for reproducibility. All operations are pure PyTorch
\u2014 no CUDA kernels needed (sampling is lightweight compared to GEMM/attention).
"""

from typing import List, Optional

import torch
import torch.nn.functional as F


def apply_repetition_penalty(
    logits: torch.Tensor,
    generated_tokens: List[int],
    presence_penalty: float = 0.0,
    frequency_penalty: float = 0.0,
) -> torch.Tensor:
    """Apply OpenAI-style repetition penalty to logits.

    - presence_penalty: subtract from logits of tokens that have appeared at
      least once. Positive values discourage the model from re-using tokens.
    - frequency_penalty: subtract (count * penalty) from logits of repeated
      tokens. Positive values suppress tokens that have appeared multiple times.

    Returns a new logits tensor (input is not mutated).
    """
    if not generated_tokens or (presence_penalty == 0.0 and frequency_penalty == 0.0):
        return logits

    logits = logits.clone()
    token_counts: dict = {}
    for t in generated_tokens:
        token_counts[t] = token_counts.get(t, 0) + 1

    vocab_size = logits.size(-1)
    for token_id, count in token_counts.items():
        if 0 <= token_id < vocab_size:
            if presence_penalty != 0.0:
                logits[..., token_id] -= presence_penalty
            if frequency_penalty != 0.0:
                logits[..., token_id] -= frequency_penalty * count

    return logits


def sample_token(
    logits: torch.Tensor,
    temperature: float = 1.0,
    top_k: int = 0,
    top_p: float = 1.0,
    greedy: bool = False,
    seed: Optional[int] = None,
    presence_penalty: float = 0.0,
    frequency_penalty: float = 0.0,
    generated_tokens: Optional[List[int]] = None,
    logit_bias: Optional[dict] = None,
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
        seed: Optional random seed for reproducibility. Sets torch.manual_seed.
        presence_penalty: OpenAI-style presence penalty (0.0 = disabled).
        frequency_penalty: OpenAI-style frequency penalty (0.0 = disabled).
        generated_tokens: Tokens already generated in this sequence (for
            repetition penalty). None or empty list disables penalty.
        logit_bias: dict mapping token_id -> bias value. Added to the
            matching logit before sampling. OpenAI range -100 to 100;
            -100 effectively bans the token, 100 effectively forces it.
            None or empty dict disables.

    Returns:
        Sampled token ID (int).
    """
    if seed is not None:
        torch.manual_seed(seed)

    if presence_penalty != 0.0 or frequency_penalty != 0.0:
        logits = apply_repetition_penalty(
            logits, generated_tokens or [], presence_penalty, frequency_penalty
        )

    if logit_bias:
        for token_id, bias in logit_bias.items():
            tid = int(token_id)
            if 0 <= tid < logits.size(-1):
                logits[tid] = logits[tid] + bias

    if greedy or temperature <= 0.0:
        return int(logits.argmax().item())

    scaled = logits / temperature

    if top_k > 0:
        k = min(top_k, scaled.size(-1))
        threshold = torch.topk(scaled, k).values[..., -1]
        scaled = torch.where(scaled < threshold, torch.full_like(scaled, float("-inf")), scaled)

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
    seeds: Optional[torch.Tensor] = None,
    presence_penalties: Optional[torch.Tensor] = None,
    frequency_penalties: Optional[torch.Tensor] = None,
    generated_tokens_per_slot: Optional[List[List[int]]] = None,
    logit_biases_per_slot: Optional[List[Optional[dict]]] = None,
) -> torch.Tensor:
    """Sample one token per slot from a [batch, vocab] logits tensor.

    Args:
        logits: [batch, vocab_size] float tensor
        temperatures: [batch] float — per-slot temperature
        top_ks: [batch] long — per-slot top-k (0 = disabled)
        top_ps: [batch] float — per-slot top-p (1.0 = disabled)
        seeds: [batch] long — per-slot random seed (-1 = no seed)
        presence_penalties: [batch] float — per-slot presence penalty (0.0 = disabled)
        frequency_penalties: [batch] float — per-slot frequency penalty (0.0 = disabled)
        generated_tokens_per_slot: list of [batch] token-id lists, for repetition penalty
        logit_biases_per_slot: list of [batch] dicts (token_id -> bias) or None

    Returns:
        [batch] long tensor of sampled token IDs
    """
    batch_size = logits.size(0)
    tokens = torch.empty(batch_size, dtype=torch.long, device=logits.device)
    for i in range(batch_size):
        seed = int(seeds[i].item()) if seeds is not None else None
        if seed is not None and seed < 0:
            seed = None
        pp = float(presence_penalties[i].item()) if presence_penalties is not None else 0.0
        fp = float(frequency_penalties[i].item()) if frequency_penalties is not None else 0.0
        gen_tokens = generated_tokens_per_slot[i] if generated_tokens_per_slot else None
        lb = logit_biases_per_slot[i] if logit_biases_per_slot else None
        tokens[i] = sample_token(
            logits[i],
            temperature=float(temperatures[i].item()),
            top_k=int(top_ks[i].item()),
            top_p=float(top_ps[i].item()),
            seed=seed,
            presence_penalty=pp,
            frequency_penalty=fp,
            generated_tokens=gen_tokens,
            logit_bias=lb,
        )
    return tokens
