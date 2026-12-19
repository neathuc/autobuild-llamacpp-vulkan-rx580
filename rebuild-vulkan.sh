#!/usr/bin/env bash
set -euo pipefail

# Wrapper de compatibilidade: delega para o autobuild principal mantendo
# o comportamento de rebuild rápido com Vulkan + RX 580.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "${SCRIPT_DIR}/autobuild-vulkan.sh" "$@"
