"""Continuous batching scheduler.

Manages multiple concurrent request slots, each with its own generation state.
Runs forward pass for all active slots in a single batched call.
"""

import asyncio
import time
import uuid
from dataclasses import dataclass, field
from typing import List, Optional, Dict, Any
from enum import Enum

import torch


class SlotState(Enum):
    EMPTY = "empty"
    PREFILL = "prefill"  # Processing input prompt
    DECODE = "decode"    # Generating tokens
    FINISHED = "finished"


@dataclass
class GenerationRequest:
    """A single generation request from a user."""
    request_id: str
    prompt_tokens: List[int]  # Input token IDs
    max_new_tokens: int = 2048
    temperature: float = 0.7
    top_p: float = 0.9
    top_k: int = 40
    stop_tokens: List[int] = field(default_factory=list)
    # Output
    generated_tokens: List[int] = field(default_factory=list)
    finish_reason: Optional[str] = None  # "stop", "length", "eos"
    # Callback for streaming
    on_token: Optional[Any] = None  # async callable(token_id: int)


@dataclass
class Slot:
    """A single generation slot in the scheduler."""
    slot_id: int
    state: SlotState = SlotState.EMPTY
    request: Optional[GenerationRequest] = None
    # Position in the sequence (for RoPE)
    seq_pos: int = 0


class ContinuousBatchingScheduler:
    """Continuous batching scheduler with N concurrent slots.
    
    Iteration loop:
        1. Assign pending requests to free slots
        2. Build batched input tensor (all active slots, 1 token each for decode)
        3. Run forward pass on the batched input
        4. Sample next token for each slot
        5. Append tokens, check stop conditions
        6. Free finished slots
        7. Yield generated tokens via callbacks
    """
    
    def __init__(self, model, kv_cache, num_slots: int = 4, block_size: int = 16):
        self.model = model  # AWQModel
        self.kv_cache = kv_cache  # PagedKVCache
        self.num_slots = num_slots
        self.block_size = block_size
        self.slots: List[Slot] = [Slot(slot_id=i) for i in range(num_slots)]
        # Request queue (asyncio)
        self.request_queue: asyncio.Queue = asyncio.Queue()
        # Active requests
        self.active_requests: Dict[str, GenerationRequest] = {}
        # Stop event
        self._stop = False

    def submit(self, request: GenerationRequest) -> None:
        """Submit a new generation request (non-blocking)."""
        self.request_queue.put_nowait(request)

    async def run(self) -> None:
        """Main scheduler loop. Runs until stop() is called."""
        while not self._stop:
            # 1. Assign pending requests to free slots
            await self._assign_pending()
            # 2. Get active slots
            active_slots = [s for s in self.slots if s.state in (SlotState.PREFILL, SlotState.DECODE)]
            if not active_slots:
                await asyncio.sleep(0.001)  # 1ms idle
                continue
            # 3-5. Run forward pass + sample + update
            await self._step(active_slots)
            # 6. Yield to event loop
            await asyncio.sleep(0)

    async def _assign_pending(self) -> None:
        """Assign pending requests to free slots."""
        for slot in self.slots:
            if slot.state == SlotState.EMPTY and not self.request_queue.empty():
                try:
                    request = self.request_queue.get_nowait()
                except asyncio.QueueEmpty:
                    break
                slot.request = request
                slot.state = SlotState.PREFILL
                slot.seq_pos = 0
                # Allocate KV cache for this slot
                self.kv_cache.allocate_slot(slot.slot_id)
                self.active_requests[request.request_id] = request

    async def _step(self, active_slots: List[Slot]) -> None:
        """Run one iteration of forward + sample + update.
        
        TODO: This is a skeleton. Replace with actual model forward pass:
            1. Build batched input tensor
            2. Call self.model.forward_batched(input_ids, positions, slot_ids)
            3. Sample next token per slot
            4. Update KV cache
            5. Check stop conditions
        """
        # Placeholder: just simulate token generation
        for slot in active_slots:
            if slot.state == SlotState.PREFILL:
                # Simulate prefill: process all prompt tokens
                # In real impl: run forward on prompt_tokens, fill KV cache
                slot.state = SlotState.DECODE
                slot.seq_pos = len(slot.request.prompt_tokens)
            elif slot.state == SlotState.DECODE:
                # Simulate decode: generate one token
                # In real impl: run forward on last token, sample
                # For now, just emit a dummy token
                dummy_token = 0
                slot.request.generated_tokens.append(dummy_token)
                slot.seq_pos += 1
                if slot.request.on_token:
                    await slot.request.on_token(dummy_token)
                # Check stop conditions
                if len(slot.request.generated_tokens) >= slot.request.max_new_tokens:
                    slot.request.finish_reason = "length"
                    self._finish_slot(slot)
                # TODO: check stop_tokens, EOS

    def _finish_slot(self, slot: Slot) -> None:
        """Mark a slot as finished and free its KV cache."""
        slot.state = SlotState.FINISHED
        self.kv_cache.free_slot(slot.slot_id)
        # Keep the request around for the client to read final state
        # TODO: emit a "done" event

    def stop(self) -> None:
        """Stop the scheduler loop."""
        self._stop = True

    def get_slot_state(self, slot_id: int) -> SlotState:
        """Get the state of a slot."""
        return self.slots[slot_id].state

    def get_request(self, request_id: str) -> Optional[GenerationRequest]:
        """Get a request by ID."""
        return self.active_requests.get(request_id)


# TODO: Replace _step() with actual model integration:
#   from xavier_lite.engine.forward import batched_forward
#   from xavier_lite.engine.sampling import sample_token
#   
#   async def _step(self, active_slots):
#       # 1. Build batched input
#       input_ids, positions = self._build_batch(active_slots)
#       # 2. Forward pass
#       logits = await batched_forward(self.model, input_ids, positions, active_slots, self.kv_cache)
#       # 3. Sample
#       for i, slot in enumerate(active_slots):
#           token = sample_token(logits[i], slot.request.temperature, slot.request.top_p, slot.request.top_k)
#           slot.request.generated_tokens.append(token)
#           if slot.request.on_token:
#               await slot.request.on_token(token)
#           # 4. Update KV cache
#           # 5. Check stop conditions
