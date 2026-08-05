#!/usr/bin/env bash
# scripts/llm/run_llama_cpp.sh
#
# Purpose: Run llama.cpp inside the dustynv/llama_cpp container on the
#          Jetson AGX Xavier with nvidia runtime + model mount. Supports
#          text-only, multimodal, and OpenAI-compatible server modes.
#
# Why: The container is the reproducible unit. Re-running this script with
#      the same args always produces the same inference environment. Defaults
#      match ansible/inventory/group_vars/all.yml llm_default_* — keep in sync.
#
# Usage:
#   # Text-only with the pinned default model (Gemma 4 12B QAT Q4_0):
#   ./scripts/llm/run_llama_cpp.sh --prompt "Explain sm_72 in 2 sentences."
#
#   # Multimodal — describe an image:
#   ./scripts/llm/run_llama_cpp.sh --image /path/to/photo.jpg \
#                                   --prompt "What's in this image?"
#
#   # Override model:
#   ./scripts/llm/run_llama_cpp.sh --hf TheBloke/Llama-2-7B-Chat-GGUF \
#                                   --gguf llama-2-7b-chat.Q4_K_M.gguf \
#                                   --prompt "Hello"
#
#   # OpenAI-compatible server on port 8080:
#   ./scripts/llm/run_llama_cpp.sh --server --port 8080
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

# ---- argparse ----
PROMPT="Hello"
CTX=4096
GPU_LAYERS=99
SERVER=0
PORT=8080
THREADS=8
THREADS_BATCH=8
BATCH=512
UBATCH=512
TEMP=0.7
IMAGE_FILE=""
FLASH_ATTN="on"
CTK="q4_0"
CTV="q4_0"
MLOCK="on"
SPLIT_MODE="none"
PARALLEL=1
CONT_BATCHING="on"
CACHE_PROMPT="on"

while [ $# -gt 0 ]; do
  case "$1" in
    --hf)             HF_REPO="$2"; shift 2;;
    --gguf)           GGUF_FILE="$2"; shift 2;;
    --mmproj)         MMPROJ_FILE="$2"; shift 2;;
    --image)          IMAGE_FILE="$2"; shift 2;;
    --prompt)         PROMPT="$2"; shift 2;;
    --ctx)            CTX="$2"; shift 2;;
    --gpu-layers)     GPU_LAYERS="$2"; shift 2;;
    --threads)        THREADS="$2"; shift 2;;
    --threads-batch)  THREADS_BATCH="$2"; shift 2;;
    --batch)          BATCH="$2"; shift 2;;
    --ubatch)         UBATCH="$2"; shift 2;;
    --temp)           TEMP="$2"; shift 2;;
    --flash-attn)     FLASH_ATTN="$2"; shift 2;;
    --cache-type-k)   CTK="$2"; shift 2;;
    --cache-type-v)   CTV="$2"; shift 2;;
    --mlock)          MLOCK="$2"; shift 2;;
    --split-mode)     SPLIT_MODE="$2"; shift 2;;
    --parallel)       PARALLEL="$2"; shift 2;;
    --server)         SERVER=1; shift;;
    --port)           PORT="$2"; shift 2;;
    --help|-h)
      sed -n '2,40p' "$0"; exit 0;;
    *) echo "Unknown arg: $1" >&2; exit 2;;
  esac
done

echo "=== llama.cpp launch on ${HOST} ==="
echo "  image:      ${IMAGE}"
echo "  model:      ${HF_REPO}/${GGUF_FILE}"
echo "  mmproj:     ${MMPROJ_FILE:-<none, text-only>}"
echo "  image:      ${IMAGE_FILE:-<none>}"
echo "  ctx:        ${CTX}    ngl: ${GPU_LAYERS}    t: ${THREADS}    tb: ${THREADS_BATCH}"
echo "  batch:      b=${BATCH}  ub=${UBATCH}    flash-attn: ${FLASH_ATTN}"
echo "  kv-cache:   k=${CTK}  v=${CTV}    mlock: ${MLOCK}    split: ${SPLIT_MODE}"
echo "  parallel:   ${PARALLEL}    mode: $([ "$SERVER" = "1" ] && echo "server (port ${PORT}, cont-batching=${CONT_BATCHING}, cache-prompt=${CACHE_PROMPT})" || echo "interactive")"
echo

ssh "$HOST" "set -euo pipefail; \
  mkdir -p ${MODELS_DIR}; \
  GGUF_PATH=\"${MODELS_DIR}/${GGUF_FILE}\"; \
  if [ ! -f \"\$GGUF_PATH\" ]; then \
    echo 'Downloading ${GGUF_FILE} from ${HF_REPO}...'; \
    docker run --rm -v ${MODELS_DIR}:/models ${IMAGE} \
      bash -lc 'huggingface-cli download ${HF_REPO} ${GGUF_FILE} --local-dir /models'; \
  fi; \
  $([ -n "${MMPROJ_FILE}" ] && echo "MMPROJ_PATH=\"${MODELS_DIR}/${MMPROJ_FILE}\"; [ ! -f \"\\\$MMPROJ_PATH\" ] && echo 'Downloading ${MMPROJ_FILE}...' && docker run --rm -v \${MODELS_DIR}:/models ${IMAGE} bash -lc 'huggingface-cli download ${HF_REPO} ${MMPROJ_FILE} --local-dir /models';"); \
  echo 'Starting llama.cpp...'; \
  $(if [ "$SERVER" = "1" ]; then
    MMPROJ_FLAG=$([ -n "${MMPROJ_FILE}" ] && echo "--mmproj ${MMPROJ_FILE}" || echo "")
    echo "docker run --runtime nvidia --rm -p ${PORT}:${PORT} -v ${MODELS_DIR}:/models ${IMAGE} \\"
    echo "  /bin/bash -lc 'cd /models && ./llama-server -m ${GGUF_FILE} -c ${CTX} -ngl ${GPU_LAYERS} -t ${THREADS} -tb ${THREADS_BATCH} -b ${BATCH} -ub ${UBATCH} --flash-attn ${FLASH_ATTN} --cache-type-k ${CTK} --cache-type-v ${CTV} --mlock --split-mode ${SPLIT_MODE} --parallel ${PARALLEL} --cont-batching --cache-prompt --port ${PORT} --host 0.0.0.0 ${MMPROJ_FLAG}'"
  else
    MMPROJ_FLAG=$([ -n "${MMPROJ_FILE}" ] && echo "--mmproj ${MMPROJ_FILE}" || echo "")
    IMAGE_FLAG=$([ -n "${IMAGE_FILE}" ] && echo "--image ${IMAGE_FILE}" || echo "")
    echo "docker run --runtime nvidia --rm -it -v ${MODELS_DIR}:/models ${IMAGE} \\"
    echo "  /bin/bash -lc 'cd /models && ./llama-cli -m ${GGUF_FILE} -c ${CTX} -ngl ${GPU_LAYERS} -t ${THREADS} -tb ${THREADS_BATCH} -b ${BATCH} -ub ${UBATCH} --flash-attn ${FLASH_ATTN} --cache-type-k ${CTK} --cache-type-v ${CTV} --mlock --split-mode ${SPLIT_MODE} --temp ${TEMP} ${MMPROJ_FLAG} ${IMAGE_FLAG} -p \"${PROMPT}\"'"
  fi)"

echo
echo "=== Done ==="
