#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LLAMA_SERVER="${SCRIPT_DIR}/llama.cpp/build/bin/llama-server"
ENV_FILE="${SCRIPT_DIR}/qwen4-agentic.env"

if [[ -f "${ENV_FILE}" ]]; then
    # shellcheck disable=SC1090
    source "${ENV_FILE}"
fi

# Permite passar o caminho de um arquivo .gguf local como primeiro argumento
if [[ $# -ge 1 && -f "$1" ]]; then
    MODEL_PATH="$1"
    shift
fi

if [[ ! -x "${LLAMA_SERVER}" ]]; then
    echo "Erro: binário não encontrado em ${LLAMA_SERVER}" >&2
    echo "Execute primeiro: ./autobuild-vulkan.sh" >&2
    exit 1
fi

# Garante que apenas a RX 580 física (Vulkan0) seja exposta ao ggml-vulkan
export GGML_VK_VISIBLE_DEVICES="${GGML_VK_VISIBLE_DEVICES:-0}"
# Desabilita swap/compressão excessiva? Não, apenas evita contention OpenMP extra
export OMP_WAIT_POLICY="${OMP_WAIT_POLICY:-PASSIVE}"

ARGS=(
    --host "${HOST:-127.0.0.1}"
    --port "${PORT:-8080}"
    -dev Vulkan0
    -c "${CTX_SIZE:-65536}"
    -np "${PARALLEL_SLOTS:-1}"
    -fa "${FLASH_ATTN:-on}"
    -ctk "${CACHE_TYPE_K:-q8_0}"
    -ctv "${CACHE_TYPE_V:-q8_0}"
    -b "${BATCH_SIZE:-2048}"
    -ub "${UBATCH_SIZE:-512}"
    -t "${THREADS:-6}"
    -tb "${THREADS_BATCH:-6}"
    --load-mode "${LOAD_MODE:-none}"
    --lazy-mode "${LAZY_MODE:-off}"
    --cache-ram "${CACHE_RAM_MIB:-16384}"
    --cache-reuse "${CACHE_REUSE:-256}"
    --jinja
    --reasoning "${REASONING:-on}"
    --reasoning-format "${REASONING_FORMAT:-deepseek}"
    --temp "${TEMP:-1.0}"
    --top-p "${TOP_P:-0.95}"
    --top-k "${TOP_K:-20}"
    --min-p "${MIN_P:-0.0}"
    --presence-penalty "${PRESENCE_PENALTY:-0.0}"
    --repeat-penalty "${REPEAT_PENALTY:-1.0}"
)

if [[ -n "${MODEL_PATH:-}" && -f "${MODEL_PATH}" ]]; then
    ARGS+=(-m "${MODEL_PATH}")
else
    ARGS+=(-hf "${HF_REPO:-unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_XL}")
fi

if [[ "${OFFLOAD_MODE:-fit}" == "moe_cache" ]]; then
    ARGS+=(
        -ngl 99
        -cmoe
        --moe-cache-mib "${MOE_CACHE_MIB:-2048}"
        --fit off
    )
else
    ARGS+=(
        -ngl auto
        --fit on
        --fit-ctx "${CTX_SIZE:-65536}"
        --fit-target "${FIT_TARGET_MIB:-512}"
    )
fi

if [[ "${ENABLE_MTP:-1}" == "1" ]]; then
    ARGS+=(
        --spec-type draft-mtp
        --spec-draft-n-max "${SPEC_DRAFT_N_MAX:-1}"
    )
fi

echo "=================================================================="
echo " Iniciando llama-server (Vulkan / RX 580 + Ryzen 5 3500X + 64GB)"
echo " Modo offload : ${OFFLOAD_MODE:-fit}"
echo " Contexto     : ${CTX_SIZE:-65536} tokens (KV: ${CACHE_TYPE_K:-q8_0}/${CACHE_TYPE_V:-q8_0}, FA=${FLASH_ATTN:-on})"
echo " Endpoint API : http://${HOST:-127.0.0.1}:${PORT:-8080}/v1"
echo "=================================================================="

exec "${LLAMA_SERVER}" "${ARGS[@]}" "$@"
