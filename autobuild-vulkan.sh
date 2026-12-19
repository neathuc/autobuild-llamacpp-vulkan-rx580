#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SYSROOT_ROOT="${SCRIPT_DIR}/.sysroot"
SYSROOT="${SYSROOT_ROOT}/usr"
SRC_DIR="${SCRIPT_DIR}/llama.cpp"
BUILD_DIR="${SRC_DIR}/build"

LLAMA_REPO_URL="${LLAMA_REPO_URL:-https://github.com/ggml-org/llama.cpp.git}"
DEFAULT_TAG="b13019"

TARGET_REF="${DEFAULT_TAG}"
USE_LATEST=0
DO_UPDATE=0
DO_CLEAN=0
DEPS_MODE="auto" # auto | system | sysroot
JOBS="$(nproc 2>/dev/null || echo 6)"
if [[ "${JOBS}" -gt 6 ]]; then
    JOBS=6
fi

FEDORA_BUILD_PKGS=(
    cmake
    ninja-build
    gcc
    gcc-c++
    vulkan-headers
    vulkan-loader-devel
    glslc
    spirv-headers-devel
    openssl-devel
    libcurl-devel
    vulkan-tools
)

FEDORA_SYSROOT_PKGS=(
    cmake
    vulkan-headers
    vulkan-loader-devel
    glslc
    spirv-headers-devel
    openssl-devel
    libcurl-devel
    vulkan-tools
    rhash
    krb5-libs
    libidn2-devel
    libnghttp2-devel
    libnghttp3
    libpsl-devel
    ngtcp2-devel
    pcre2-devel
)

usage() {
    cat <<EOF
Uso: ./autobuild-vulkan.sh [opções]

Compila o llama.cpp otimizado para AMD RX 580 (Polaris / Vulkan RADV) + CPU x86_64.
Faz clone automático do llama.cpp se necessário e detecta dependências do sistema
ou do .sysroot local (modo rootless no Fedora).

Opções:
  --tag <ref>      Tag ou commit do llama.cpp ao clonar (padrão testado: ${DEFAULT_TAG})
  --latest         Usa a branch principal (master) mais recente do llama.cpp
  --update         Atualiza o repositório llama.cpp existente antes de compilar
  --clean          Remove llama.cpp/build antes de reconfigurar e compilar
  --sysroot        Força build usando .sysroot local (baixa RPMs no Fedora sem sudo)
  --system         Força build usando headers/bibliotecas instalados no sistema
  -j, --jobs <N>   Número de jobs paralelos na compilação (padrão: ${JOBS})
  -h, --help       Mostra esta ajuda

Exemplos:
  ./autobuild-vulkan.sh                  # Auto-detecta tudo e compila (tag ${DEFAULT_TAG})
  ./autobuild-vulkan.sh --sysroot        # Cria .sysroot rootless no Fedora e compila
  ./autobuild-vulkan.sh --latest --update --clean
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --tag)
            TARGET_REF="$2"
            USE_LATEST=0
            shift 2
            ;;
        --latest)
            USE_LATEST=1
            shift
            ;;
        --update)
            DO_UPDATE=1
            shift
            ;;
        --clean)
            DO_CLEAN=1
            shift
            ;;
        --sysroot)
            DEPS_MODE="sysroot"
            shift
            ;;
        --system)
            DEPS_MODE="system"
            shift
            ;;
        -j|--jobs)
            JOBS="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Opção desconhecida: $1" >&2
            usage
            exit 1
            ;;
    esac
done

log() {
    echo "[autobuild] $*"
}

die() {
    echo "[autobuild] ERRO: $*" >&2
    exit 1
}

has_system_deps() {
    command -v cmake >/dev/null 2>&1 \
        && command -v glslc >/dev/null 2>&1 \
        && [[ -f /usr/include/vulkan/vulkan.h ]] \
        && [[ -f /usr/include/openssl/ssl.h ]] \
        && [[ -d /usr/share/cmake/SPIRV-Headers || -d /usr/lib64/cmake/SPIRV-Headers || -f /usr/include/spirv/unified1/spirv.h ]]
}

has_local_sysroot() {
    [[ -x "${SYSROOT}/bin/cmake" ]] \
        && [[ -x "${SYSROOT}/bin/glslc" ]] \
        && [[ -f "${SYSROOT}/include/vulkan/vulkan.h" ]] \
        && [[ -f "${SYSROOT}/include/openssl/ssl.h" ]]
}

bootstrap_fedora_sysroot() {
    command -v dnf >/dev/null 2>&1 || die "Modo --sysroot automático requer Fedora (dnf não encontrado)."
    command -v rpm2cpio >/dev/null 2>&1 || die "rpm2cpio não encontrado."
    command -v cpio >/dev/null 2>&1 || die "cpio não encontrado."

    local tmp_rpms
    tmp_rpms="$(mktemp -d "${TMPDIR:-/tmp}/llamacpp-sysroot-rpms.XXXXXX")"
    trap 'rm -rf "${tmp_rpms}"' RETURN

    log "Baixando pacotes RPM de desenvolvimento no Fedora (sem sudo)..."
    dnf download --resolve --destdir="${tmp_rpms}" "${FEDORA_SYSROOT_PKGS[@]}"

    mkdir -p "${SYSROOT_ROOT}"
    log "Extraindo RPMs em ${SYSROOT_ROOT}..."
    for rpm_file in "${tmp_rpms}"/*.rpm; do
        [[ -f "${rpm_file}" ]] || continue
        (cd "${SYSROOT_ROOT}" && rpm2cpio "${rpm_file}" | cpio -idmu --quiet)
    done

    has_local_sysroot || die "Falha ao montar .sysroot completo em ${SYSROOT}."
    log ".sysroot pronto em ${SYSROOT_ROOT}"
}

ensure_source() {
    command -v git >/dev/null 2>&1 || die "git não encontrado no PATH."

    if [[ ! -d "${SRC_DIR}/.git" ]]; then
        if [[ "${USE_LATEST}" == "1" ]]; then
            log "Clonando llama.cpp (master mais recente)..."
            git clone --depth 1 "${LLAMA_REPO_URL}" "${SRC_DIR}"
        else
            log "Clonando llama.cpp na referência testada (${TARGET_REF})..."
            git clone --depth 1 --branch "${TARGET_REF}" "${LLAMA_REPO_URL}" "${SRC_DIR}"
        fi
    elif [[ "${DO_UPDATE}" == "1" ]]; then
        if [[ "${USE_LATEST}" == "1" ]]; then
            log "Atualizando llama.cpp para master mais recente..."
            git -C "${SRC_DIR}" fetch --depth 1 origin master
            git -C "${SRC_DIR}" checkout -B master FETCH_HEAD
        else
            log "Atualizando llama.cpp para ${TARGET_REF}..."
            git -C "${SRC_DIR}" fetch --depth 1 origin tag "${TARGET_REF}" 2>/dev/null \
                || git -C "${SRC_DIR}" fetch --depth 1 origin "${TARGET_REF}"
            git -C "${SRC_DIR}" checkout FETCH_HEAD
        fi
    else
        local cur_rev
        cur_rev="$(git -C "${SRC_DIR}" describe --tags --always 2>/dev/null || git -C "${SRC_DIR}" rev-parse --short HEAD)"
        log "Usando llama.cpp existente em ${SRC_DIR} (${cur_rev}). Use --update para atualizar."
    fi
}

# 1. Verifica compilador base
CC_BIN="${CC:-$(command -v gcc || true)}"
CXX_BIN="${CXX:-$(command -v g++ || true)}"
[[ -n "${CC_BIN}" && -n "${CXX_BIN}" ]] || die "gcc e g++ são obrigatórios. No Fedora: sudo dnf install gcc gcc-c++"

# 2. Resolve dependências (sistema vs .sysroot)
USE_SYSROOT=0
case "${DEPS_MODE}" in
    system)
        has_system_deps || die "Dependências de build ausentes no sistema. No Fedora rode:
  sudo dnf install ${FEDORA_BUILD_PKGS[*]}"
        USE_SYSROOT=0
        ;;
    sysroot)
        if ! has_local_sysroot; then
            bootstrap_fedora_sysroot
        fi
        USE_SYSROOT=1
        ;;
    auto)
        if has_system_deps; then
            USE_SYSROOT=0
            log "Dependências detectadas no sistema (/usr)."
        elif has_local_sysroot; then
            USE_SYSROOT=1
            log "Usando .sysroot local existente em ${SYSROOT}."
        elif command -v dnf >/dev/null 2>&1 && command -v rpm2cpio >/dev/null 2>&1 && command -v cpio >/dev/null 2>&1; then
            log "Dependências Vulkan/CMake/OpenSSL não encontradas no sistema."
            log "Iniciando bootstrap automático do .sysroot rootless (Fedora)..."
            bootstrap_fedora_sysroot
            USE_SYSROOT=1
        else
            die "Dependências Vulkan/OpenSSL/CMake ausentes.
Instale no sistema:
  Fedora: sudo dnf install ${FEDORA_BUILD_PKGS[*]}
  Ubuntu/Debian: sudo apt install build-essential cmake ninja-build libvulkan-dev glslc spirv-headers libssl-dev libcurl4-openssl-dev vulkan-tools"
        fi
        ;;
esac

# 3. Garante código-fonte do llama.cpp
ensure_source

if [[ "${DO_CLEAN}" == "1" && -d "${BUILD_DIR}" ]]; then
    log "Limpando diretório de build ${BUILD_DIR}..."
    rm -rf "${BUILD_DIR}"
fi

# 4. Ambiente de compilação
export CC="${CC_BIN}"
export CXX="${CXX_BIN}"
export CCACHE_DISABLE=1

CMAKE_ARGS=(
    -S "${SRC_DIR}"
    -B "${BUILD_DIR}"
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_C_COMPILER="${CC_BIN}"
    -DCMAKE_CXX_COMPILER="${CXX_BIN}"
    -DGGML_CCACHE=OFF
    -DGGML_VULKAN=ON
    -DGGML_NATIVE=ON
    -DGGML_LTO=ON
    -DGGML_LLAMAFILE=ON
    -DGGML_CPU_REPACK=ON
    -DGGML_OPENMP=ON
    -DLLAMA_OPENSSL=ON
    -DLLAMA_BUILD_TESTS=OFF
)

if command -v ninja >/dev/null 2>&1; then
    CMAKE_ARGS+=(-G Ninja)
    log "Gerador CMake: Ninja"
else
    log "Ninja não encontrado; usando gerador padrão (Unix Makefiles)."
fi

if [[ "${USE_SYSROOT}" == "1" ]]; then
    export PATH="${SYSROOT}/bin:${PATH}"
    export LD_LIBRARY_PATH="${SYSROOT}/lib64${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
    CMAKE_ARGS+=(
        -DCMAKE_PREFIX_PATH="${SYSROOT}"
        -DVulkan_INCLUDE_DIR="${SYSROOT}/include"
        -DVulkan_LIBRARY="${SYSROOT}/lib64/libvulkan.so"
        -DVulkan_GLSLC_EXECUTABLE="${SYSROOT}/bin/glslc"
        -DSPIRV-Headers_DIR="${SYSROOT}/share/cmake/SPIRV-Headers"
        -DOPENSSL_ROOT_DIR="${SYSROOT}"
    )
fi

log "Configurando CMake (Vulkan ON, Native ON, LTO ON, OpenSSL ON)..."
cmake "${CMAKE_ARGS[@]}"

log "Compilando llama.cpp com ${JOBS} jobs paralelos..."
cmake --build "${BUILD_DIR}" --parallel "${JOBS}"

echo ""
echo "=================================================================="
echo " Build concluído com sucesso!"
echo " Binários em : ${BUILD_DIR}/bin"
echo " Próximo passo:"
echo "   ${BUILD_DIR}/bin/llama-server --list-devices"
echo "   ./start-agentic.sh qwen35-9b"
echo "=================================================================="
