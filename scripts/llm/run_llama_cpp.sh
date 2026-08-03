#!/usr/bin/env bash
# scripts/llm/run_llama_cpp.sh
#
# Purpose: Wrapper that launches the dustynv/llama_cpp container with proper
#          sm_72 GPU passthrough, model mount, and reasonable defaults for
#          a Jetson AGX Xavier 32 GB.
#
# Why: The container is the reproducible unit. Re-running this script with the
#      same args always produces the same inference environment.
#
# Usage:
#   ./scripts/llm/run_llama_cpp.sh --hf TheBloke/Llama-2-7B-Chat-GGUF \
#                                   --gguf llama-2-7b-chat.Q4_K_M.gguf \
#                                   --prompt "Hello"
#   ./scripts/llm/run_llama_cpp.sh --server --port 8080 \
#                                   --hf TheBloke/Llama-2-7B-Chat-GGUF \
#                                   --gguf llama-2-7b-chat.Q4_K_M.gguf
#
# Env: XAVIER_HOST, JETPACK_TAG, MODELS_DIR (default /mnt/llm-models)
# Models are downloaded once into MODELS_DIR and reused across runs.

set -euo pipefail

HOST="${XAVIER_HOST:-user@192.0.2.10}"
JP_TAG="${JETPACK_TAG:-r35.4.1}"
MODELS_DIR="${MODELS_DIR:-/mnt/llm-models}"
IMAGE="dustynv/llama_cpp:${JP_TAG}-cu126"

# ---- argparse (deliberately minimal) ----
HF_REPO=""
GGUF_FILE=""
PROMPT="Hello"
CTX=2048
GPU_LAYERS=99
SERVER=0
PORT=8080
THREADS=8
TEMP=0.7

while [ $# -gt 0 ]; do
  case "$1" in
    --hf)        HF_REPO="$2"; shift 2;;
    --gguf)      GGUF_FILE="$2"; shift 2;;
    --prompt)    PROMPT="$2"; shift 2;;
    --ctx)       CTX="$2"; shift 2;;
    --gpu-layers) GPU_LAYERS="$2"; shift 2;;
    --threads)   THREADS="$2"; shift 2;;
    --temp)      TEMP="$2"; shift 2;;
    --server)    SERVER=1; shift;;
    --port)      PORT="$2"; shift 2;;
    --help|-h)
      sed -n '2,30p' "$0"; exit 0;;
    *) echo "Unknown arg: $1" >&2; exit 2;;
  esac
done

if [ -z "$MODELS_DIR" ] || [ -z "$GGUF_FILE" ]; then
  echo "Usage: $0 --hf <huggingface-repo> --gguf <file.gguf> [--prompt ...] [--server] [--port N]"
  exit 2
fi

echo "=== llama.cpp launch on ${HOST} ==="
echo "  image:   ${IMAGE}"
echo "  model:   ${HF_REPO}/${GGUF_FILE}"
echo "  ctx:     ${CTX}"
echo "  gpu:     ${GPU_LAYERS} layers"
echo "  threads: ${THREADS}"
echo "  mode:    $([ "$SERVER" = "1" ] && echo "server (port ${PORT})" || echo "interactive")"

# Compose the SSH command
ssh "$HOST" "set -euo pipefail; \
  mkdir -p ${MODELS_DIR}; \
  GGUF_PATH=\"${MODELS_DIR}/${GGUF_FILE}\"; \
  if [ ! -f \"\$GGUF_PATH\" ]; then \
    echo 'Downloading ${GGUF_FILE} from ${HF_REPO}...'; \
    docker run --rm -v ${MODELS_DIR}:/models \
      ${IMAGE} \
      bash -lc 'huggingface-cli download ${HF_REPO} ${GGUF_FILE} --local-dir /models'; \
  fi; \
  echo 'Starting llama.cpp...'; \
  $(if [ "$SERVER" = "1" ]; then
    echo "docker run --runtime nvidia --rm -p ${PORT}:${PORT} -v ${MODELS_DIR}:/models ${IMAGE}";
    echo "  /bin/bash -lc 'cd /models && ./llama-server -m ${GGUF_FILE} -c ${CTX} -ngl ${GPU_LAYERS} -t ${THREADS} --port ${PORT} --host 0.0.0.0'";
  else
    echo "docker run --runtime nvidia --rm -it -v ${MODELS_DIR}:/models ${IMAGE}";
    echo "  /bin/bash -lc 'cd /models && ./llama-cli -m ${GGUF_FILE} -c ${CTX} -ngl ${GPU_LAYERS} -t ${THREADS} --temp ${TEMP} -p \"${PROMPT}\"'";
  fi)"

echo
echo "=== Done ==="
