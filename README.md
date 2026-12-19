# Autobuild `llama.cpp` com Vulkan (Model-Agnostic)

Setup automatizado, **agnóstico de modelo** (*model-agnostic*) e pronto para uso agêntico (`contexto longo`, *tool calling*, modo *thinking* alternável e WebUI/API compatível com OpenAI) para compilar e executar qualquer modelo **GGUF** no **`llama.cpp` via backend Vulkan**.

> **Por que Vulkan?** O backend **ggml-vulkan** funciona de forma portátil em GPUs compatíveis com Vulkan (AMD via **Mesa RADV**, Intel ou NVIDIA), sem exigir CUDA ou ROCm — sendo ideal inclusive para GPUs mais antigas que não possuem suporte oficial ao ROCm moderno.

---

## Requisitos Mínimos e Recomendados (VRAM e RAM)

Os requisitos variam conforme o tamanho, a quantização e a janela de contexto do modelo GGUF escolhido:

| Cenário de Uso | VRAM Mínima | RAM Mínima | Observações |
| :--- | :---: | :---: | :--- |
| **Modelos densos leves (3B–9B em Q4/IQ4)** | **6–8 GB** | **16 GB** | Roda **100% na GPU**, inclusive com contexto longo (64k–128k) em arquiteturas com KV eficiente |
| **Modelos densos médios (12B–14B em Q4)** | **8–12 GB** | **16–32 GB** | Com 8 GB de VRAM, parte das camadas faz *offload* automático para a RAM via `--fit on` |
| **Modelos MoE grandes (ex.: 30B–35B ativos ~3B em Q4/IQ4)** | **8 GB** | **32–64 GB** | Camadas densas + KV cache ficam na VRAM; experts MoE e tabelas auxiliares ficam em RAM (64 GB recomendados para manter tudo residente sem *swap* e com *prompt cache* amplo) |
| **Somente CPU (fallback sem GPU)** | — | **16–64 GB** | Possível, mas recomenda-se GPU com suporte a Vulkan para velocidade interativa |

### Pré-requisitos de Software
- **Linux (`x86_64`)** com driver Vulkan funcional (ex.: `mesa-vulkan-drivers` / `vulkan-loader`)
- `git`, `gcc`, `g++` (e `ninja-build` opcional, recomendado)
- Dependências de build Vulkan/CMake/OpenSSL instaladas no sistema **ou** geração automática de `.sysroot` rootless no Fedora (`--sysroot`)

---

## Quick Start (3 Passos)

- [ ] **1. Clonar o repositório**
  ```bash
  git clone https://github.com/Neath/autobuild-llamacpp-vulkan-rx580.git
  cd autobuild-llamacpp-vulkan-rx580
  ```

- [ ] **2. Rodar o Autobuild Vulkan**
  ```bash
  # Detecta automaticamente dependências do sistema ou monta .sysroot rootless no Fedora
  ./autobuild-vulkan.sh
  ```
  > Prefere instalar as dependências globalmente antes?
  > ```bash
  > # Fedora
  > sudo dnf install gcc gcc-c++ cmake ninja-build vulkan-headers vulkan-loader-devel glslc spirv-headers-devel openssl-devel libcurl-devel vulkan-tools
  > ./autobuild-vulkan.sh --system
  >
  > # Ubuntu / Debian
  > sudo apt install build-essential cmake ninja-build libvulkan-dev glslc spirv-headers libssl-dev libcurl4-openssl-dev vulkan-tools
  > ./autobuild-vulkan.sh --system
  > ```

- [ ] **3. Validar a GPU Vulkan e subir qualquer modelo GGUF**
  ```bash
  # Confirma se a GPU aparece como Vulkan0
  ./llama.cpp/build/bin/llama-server --list-devices

  # Opção A: rodar qualquer arquivo .gguf local
  ./start-agentic.sh qwen35-9b --model ./models/seu-modelo.gguf

  # Opção B: rodar direto do Hugging Face (-hf)
  ./llama.cpp/build/bin/llama-server -dev Vulkan0 -hf org/seu-modelo-GGUF:Q4_K_M --fit on -fa on --jinja

  # Opção C: usar um dos perfis de exemplo incluídos (ex.: Qwen3.5-9B ou Qwen4-35B-A3B)
  ./start-agentic.sh qwen35-9b
  ```
  - **WebUI:** `http://127.0.0.1:8080/`
  - **API OpenAI:** `http://127.0.0.1:8080/v1`

> **Modelos não ficam no Git:** a pasta `models/` é ignorada pelo `.gitignore`. Se o `.gguf` local não existir, os perfis fazem *fallback* automático para download via Hugging Face (`-hf`) usando OpenSSL embutido no build.

---

## Estrutura do Repositório

| Arquivo | Função |
| :--- | :--- |
| `autobuild-vulkan.sh` | **Script principal de autobuild**: clona/atualiza `llama.cpp`, resolve dependências (sistema ou `.sysroot` rootless) e compila com Vulkan + otimizações nativas de CPU |
| `rebuild-vulkan.sh` | Wrapper de compatibilidade que chama `autobuild-vulkan.sh` para rebuild rápido |
| `start-agentic.sh` | **Launcher unificado** por perfil `.env`, com suporte a sobrescrever qualquer modelo (`--model`), contexto (`--ctx`), quantização de KV (`--kv`), porta (`--port`) e modo *thinking* (`--think`/`--no-think`) |
| `start-qwen4-agentic.sh` | Launcher legado de exemplo voltado ao perfil `qwen4-agentic.env` (suporta `fit` e `moe_cache`) |
| `*.env` (`qwen35-9b`, `qwen4-iq4xs`, `qwen4-agentic`) | **Perfis de exemplo prontos** demonstrando configurações para modelos densos (~9B em 8 GB VRAM) e MoEs híbridos (~35B em 8 GB VRAM + 32–64 GB RAM) |
| `agentic-models-preset.ini` / `qwen4-models-preset.ini` | **Presets de exemplo** para usar o `llama-server` em modo router multi-modelo (`--models-preset`) |
| `benchmark-candidates.sh` | Roda `llama-fit-params` + `llama-bench` em qualquer `.gguf` (prefill curto/longo e contexto até `d=32768`) + leitura de VRAM/RAM |
| `eval-agentic.py` | Bateria funcional agnóstica de modelo com 5 testes via API `/v1/chat/completions` (Thinking OFF/ON, Tool Calling JSON Schema, síntese didática, Needle-in-a-Haystack) |
| `run-eval-with-server.sh` | Sobe o `llama-server` numa porta isolada (`8089`), mede VRAM/RAM após carga, roda `eval-agentic.py` e encerra o servidor |
| `models/` | Pasta local ignorada pelo Git para armazenar quaisquer arquivos `.gguf` offline |
| `docs/decisoes-tecnicas.md` | Documentação técnica das flags de build, tuning de VRAM/RAM, KV cache, offload híbrido e estabilidade Vulkan |

---

## Como Usar o Autobuild (`autobuild-vulkan.sh`)

```bash
./autobuild-vulkan.sh [opções]
```

| Flag | O que faz |
| :--- | :--- |
| *(sem flags)* | Clona `llama.cpp` na tag testada (`b13019`), auto-detecta dependências (sistema -> `.sysroot` existente -> bootstrap `.sysroot` no Fedora) e compila |
| `--tag <ref>` | Clona/atualiza para uma tag ou commit específico do `llama.cpp` |
| `--latest` | Usa a branch `master` mais recente do `llama.cpp` |
| `--update` | Atualiza o diretório `llama.cpp/` já existente antes de compilar |
| `--clean` | Remove `llama.cpp/build` antes de reconfigurar do zero |
| `--sysroot` | Força uso/criação do `.sysroot/` rootless no Fedora via `dnf download` + `rpm2cpio` (sem `sudo`) |
| `--system` | Exige headers/bibliotecas instalados globalmente no sistema |
| `-j, --jobs <N>` | Define número de threads paralelas na compilação |

### Exemplos de build

```bash
# 1. Build inicial padrão (tag validada b13019)
./autobuild-vulkan.sh

# 2. Build rootless explícito no Fedora (sem instalar pacotes -devel no sistema)
./autobuild-vulkan.sh --sysroot

# 3. Atualizar llama.cpp para o master mais recente com build limpo
./autobuild-vulkan.sh --latest --update --clean

# 4. Rebuild incremental rápido
./rebuild-vulkan.sh
```

### Flags CMake aplicadas pelo Autobuild

- `-DCMAKE_BUILD_TYPE=Release` — otimizações de release
- `-DGGML_VULKAN=ON` — habilita backend Vulkan (`libggml-vulkan.so`) com compilação de shaders via `glslc`
- `-DGGML_NATIVE=ON` — otimiza para as instruções nativas da CPU da máquina onde está compilando
- `-DGGML_LTO=ON` — *Link-Time Optimization*
- `-DGGML_LLAMAFILE=ON` — kernels otimizados em CPU (úteis quando há *offload* parcial ou MoE em RAM)
- `-DGGML_CPU_REPACK=ON` — reempacotamento de pesos em RAM para melhor uso de banda de memória
- `-DGGML_OPENMP=ON` — paralelismo multi-core
- `-DLLAMA_OPENSSL=ON` — suporte HTTPS nativo para baixar modelos direto do Hugging Face (`-hf`)
- `-DGGML_CCACHE=OFF` e `-DLLAMA_BUILD_TESTS=OFF` — compilação direta e mais rápida

---

## Como Usar com Qualquer Modelo (Model-Agnostic)

Você não fica preso a nenhum modelo específico. Há **3 formas simples** de rodar o modelo GGUF que preferir:

### 1. Passando um `.gguf` local direto pela CLI
Use qualquer perfil como base (ex.: `qwen35-9b` para modelo denso 100% GPU, ou `qwen4-iq4xs` para modelo MoE híbrido) e sobrescreva o arquivo com `--model`:

```bash
# Modelo denso local (ex.: Llama, Mistral, Gemma, Qwen, DeepSeek, etc.)
./start-agentic.sh qwen35-9b --model ./models/meu-modelo-8b-Q4_K_M.gguf --ctx 65536 --kv q8_0

# Desligando thinking / reasoning por padrão (para modelos sem reasoning ou automações rápidas)
./start-agentic.sh qwen35-9b --model ./models/meu-modelo.gguf --no-think
```

### 2. Criando seu próprio perfil `.env` ou editando `agentic-models-preset.ini`
Copie um arquivo `.env` existente e ajuste apenas o modelo e o orçamento de memória:

```bash
MODEL_PATH="${SCRIPT_DIR}/models/seu-modelo.gguf"
HF_REPO="org/seu-modelo-GGUF:Q4_K_M"
CTX_SIZE="65536"
CACHE_TYPE_K="q8_0"
CACHE_TYPE_V="q8_0"
FIT_TARGET_MIB="512"   # Folga de VRAM reservada para o sistema/compositor
THREADS="4"            # Ajuste para (núcleos físicos - 1) da sua CPU
```

Para alternar entre vários modelos sob demanda pela mesma API/WebUI, adicione seções `[org/repo:quant]` em `agentic-models-preset.ini` e rode em modo router:

```bash
GGML_VK_VISIBLE_DEVICES=0 OMP_WAIT_POLICY=PASSIVE \
./llama.cpp/build/bin/llama-server \
  --host 127.0.0.1 --port 8080 \
  --models-preset ./agentic-models-preset.ini
```

### 3. Perfis de exemplo incluídos (Referência)

Os perfis abaixo já vêm configurados como **exemplos práticos** de dois cenários distintos:

| Perfil (Exemplo) | Modelo de Exemplo | Alocação | Requisitos Típicos | Uso de Referência |
| :--- | :--- | :--- | :--- | :--- |
| **`qwen35-9b`** | Qwen3.5-9B (`IQ4_XS`) | 100% GPU (`128k`) | 8 GB VRAM / 16 GB RAM | Modelo denso/híbrido rápido em 100% VRAM |
| **`qwen4-iq4xs`** | Qwen4-35B-A3B (`UD-IQ4_XS`) | Híbrido GPU + RAM (`128k`) | 8 GB VRAM / 48–64 GB RAM | Modelo MoE grande com MTP e folga extra de VRAM (`FIT_TARGET_MIB=1024`) |
| **`qwen4-35b`** | Qwen4-35B-A3B (`UD-Q4_K_XL`) | Híbrido GPU + RAM (`64k`) | 8 GB VRAM / 48–64 GB RAM | Exemplo alternativo suportando `OFFLOAD_MODE=fit` ou `moe_cache` |

```bash
# Exemplos de comandos com os perfis de referência
./start-agentic.sh qwen35-9b
./start-agentic.sh qwen35-9b --no-think
./start-agentic.sh qwen4-iq4xs --ctx 65536 --kv q8_0
./start-agentic.sh qwen35-9b --port 8081 -- --metrics --slots
```

### Testando a API OpenAI via `curl`

```bash
curl -s http://127.0.0.1:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "messages": [
      {"role": "system", "content": "Responda em PT-BR de forma curta."},
      {"role": "user", "content": "Explique o que é normalização 3FN em 3 tópicos."}
    ],
    "temperature": 0.6,
    "chat_template_kwargs": {"enable_thinking": false}
  }' | python3 -m json.tool
```

> Em modelos com suporte a *thinking/reasoning*, é possível alternar por requisição via `"chat_template_kwargs": {"enable_thinking": true|false}` sem reiniciar o servidor.

---

## Como Baixar Modelos (Sem Versionar no Git)

1. **Automático via `-hf` (recomendado):** basta apontar `HF_REPO` (ou passar `-hf org/repo:quant` ao `llama-server`) e o próprio `llama.cpp` baixa e gerencia o cache local.
2. **Manual em `models/` (para uso 100% offline):**
   ```bash
   # Exemplo genérico com huggingface-cli / hf:
   hf download <org>/<repositorio-GGUF> <arquivo.gguf> --local-dir ./models

   # Exemplo usando os modelos de referência do repositório:
   hf download unsloth/Qwen3.5-9B-GGUF Qwen3.5-9B-IQ4_XS.gguf --local-dir ./models
   hf download unsloth/Qwen4-35B-A3B-GGUF --include "UD-IQ4_XS/*" --local-dir ./models
   ```

---

## Benchmarks e Bateria de Avaliação Agêntica

Os scripts de benchmark e avaliação funcionam com **qualquer modelo GGUF**:

### 1. Benchmark de alocação e throughput (`benchmark-candidates.sh`)

```bash
# Uso: ./benchmark-candidates.sh <modelo.gguf> [kv: q4_0|q8_0] [ctx] [fit_target_mib] [dense|moe]
./benchmark-candidates.sh ./models/seu-modelo.gguf q8_0 65536 512 dense

# Exemplo com modelo MoE híbrido em 128k:
./benchmark-candidates.sh ./models/Qwen4-35B-A3B-UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf q8_0 131072 1024 moe
```

### 2. Bateria funcional agêntica (`run-eval-with-server.sh` + `eval-agentic.py`)

Testa 5 cenários contra `/v1/chat/completions`:
1. **Thinking OFF** — classificação rápida em JSON estrito
2. **Thinking ON** — análise e correção de bug em Python
3. **Tool Calling** — chamada de função seguindo JSON Schema (`enum`, `array`, `required`)
4. **Síntese didática** — resposta estruturada em tópicos
5. **Needle-in-a-Haystack** — recuperação exata de informação em contexto longo

```bash
# Apontar para qualquer servidor já rodando (qualquer modelo):
python3 ./eval-agentic.py --url http://127.0.0.1:8080 --haystack-chars 120000

# Ou usar o wrapper automatizado com um perfil + modelo customizado:
./run-eval-with-server.sh qwen35-9b 100000 --model ./models/seu-modelo.gguf
```

---

## Troubleshooting (Vulkan / VRAM / Estabilidade)

- **Interface travando ou reset de GPU em prefill longo:**
  - Aumente `FIT_TARGET_MIB` para `1024` (mantém ~1 GiB de VRAM livre para o compositor gráfico/desktop).
  - Reduza `BATCH_SIZE` para `1024` e `UBATCH_SIZE` para `256` (diminui picos de *compute* por *dispatch* Vulkan).
  - Ajuste `THREADS` para `N - 1` (onde `N` é o número de núcleos físicos da sua CPU) para manter o sistema responsivo.
- **Múltiplas GPUs ou dispositivo virtual (`llvmpipe`):**
  - Rode `./llama.cpp/build/bin/llama-server --list-devices` e ajuste `GGML_VK_VISIBLE_DEVICES` para o índice da sua GPU dedicada.
- **Monitorar VRAM em tempo real (GPUs AMD/DRM no Linux):**
  ```bash
  watch -n 1 'awk "{printf \"VRAM usada: %.0f MiB\n\", \$1/1048576}" /sys/class/drm/card*/device/mem_info_vram_used'
  ```
- **Verificar bibliotecas de runtime do binário compilado:**
  ```bash
  ldd ./llama.cpp/build/bin/llama-server | grep -E "vulkan|ssl|ggml"
  ```
  *(Mesmo quando compilado com `--sysroot`, o binário final usa `libvulkan.so.1` e `libssl.so.3` nativos de `/lib64/`.)*

---

## Documentação Aprofundada

Consulte [docs/decisoes-tecnicas.md](docs/decisoes-tecnicas.md) para detalhes sobre a compilação Vulkan, estratégia `.sysroot` rootless, dimensionamento de VRAM/RAM, quantização de KV cache e tuning para modelos densos e MoE.
