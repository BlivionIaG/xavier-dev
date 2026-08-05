#!/usr/bin/env bash
# scripts/llm/setup_default_model.sh
#
# Purpose: Download the pinned default model (and its multimodal projector
#          if one is configured) into /mnt/llm-models on the Jetson.
#          Idempotent — re-runs are no-ops if files are already present.
#
# Why: First-time setup is the most error-prone step. This script gives a
#      single command that produces a known-good state matching the
#      defaults in ansible/inventory/group_vars/all.yml.
#
# Usage:
#   ./scripts/llm/setup_default_model.sh
#
# Env: XAVIER_HOST, JETPACK_TAG, MODELS_DIR (default /mnt/llm-models),
#      LLM_HF_REPO, LLM_GGUF, LLM_MMPROJ (override per-run)
#
# After this script completes, ./scripts/llm/run_llama_cpp.sh and
# ./scripts/llm/bench.sh will find the model locally and skip the
# download step.

set -euo pipefail

HOST="${XAVIER_HOST:-user@192.0.2.10}"
JP_TAG="${JETPACK_TAG:-r35.4.1}"
MODELS_DIR="${MODELS_DIR:-/mnt/llm-models}"
IMAGE="dustynv/llama_cpp:${JP_TAG}"

HF_REPO="${LLM_HF_REPO:-google/gemma-4-12B-it-qat-q4_0-gguf}"
GGUF_FILE="${LLM_GGUF:-gemma-4-12b-it-qat-q4_0.gguf}"
MMPROJ_FILE="${LLM_MMPROJ:-mmproj-gemma-4-12b-it-qat-q4_0.gguf}"

echo "=== Setup default model on ${HOST} ==="
echo "  HF repo:  ${HF_REPO}"
echo "  gguf:     ${GGUF_FILE}"
echo "  mmproj:   ${MMPROJ_FILE:-<none, text-only>}"
echo "  dest:     ${MODELS_DIR}"
echo

ssh "$HOST" "set -euo pipefail; \
  mkdir -p ${MODELS_DIR}; \
  cd ${MODELS_DIR}; \
  \
  if [ -f '${GGUF_FILE}' ]; then \
    echo '[skip] ${GGUF_FILE} already present ('\$(du -h '${GGUF_FILE}' | cut -f1)')'; \
  else \
    echo '[fetch] downloading ${GGUF_FILE} from ${HF_REPO} (~7 GB)...'; \
    docker run --rm -v ${MODELS_DIR}:/models ${IMAGE} \
      bash -lc 'huggingface-cli download ${HF_REPO} ${GGUF_FILE} --local-dir /models'; \
  fi; \
  \
  $([ -n "${MMPROJ_FILE}" ] && cat <<'INNER'
  if [ -f '${MMPROJ_FILE}' ]; then
    echo '[skip] ${MMPROJ_FILE} already present ('$(du -h '${MMPROJ_FILE}' | cut -f1)')';
  else
    echo '[fetch] downloading ${MMPROJ_FILE} from ${HF_REPO} (~175 MB)...';
    docker run --rm -v ${MODELS_DIR}:/models ${IMAGE} \
      bash -lc 'huggingface-cli download ${HF_REPO} ${MMPROJ_FILE} --local-dir /models';
  fi;
INNER
)"

echo
echo "=== Setup complete ==="
echo "Files in ${MODELS_DIR}:"
ssh "$HOST" "ls -lh ${MODELS_DIR}/*.gguf 2>&1"
