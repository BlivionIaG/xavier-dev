#!/usr/bin/env bash
# scripts/llm/bench.sh
#
# Purpose: Measure prompt-eval + text-generation tok/s for a GGUF model
#          inside the dustynv/llama_cpp container on the Jetson AGX Xavier.
#
# Why: Single-number "feel" for a model is unreliable. We want hard tok/s
#      numbers at a given context size and GPU offload, so we can compare
#      quantizations, context sizes, and power modes (MODE_15W vs MAXN)
#      without re-deriving them from chat sessions.
#
# Usage:
#   # Benchmark the pinned default model at ctx=4096:
#   ./scripts/llm/bench.sh
#
#   # Larger context + different threads:
#   ./scripts/llm/bench.sh --ctx 8192 --threads 8 --reps 3
#
#   # Specific model:
#   ./scripts/llm/bench.sh --hf TheBloke/Llama-2-7B-Chat-GGUF \
#                          --gguf llama-2-7b-chat.Q4_K_M.gguf
#
# Output: markdown table from llama-bench's -o md. Last row is the median run.
#
# Env: XAVIER_HOST, JETPACK_TAG, MODELS_DIR (default /mnt/llm-models)

set -euo pipefail

HOST="${XAVIER_HOST:-user@192.0.2.10}"
JP_TAG="${JETPACK_TAG:-r35.4.1}"
MODELS_DIR="${MODELS_DIR:-/mnt/llm-models}"
IMAGE="dustynv/llama_cpp:${JP_TAG}"

# ---- defaults (mirror ansible/inventory/group_vars/all.yml llm_*) ----
HF_REPO="${LLM_HF_REPO:-google/gemma-4-12B-it-qat-q4_0-gguf}"
GGUF_FILE="${LLM_GGUF:-gemma-4-12b-it-qat-q4_0.gguf}"
MMPROJ_FILE="${LLM_MMPROJ:-mmproj-gemma-4-12b-it-qat-q4_0.gguf}"

CTX=4096
GPU_LAYERS=99
THREADS=8
THREADS_BATCH=8
BATCH=512
UBATCH=512
N_PROMPT=512
N_GEN=128
REPS=5
FLASH_ATTN=1
CTK="q4_0"
CTV="q4_0"
SPLIT_MODE="none"

while [ $# -gt 0 ]; do
  case "$1" in
    --hf)             HF_REPO="$2"; shift 2;;
    --gguf)           GGUF_FILE="$2"; shift 2;;
    --mmproj)         MMPROJ_FILE="$2"; shift 2;;
    --ctx)            CTX="$2"; shift 2;;
    --gpu-layers)     GPU_LAYERS="$2"; shift 2;;
    --threads)        THREADS="$2"; shift 2;;
    --threads-batch)  THREADS_BATCH="$2"; shift 2;;
    --batch)          BATCH="$2"; shift 2;;
    --ubatch)         UBATCH="$2"; shift 2;;
    --n-prompt)       N_PROMPT="$2"; shift 2;;
    --n-gen)          N_GEN="$2"; shift 2;;
    --reps)           REPS="$2"; shift 2;;
    --flash-attn)     FLASH_ATTN="$2"; shift 2;;
    --cache-type-k)   CTK="$2"; shift 2;;
    --cache-type-v)   CTV="$2"; shift 2;;
    --split-mode)     SPLIT_MODE="$2"; shift 2;;
    --help|-h)
      sed -n '2,30p' "$0"; exit 0;;
    *) echo "Unknown arg: $1" >&2; exit 2;;
  esac
done

echo "=== llama-bench on ${HOST} ==="
echo "  image:   ${IMAGE}"
echo "  model:   ${HF_REPO}/${GGUF_FILE}"
echo "  ctx:     ${CTX}    ngl: ${GPU_LAYERS}    t: ${THREADS}    tb: ${THREADS_BATCH}"
echo "  batch:   b=${BATCH}  ub=${UBATCH}    flash-attn: ${FLASH_ATTN}    kv: k=${CTK} v=${CTV}    split: ${SPLIT_MODE}"
echo "  n_prompt:${N_PROMPT}   n_gen:${N_GEN}   reps:${REPS}"
echo "  (mmproj=${MMPROJ_FILE:-<none, not downloaded>; llama-bench ignores it})"
echo

ssh "$HOST" "set -euo pipefail; \
  mkdir -p ${MODELS_DIR}; \
  GGUF_PATH=\"${MODELS_DIR}/${GGUF_FILE}\"; \
  if [ ! -f \"\$GGUF_PATH\" ]; then \
    echo 'Downloading ${GGUF_FILE} from ${HF_REPO}...'; \
    docker run --rm -v ${MODELS_DIR}:/models ${IMAGE} \
      bash -lc 'huggingface-cli download ${HF_REPO} ${GGUF_FILE} --local-dir /models'; \
  fi; \
  $([ -n "${MMPROJ_FILE}" ] && echo "[ -f \"${MODELS_DIR}/${MMPROJ_FILE}\" ] || docker run --rm -v ${MODELS_DIR}:/models ${IMAGE} bash -lc 'huggingface-cli download ${HF_REPO} ${MMPROJ_FILE} --local-dir /models'"); \
  echo 'Starting llama-bench...'; \
  docker run --runtime nvidia --rm \
    -v ${MODELS_DIR}:/models \
    ${IMAGE} \
    /bin/bash -lc 'cd /models && \
      llama-bench \
        -m ${GGUF_FILE} \
        -p ${N_PROMPT} -n ${N_GEN} \
        -ngl ${GPU_LAYERS} -t ${THREADS} -tb ${THREADS_BATCH} \
        -b ${BATCH} -ub ${UBATCH} \
        -c ${CTX} \
        -ctk ${CTK} -ctv ${CTV} \
        -fa ${FLASH_ATTN} \
        -sm ${SPLIT_MODE} \
        -r ${REPS} \
        -o md'"
