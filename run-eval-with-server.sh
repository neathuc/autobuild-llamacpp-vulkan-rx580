#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE="${1:-qwen35-9b}"
HAYSTACK_CHARS="${2:-100000}"
shift 2 2>/dev/null || true
PORT="${PORT:-8089}"

LOG_FILE="/tmp/llama-eval-${PROFILE}.log"
"${SCRIPT_DIR}/start-agentic.sh" "${PROFILE}" --port "${PORT}" "$@" > "${LOG_FILE}" 2>&1 &
SRV_PID=$!
trap 'kill "${SRV_PID}" 2>/dev/null || true; wait "${SRV_PID}" 2>/dev/null || true' EXIT

echo "Aguardando llama-server (${PROFILE}) na porta ${PORT}..."
for _ in $(seq 1 180); do
    if ! kill -0 "${SRV_PID}" 2>/dev/null; then
        echo "Servidor encerrou prematuramente. Últimas linhas do log:" >&2
        tail -n 30 "${LOG_FILE}" >&2
        exit 1
    fi
    if curl -sS "http://127.0.0.1:${PORT}/health" 2>/dev/null | grep -q '"ok"'; then
        break
    fi
    sleep 1
done

if ! curl -sS "http://127.0.0.1:${PORT}/health" 2>/dev/null | grep -q '"ok"'; then
    echo "Timeout aguardando /health. Log:" >&2
    tail -n 30 "${LOG_FILE}" >&2
    exit 1
fi

for f in /sys/class/drm/card*/device/mem_info_vram_used; do
    if [[ -r "$f" ]]; then
        VRAM_MIB=$(awk '{printf "%.0f", $1/1048576}' "$f")
        echo "VRAM RX 580 após carga em 128k: ${VRAM_MIB} MiB"
        break
    fi
done
RAM_MIB=$(awk '/MemTotal:/{t=$2} /MemAvailable:/{a=$2} END{printf "%.0f", (t-a)/1024}' /proc/meminfo)
echo "RAM sistema após carga em 128k: ${RAM_MIB} MiB"
echo ""

EVAL_FLAGS=()
if [[ "${ONLY_NEEDLE:-0}" == "1" ]]; then
    EVAL_FLAGS+=(--only-needle)
fi

python3 "${SCRIPT_DIR}/eval-agentic.py" --url "http://127.0.0.1:${PORT}" --haystack-chars "${HAYSTACK_CHARS}" "${EVAL_FLAGS[@]}"
