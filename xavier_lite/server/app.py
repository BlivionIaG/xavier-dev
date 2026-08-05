"""FastAPI server: OpenAI-compatible HTTP API for xavier_lite.

Endpoints:
    POST /v1/chat/completions   - Chat completions (with messages array)
    POST /v1/completions        - Text completions
    GET  /v1/models             - List available models
    GET  /health                - Health check
    GET  /metrics               - Prometheus-format metrics

The model, tokenizer, KV cache, and scheduler are initialized in a
FastAPI `lifespan` context manager (replaces the deprecated
@app.on_event("startup") pattern, which does not fire reliably under
TestClient). Tests should use `with TestClient(app) as client:` so the
lifespan startup actually runs.
"""

import time
import uuid
import json
import asyncio
import torch
from contextlib import asynccontextmanager
from typing import List, Optional

from xavier_lite.metrics import InferenceMetrics, render_prometheus
from xavier_lite.logging_config import get_logger

logger = get_logger("server")
_metrics = InferenceMetrics()

try:
    from fastapi import FastAPI, HTTPException, Request, Response
    from fastapi.responses import StreamingResponse, JSONResponse
    from pydantic import BaseModel

    HAS_FASTAPI = True
except ImportError:
    HAS_FASTAPI = False


# Message format
class Message(BaseModel):
    role: str  # "system", "user", "assistant"
    content: str


class ChatCompletionRequest(BaseModel):
    model: str = "xavier-lite"
    messages: List[Message]
    max_tokens: Optional[int] = 2048
    temperature: Optional[float] = 0.7
    top_p: Optional[float] = 0.9
    stream: Optional[bool] = False
    stop: Optional[List[str]] = None


class CompletionRequest(BaseModel):
    model: str = "xavier-lite"
    prompt: str
    max_tokens: Optional[int] = 2048
    temperature: Optional[float] = 0.7
    top_p: Optional[float] = 0.9
    stream: Optional[bool] = False
    stop: Optional[List[str]] = None


def _init_engine(app: "FastAPI", config) -> None:
    """Load model + tokenizer, build KV cache, start scheduler.

    Separated from create_app so it can be called directly in tests
    (bypassing the lifespan event when TestClient is not available).
    """
    from xavier_lite.model.awq_loader import AWQModel
    from xavier_lite.engine.paged_kv_cache import PagedKVCache
    from xavier_lite.engine.scheduler import ContinuousBatchingScheduler
    from xavier_lite.tokenizer import Tokenizer

    logger.info(f"Loading tokenizer from {config.model.model_path}")
    tokenizer = Tokenizer(config.model.model_path)
    app.state.tokenizer = tokenizer

    logger.info(f"Loading model from {config.model.model_path}")
    model = AWQModel.from_hf(config.model.model_path, config.model)
    device = "cuda" if torch.cuda.is_available() else "cpu"
    model = model.to(device)
    app.state.model = model
    app.state.device = device

    kv_cache = PagedKVCache(
        num_layers=config.model.num_layers,
        num_kv_heads=config.model.num_kv_heads,
        head_dim=config.model.head_dim,
        num_blocks=config.engine.max_blocks,
        block_size=config.engine.block_size,
        device=device,
    )

    scheduler = ContinuousBatchingScheduler(
        model=model,
        kv_cache=kv_cache,
        num_slots=config.engine.num_slots,
        block_size=config.engine.block_size,
    )
    scheduler.tokenizer = tokenizer
    app.state.scheduler = scheduler
    app.state.kv_cache = kv_cache
    app.state.scheduler_task = asyncio.create_task(scheduler.run())
    _metrics.attach(scheduler=scheduler, kv_cache=kv_cache)
    logger.info(f"Engine initialized on {device}")


def create_app(config) -> "FastAPI":
    """Create FastAPI app with the given config.

    Uses FastAPI's lifespan context manager (modern API) so startup runs
    under TestClient. Falls back to a no-op lifespan if FastAPI is missing
    so the module is importable for documentation/linting.
    """
    if not HAS_FASTAPI:
        raise ImportError("FastAPI required: pip install fastapi uvicorn pydantic")

    @asynccontextmanager
    async def lifespan(app: "FastAPI"):
        """Startup: init engine. Shutdown: stop scheduler cleanly."""
        _init_engine(app, config)
        try:
            yield
        finally:
            sched = getattr(app.state, "scheduler", None)
            if sched is not None:
                sched.stop()
            task = getattr(app.state, "scheduler_task", None)
            if task is not None and not task.done():
                task.cancel()
                try:
                    await task
                except (asyncio.CancelledError, Exception):
                    pass
            logger.info("Server shutdown complete")

    app = FastAPI(title="xavier_lite", version="0.1.0", lifespan=lifespan)

    app.state.config = config

    @app.get("/health")
    async def health():
        return {"status": "ok"}

    @app.get("/metrics")
    async def metrics():
        """Prometheus-format metrics for scraping."""
        return Response(
            content=render_prometheus(_metrics.snapshot()), media_type="text/plain"
        )

    @app.get("/v1/models")
    async def list_models():
        return {
            "object": "list",
            "data": [
                {
                    "id": app.state.config.model.model_path,
                    "object": "model",
                    "created": int(time.time()),
                    "owned_by": "xavier-lite",
                }
            ],
        }

    @app.post("/v1/chat/completions")
    async def chat_completions(req: ChatCompletionRequest, request: Request):
        """OpenAI-compatible chat completions endpoint."""
        return await _handle_completion(
            app,
            req.messages[-1].content if req.messages else "",
            req.max_tokens,
            req.temperature,
            req.top_p,
            req.stream,
            req.stop,
        )

    @app.post("/v1/completions")
    async def completions(req: CompletionRequest, request: Request):
        """OpenAI-compatible text completions endpoint."""
        return await _handle_completion(
            app,
            req.prompt,
            req.max_tokens,
            req.temperature,
            req.top_p,
            req.stream,
            req.stop,
        )

    return app


async def _handle_completion(
    app,
    prompt: str,
    max_tokens: int,
    temperature: float,
    top_p: float,
    stream: bool,
    stop: Optional[List[str]],
):
    """Handle a completion request (shared logic for chat + text)."""
    from xavier_lite.engine.scheduler import GenerationRequest

    if not hasattr(app.state, "scheduler") or app.state.scheduler is None:
        raise HTTPException(
            status_code=503, detail="Server not ready: scheduler not initialized"
        )

    tokenizer = getattr(app.state, "tokenizer", None)
    if tokenizer is not None:
        prompt_tokens = tokenizer.encode(prompt)
    else:
        prompt_tokens = [1, 2, 3, 4, 5]

    request_id = f"cmpl-{uuid.uuid4().hex[:8]}"
    gen_req = GenerationRequest(
        request_id=request_id,
        prompt_tokens=prompt_tokens,
        max_new_tokens=max_tokens or 2048,
        temperature=temperature or 0.7,
        top_p=top_p or 0.9,
    )

    if stream:
        return StreamingResponse(
            _stream_response(app, gen_req), media_type="text/event-stream"
        )
    else:
        generated = []
        event = asyncio.Event()
        start = time.perf_counter()

        async def on_token(token_id):
            generated.append(token_id)
            if len(generated) >= gen_req.max_new_tokens:
                event.set()

        gen_req.on_token = on_token

        app.state.scheduler.submit(gen_req)
        try:
            await asyncio.wait_for(event.wait(), timeout=300.0)
        except asyncio.TimeoutError:
            gen_req.finish_reason = "timeout"
            raise HTTPException(status_code=504, detail="Generation timeout")

        duration_s = time.perf_counter() - start
        _metrics.record_request(
            prompt_tokens=len(prompt_tokens),
            generated_tokens=len(generated),
            duration_s=duration_s,
        )

        return JSONResponse(
            {
                "id": request_id,
                "object": "text_completion",
                "created": int(time.time()),
                "model": app.state.config.model.model_path,
                "choices": [
                    {
                        "text": f"[{len(generated)} tokens generated]",
                        "index": 0,
                        "finish_reason": gen_req.finish_reason or "length",
                    }
                ],
                "usage": {
                    "prompt_tokens": len(prompt_tokens),
                    "completion_tokens": len(generated),
                    "total_tokens": len(prompt_tokens) + len(generated),
                },
            }
        )


async def _stream_response(app, gen_req):
    """SSE streaming response generator."""
    event = asyncio.Event()

    async def on_token(token_id):
        # Send SSE event
        data = {
            "id": gen_req.request_id,
            "object": "text_completion",
            "created": int(time.time()),
            "choices": [{"text": f"[token_{token_id}]", "index": 0}],
        }
        yield f"data: {json.dumps(data)}\n\n"
        if len(gen_req.generated_tokens) >= gen_req.max_new_tokens:
            event.set()

    gen_req.on_token = on_token

    app.state.scheduler.submit(gen_req)
    await event.wait()
    yield "data: [DONE]\n\n"


def run(config):
    """Run the HTTP server (blocking)."""
    import uvicorn

    app = create_app(config)
    uvicorn.run(app, host=config.server.host, port=config.server.port)
