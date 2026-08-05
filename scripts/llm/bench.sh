#!/usr/bin/env bash
# scripts/llm/bench.sh
#
# Purpose: Measure prompt-eval and text-generation tokens/sec for a GGUF
#          model running inside the dustynv/llama_cpp container on the
#          Jetson AGX Xavier.
#
# Why: Single-number "feel" for a model is unreliable. We want hard tok/s
#      numbers at a given context size and GPU offload, so we can compare
#      quantizations (Q4_K_M vs Q8_0), context sizes, and power modes
#      (MODE_15W vs MAXN) without re-deriving them from chat sessions.
#
# Usage:
#   ./scripts/llm/bench.sh --hf TheBloke/Llama-2-7B-Chat-GGUF \
#                          --gguf llama-2-7b-chat.Q4_K_M.gguf
#   ./scripts/llm/bench.sh --hf google/gemma-3-12b-it-gguf \
#                          --gguf gemma-3-12b-it-Q4_K_M.gguf \
#                          --ctx 4096 --gpu-layers 99 --threads 8
#
# Env: XAVIER_HOST, JETPACK_TAG, MODELS_DIR (default /mnt/llm-models)
# Models are downloaded once into MODELS_DIR and reused across runs.
#
# Output: a markdown table from llama-bench's -o md (default). The last
# line of the table is the median run; that's the number to compare.

set -euo pipefail

HOST="${XAVIER_HOST:-user@192.0.2.10}"
JP_TAG="${JETPACK_TAG:-r35.4.1}"
MODELS_DIR="${MODELS_DIR:-/mnt/llm-models}"
IMAGE="dustynv/llama_cpp:${JP_TAG}"

HF_REPO=""
GGUF_FILE=""
CTX=2048
GPU_LAYERS=99
THREADS=8
N_PROMPT=512
N_GEN=128
REPS=5

while [ $# -gt 0 ]; do
  case "$1" in
    --hf)         HF_REPO="$2"; shift 2;;
    --gguf)       GGUF_FILE="$2"; shift 2;;
    --ctx)        CTX="$2"; shift 2;;
    --gpu-layers) GPU_LAYERS="$2"; shift 2;;
    --threads)    THREADS="$2"; shift 2;;
    --n-prompt)   N_PROMPT="$2"; shift 2;;
    --n-gen)      N_GEN="$2"; shift 2;;
    --reps)       REPS="$2"; shift 2;;
    --help|-h)
      sed -n '2,30p' "$0"; exit 0;;
    *) echo "Unknown arg: $1" >&2; exit 2;;
  esac
done

if [ -z "$GGUF_FILE" ]; then
  echo "Usage: $0 --hf <huggingface-repo> --gguf <file.gguf> [--ctx N] [--gpu-layers N] [--threads N]"
  exit 2
fi

echo "=== llama-bench on ${HOST} ==="
echo "  image:   ${IMAGE}"
echo "  model:   ${HF_REPO}/${GGUF_FILE}"
echo "  ctx:     ${CTX}"
echo "  gpu:     ${GPU_LAYERS} layers"
echo "  threads: ${THREADS}"
echo "  n_prompt:${N_PROMPT}   n_gen:${N_GEN}   reps:${REPS}"
echo

ssh "$HOST" "set -euo pipefail; \
  mkdir -p ${MODELS_DIR}; \
  GGUF_PATH=\"${MODELS_DIR}/${GGUF_FILE}\"; \
  if [ ! -f \"\$GGUF_PATH\" ]; then \
    echo 'Downloading ${GGUF_FILE} from ${HF_REPO}...'; \
    docker run --rm -v ${MODELS_DIR}:/models ${IMAGE} \
      bash -lc 'huggingface-cli download ${HF_REPO} ${GGUF_FILE} --local-dir /models'; \
  fi; \
  echo 'Starting llama-bench...'; \
  docker run --runtime nvidia --rm \
    -v ${MODELS_DIR}:/models \
    ${IMAGE} \
    /bin/bash -lc 'cd /models && \
      llama-bench \
        -m ${GGUF_FILE} \
        -p ${N_PROMPT} -n ${N_GEN} \
        -ngl ${GPU_LAYERS} -t ${THREADS} \
        -c ${CTX} \
        -r ${REPS} \
        -o md'"
