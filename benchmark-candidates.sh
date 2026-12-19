#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${SCRIPT_DIR}/llama.cpp/build/bin"
LLAMA_BENCH="${BIN_DIR}/llama-bench"
LLAMA_FIT="${BIN_DIR}/llama-fit-params"
LLAMA_SERVER="${BIN_DIR}/llama-server"

export GGML_VK_VISIBLE_DEVICES="${GGML_VK_VISIBLE_DEVICES:-0}"
export OMP_WAIT_POLICY="${OMP_WAIT_POLICY:-PASSIVE}"

vram_used_mib() {
    local f
    for f in /sys/class/drm/card*/device/mem_info_vram_used; do
        if [[ -r "$f" ]]; then
            awk '{printf "%.0f", $1/1048576}' "$f"
            return
        fi
    done
    echo "N/A"
}

ram_used_mib() {
    awk '/MemTotal:/{t=$2} /MemAvailable:/{a=$2} END{printf "%.0f", (t-a)/1024}' /proc/meminfo
}

if [[ $# -lt 1 ]]; then
    echo "Uso: $0 <caminho_modelo.gguf> [kv_type: q4_0|q8_0] [ctx_size: 131072] [fit_target: 256] [extra_mode: dense|moe]"
    exit 1
fi

MODEL="$1"
KV_TYPE="${2:-q4_0}"
CTX_SIZE="${3:-131072}"
FIT_TARGET="${4:-256}"
MODE="${5:-dense}"

if [[ ! -f "${MODEL}" ]]; then
    echo "Erro: arquivo não encontrado: ${MODEL}" >&2
    exit 1
fi

echo "=================================================================="
echo " Benchmark: $(basename "${MODEL}")"
echo " Modo     : ${MODE} | KV=${KV_TYPE} | CTX=${CTX_SIZE} | fit-target=${FIT_TARGET} MiB"
echo " VRAM inicial: $(vram_used_mib) MiB | RAM usada: $(ram_used_mib) MiB"
echo "=================================================================="

echo ""
echo "--- 1. Análise de alocação (llama-fit-params em ${CTX_SIZE}) ---"
"${LLAMA_FIT}" \
    -dev Vulkan0 \
    -m "${MODEL}" \
    -c "${CTX_SIZE}" \
    -fa on \
    -ctk "${KV_TYPE}" \
    -ctv "${KV_TYPE}" \
    --fit on \
    --fit-ctx "${CTX_SIZE}" \
    --fit-target "${FIT_TARGET}" \
    2>&1 | tail -n 35

echo ""
echo "--- 2. Velocidade llama-bench (pp512, pp4096, tg128 e contexto longo d=8192/32768) ---"
BENCH_ARGS=(
    -m "${MODEL}"
    -dev Vulkan0
    -t 6
    -b 2048
    -ub 512
    -fa 1
    -ctk "${KV_TYPE}"
    -ctv "${KV_TYPE}"
    -fitt "${FIT_TARGET}"
    -fitc "${CTX_SIZE}"
    -r 2
)

if [[ "${MODE}" == "moe" ]]; then
    BENCH_ARGS+=(-lm none -lzm off)
fi

"${LLAMA_BENCH}" "${BENCH_ARGS[@]}" -p 512,4096 -n 128 -d 0
"${LLAMA_BENCH}" "${BENCH_ARGS[@]}" -p 512 -n 64 -d 8192,32768
