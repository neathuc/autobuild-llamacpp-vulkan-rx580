#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LLAMA_SERVER="${SCRIPT_DIR}/llama.cpp/build/bin/llama-server"

usage() {
    cat <<'EOF'
Uso: ./start-agentic.sh <perfil> [opções] [-- args extras do llama-server]

Perfis disponíveis:
  qwen35-9b     -> Qwen3.5-9B (IQ4_XS, 100% na RX 580 8 GB, 128k)
  qwen4-iq4xs   -> Qwen4-35B-A3B (UD-IQ4_XS local, MTP ligado, ajustes seguros Polaris)
  qwen4-35b     -> Qwen4-35B-A3B (usa qwen4-agentic.env original)

Opções:
  --no-think          Desliga o modo thinking por padrão (ideal p/ automações rápidas)
  --think             Liga o modo thinking por padrão (ideal p/ código e estudos)
  --ctx <N>           Sobrescreve o tamanho de contexto (ex: 65536 ou 131072)
  --kv <q8_0|q4_0>    Sobrescreve quantização do KV cache (K e V)
  --model <arquivo>   Usa um arquivo .gguf local específico
  --port <N>          Sobrescreve a porta HTTP do servidor (padrão: 8080)
  -h, --help          Mostra esta ajuda
EOF
}

if [[ $# -lt 1 ]]; then
    usage
    exit 1
fi

PROFILE="$1"
shift

case "${PROFILE}" in
    qwen35-9b)
        ENV_FILE="${SCRIPT_DIR}/qwen35-9b-agentic.env"
        ;;
    qwen4-iq4xs)
        ENV_FILE="${SCRIPT_DIR}/qwen4-iq4xs-agentic.env"
        ;;
    qwen4-35b)
        ENV_FILE="${SCRIPT_DIR}/qwen4-agentic.env"
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        echo "Perfil desconhecido: ${PROFILE}" >&2
        usage
        exit 1
        ;;
esac

if [[ -f "${ENV_FILE}" ]]; then
    # shellcheck disable=SC1090
    source "${ENV_FILE}"
fi

EXTRA_ARGS=()
EXPLICIT_MODEL=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-think)
            REASONING="off"
            if [[ "${PROFILE}" == qwen4-* ]]; then
                TEMP="0.7"
                TOP_P="0.80"
                TOP_K="20"
                PRESENCE_PENALTY="1.5"
            fi
            shift
            ;;
        --think)
            REASONING="on"
            if [[ "${PROFILE}" == qwen4-* ]]; then
                TEMP="1.0"
                TOP_P="0.95"
                TOP_K="20"
                PRESENCE_PENALTY="0.0"
            fi
            shift
            ;;
        --ctx)
            CTX_SIZE="$2"
            shift 2
            ;;
        --kv)
            CACHE_TYPE_K="$2"
            CACHE_TYPE_V="$2"
            shift 2
            ;;
        --model)
            MODEL_PATH="$2"
            EXPLICIT_MODEL=1
            shift 2
            ;;
        --port)
            PORT="$2"
            shift 2
            ;;
        --)
            shift
            EXTRA_ARGS+=("$@")
            break
            ;;
        *)
            EXTRA_ARGS+=("$1")
            shift
            ;;
    esac
done

if [[ ! -x "${LLAMA_SERVER}" ]]; then
    echo "Erro: binário não encontrado em ${LLAMA_SERVER}" >&2
    echo "Execute primeiro: ./autobuild-vulkan.sh" >&2
    exit 1
fi

export GGML_VK_VISIBLE_DEVICES="${GGML_VK_VISIBLE_DEVICES:-0}"
export OMP_WAIT_POLICY="${OMP_WAIT_POLICY:-PASSIVE}"

ARGS=(
    --host "${HOST:-127.0.0.1}"
    --port "${PORT:-8080}"
    -dev Vulkan0
    -c "${CTX_SIZE:-131072}"
    -np "${PARALLEL_SLOTS:-1}"
    -fa "${FLASH_ATTN:-on}"
    -ctk "${CACHE_TYPE_K:-q8_0}"
    -ctv "${CACHE_TYPE_V:-q8_0}"
    -b "${BATCH_SIZE:-2048}"
    -ub "${UBATCH_SIZE:-512}"
    -t "${THREADS:-6}"
    -tb "${THREADS_BATCH:-6}"
    --load-mode "${LOAD_MODE:-auto}"
    --lazy-mode "${LAZY_MODE:-off}"
    --cache-ram "${CACHE_RAM_MIB:-8192}"
    --cache-reuse "${CACHE_REUSE:-256}"
    --jinja
    --reasoning "${REASONING:-on}"
    --reasoning-format "${REASONING_FORMAT:-deepseek}"
    --temp "${TEMP:-0.7}"
    --top-p "${TOP_P:-0.95}"
    --top-k "${TOP_K:-20}"
    --min-p "${MIN_P:-0.0}"
    --presence-penalty "${PRESENCE_PENALTY:-0.0}"
    --repeat-penalty "${REPEAT_PENALTY:-1.0}"
)

if [[ "${EXPLICIT_MODEL}" == "1" ]]; then
    if [[ ! -f "${MODEL_PATH:-}" ]]; then
        echo "Erro: arquivo de modelo especificado não encontrado: ${MODEL_PATH:-<vazio>}" >&2
        exit 1
    fi
    ARGS+=(-m "${MODEL_PATH}")
    MODEL_DISPLAY="${MODEL_PATH}"
elif [[ -n "${MODEL_PATH:-}" && -f "${MODEL_PATH}" ]]; then
    ARGS+=(-m "${MODEL_PATH}")
    MODEL_DISPLAY="${MODEL_PATH}"
elif [[ -n "${HF_REPO:-}" ]]; then
    if [[ -n "${MODEL_PATH:-}" ]]; then
        echo "Aviso: modelo local não encontrado em ${MODEL_PATH}; usando Hugging Face (-hf ${HF_REPO})."
    fi
    ARGS+=(-hf "${HF_REPO}")
    MODEL_DISPLAY="${HF_REPO} (Hugging Face)"
else
    echo "Erro: nenhum modelo local encontrado (${MODEL_PATH:-vazio}) e HF_REPO não definido." >&2
    exit 1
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
        --fit-ctx "${CTX_SIZE:-131072}"
        --fit-target "${FIT_TARGET_MIB:-256}"
    )
fi

if [[ "${ENABLE_MTP:-0}" == "1" ]]; then
    ARGS+=(
        --spec-type draft-mtp
        --spec-draft-n-max "${SPEC_DRAFT_N_MAX:-1}"
    )
fi

echo "=================================================================="
echo " Perfil       : ${PROFILE} (reasoning=${REASONING:-on}, temp=${TEMP:-0.7}, top_p=${TOP_P:-0.95}, pres_pen=${PRESENCE_PENALTY:-0.0})"
echo " Modelo       : ${MODEL_DISPLAY}"
echo " Contexto     : ${CTX_SIZE:-131072} tokens (KV: ${CACHE_TYPE_K:-q8_0}/${CACHE_TYPE_V:-q8_0}, FA=${FLASH_ATTN:-on})"
echo " Offload      : ${OFFLOAD_MODE:-fit} (fit-target=${FIT_TARGET_MIB:-256} MiB)"
echo " WebUI        : http://${HOST:-127.0.0.1}:${PORT:-8080}/"
echo " Endpoint API : http://${HOST:-127.0.0.1}:${PORT:-8080}/v1"
echo "=================================================================="

exec "${LLAMA_SERVER}" "${ARGS[@]}" "${EXTRA_ARGS[@]}"
