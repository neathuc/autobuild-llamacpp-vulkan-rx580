# Autobuild `llama.cpp` Vulkan — AMD RX 580 (Polaris)

Setup completo, reproduzível e pronto para uso agêntico (`128k` de contexto, *tool calling*, modo *thinking* alternável e WebUI/API OpenAI) para compilar e rodar o **`llama.cpp` via Vulkan (RADV)** em **AMD Radeon RX 580 8 GB (Polaris 10)** combinada com **64 GB DDR4-3200** e **Ryzen 5 3500X** no **Fedora Workstation (GNOME/Wayland)**.

> **Por que Vulkan?** A família **AMD Polaris (RX 400/500)** não tem suporte oficial no ROCm moderno. O backend **ggml-vulkan** sobre o driver open-source **Mesa RADV** entrega aceleração total na RX 580 sem drivers proprietários e com excelente estabilidade no Linux.

---

## Hardware & Ambiente Alvo

| Componente | Especificação | Papel no Setup |
| :--- | :--- | :--- |
| **GPU** | Sapphire AMD Radeon RX 580 **8 GB** (Polaris 10) | Backend `Vulkan0` (Mesa RADV). Roda modelos 9B 100% em VRAM ou camadas densas + KV cache de MoEs 35B |
| **RAM** | **64 GB DDR4-3200** CL16 | Armazena experts MoE, tabela PLE/Engram (~11,5 GB) e cache de prompt (`8–16 GiB`) sem swap |
| **CPU** | AMD Ryzen 5 3500X (6C / 6T, Zen 2) | Compilado com `-DGGML_NATIVE=ON` + `LLAMAFILE` + `CPU_REPACK` + `OpenMP` |
| **SO** | Fedora Workstation (GNOME / Wayland) | Suporta build via `dnf` nativo **ou** build 100% **rootless** com `.sysroot` local |

---

## Quick Start (3 Passos)

- [ ] **1. Clonar o repositório**
  ```bash
  git clone https://github.com/Neath/autobuild-llamacpp-vulkan-rx580.git
  cd autobuild-llamacpp-vulkan-rx580
  ```

- [ ] **2. Rodar o Autobuild Vulkan**
  ```bash
  # Recomendado: detecta tudo automaticamente (usa pacotes do sistema ou monta .sysroot rootless no Fedora)
  ./autobuild-vulkan.sh
  ```
  > Prefere instalar as dependências globalmente no Fedora antes?
  > ```bash
  > sudo dnf install gcc gcc-c++ cmake ninja-build vulkan-headers vulkan-loader-devel glslc spirv-headers-devel openssl-devel libcurl-devel vulkan-tools
  > ./autobuild-vulkan.sh --system
  > ```

- [ ] **3. Validar a RX 580 e subir o servidor**
  ```bash
  # Confirma se a RX 580 aparece como Vulkan0
  ./llama.cpp/build/bin/llama-server --list-devices

  # Sobe o perfil rápido (100% na RX 580 com 128k de contexto)
  ./start-agentic.sh qwen35-9b
  ```
  - **WebUI:** `http://127.0.0.1:8080/`
  - **API OpenAI:** `http://127.0.0.1:8080/v1`

> **Modelos não ficam no Git:** se o `.gguf` ainda não estiver em `models/`, o `start-agentic.sh` baixa automaticamente do Hugging Face usando `-hf` (via OpenSSL embutido no build).

---

## Estrutura do Repositório

| Arquivo | Função |
| :--- | :--- |
| `autobuild-vulkan.sh` | **Script principal de autobuild**: clona/atualiza `llama.cpp`, resolve dependências (sistema ou `.sysroot` rootless) e compila com flags otimizadas para RX 580 + Zen 2 |
| `rebuild-vulkan.sh` | Wrapper de compatibilidade que chama `autobuild-vulkan.sh` para rebuild rápido |
| `start-agentic.sh` | **Launcher unificado** por perfil (`qwen35-9b`, `qwen4-iq4xs`, `qwen4-35b`) com flags práticas (`--think`, `--no-think`, `--ctx`, `--kv`, `--model`, `--port`) |
| `start-qwen4-agentic.sh` | Launcher legado dedicado ao `qwen4-agentic.env` (suporta modo `fit` e `moe_cache`) |
| `qwen35-9b-agentic.env` | Perfil **Qwen3.5-9B (`IQ4_XS`)**: 100% na RX 580, 128k contexto, KV `q8_0/q4_0` |
| `qwen4-iq4xs-agentic.env` | Perfil **Qwen4-35B-A3B (`UD-IQ4_XS`)**: híbrido RX 580 + 64 GB RAM, 128k contexto, MTP ligado, ajustes seguros Polaris |
| `qwen4-agentic.env` | Perfil **Qwen4-35B-A3B (`UD-Q4_K_XL`)**: 64k contexto, suporta `OFFLOAD_MODE=fit` ou `moe_cache` |
| `agentic-models-preset.ini` | Preset multi-modelo para usar o `llama-server` em modo router (`--models-preset`) com 128k |
| `qwen4-models-preset.ini` | Preset multi-modelo focado em Qwen4 64k |
| `benchmark-candidates.sh` | Roda `llama-fit-params` + `llama-bench` (prefill curto/longo e contexto até `d=32768`) + leitura de VRAM/RAM |
| `eval-agentic.py` | Bateria funcional com 5 testes reais via API `/v1/chat/completions` (Thinking OFF/ON, Tool Calling JSON Schema, Estudos PT-BR, Needle-in-a-Haystack) |
| `run-eval-with-server.sh` | Sobe o `llama-server` temporariamente numa porta dedicada (`8089`), mede VRAM/RAM após carga, executa `eval-agentic.py` e encerra o servidor no final |
| `models/` | Pasta local ignorada pelo Git (`.gitignore`) para armazenar `.gguf` offline |
| `docs/decisoes-tecnicas.md` | Documentação aprofundada de **tudo que foi feito** e o racional técnico de cada parâmetro |

---

## Como Usar o Autobuild (`autobuild-vulkan.sh`)

### Opções disponíveis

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
| `-j, --jobs <N>` | Define número de threads paralelas na compilação (padrão: até `6`) |

### Exemplos práticos de build

```bash
# 1. Build inicial padrão (tag validada b13019)
./autobuild-vulkan.sh

# 2. Build rootless explícito no Fedora (sem instalar -devel no sistema)
./autobuild-vulkan.sh --sysroot

# 3. Atualizar llama.cpp para o master mais recente com build limpo
./autobuild-vulkan.sh --latest --update --clean

# 4. Rebuild incremental rápido após algum ajuste local
./rebuild-vulkan.sh
```

### Flags CMake aplicadas pelo Autobuild

- `-DCMAKE_BUILD_TYPE=Release` — otimizações máximas de release
- `-DGGML_VULKAN=ON` — habilita backend Vulkan (`libggml-vulkan.so`) com compilação de shaders via `glslc`
- `-DGGML_NATIVE=ON` — ativa instruções nativas da CPU (`AVX2`, `FMA`, microarquitetura Zen 2)
- `-DGGML_LTO=ON` — *Link-Time Optimization* entre módulos
- `-DGGML_LLAMAFILE=ON` — kernels otimizados em CPU (crucial para experts MoE fora da VRAM)
- `-DGGML_CPU_REPACK=ON` — reempacotamento de pesos em RAM para extrair mais banda DDR4
- `-DGGML_OPENMP=ON` — paralelismo multi-core eficiente
- `-DLLAMA_OPENSSL=ON` — permite baixar modelos direto do Hugging Face com `-hf`
- `-DGGML_CCACHE=OFF` e `-DLLAMA_BUILD_TESTS=OFF` — build direto e rápido sem overhead desnecessário

---

## Perfis e Uso do Servidor (`start-agentic.sh`)

### Comparativo dos Perfis

| Perfil | Modelo | Quantização | Onde Roda | Contexto | Melhor Para |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`qwen35-9b`** *(Recomendado p/ agilidade)* | Qwen3.5-9B | `IQ4_XS` (~5 GiB) | **100% RX 580 8 GB** | `131072` (128k) | Uso diário rápido, automações, tool calling, estudos e código ágil |
| **`qwen4-iq4xs`** *(Recomendado p/ raciocínio pesado)* | Qwen4-35B-A3B | `UD-IQ4_XS` (~30 GiB) | **Híbrido:** RX 580 + 64 GB RAM | `131072` (128k) | Tarefas complexas, arquitetura, debug profundo, MTP ligado, ajustes seguros Polaris |
| **`qwen4-35b`** | Qwen4-35B-A3B | `UD-Q4_K_XL` | **Híbrido:** RX 580 + 64 GB RAM | `65536` (64k) | Máxima precisão do Qwen4-35B com suporte a `fit` ou `moe_cache` |

### Comandos do dia a dia

```bash
# Modo padrão (thinking ligado — ideal para código e estudos)
./start-agentic.sh qwen35-9b

# Modo sem thinking (respostas imediatas — ideal para automações e classificação)
./start-agentic.sh qwen35-9b --no-think

# Qwen4-35B-A3B híbrido com 128k e ajustes estáveis para Polaris + GNOME
./start-agentic.sh qwen4-iq4xs

# Reduzir contexto para 64k e usar KV q8_0/q8_0
./start-agentic.sh qwen35-9b --ctx 65536 --kv q8_0

# Subir em outra porta ou com um GGUF específico
./start-agentic.sh qwen35-9b --port 8081 --model ./models/outro-modelo.gguf

# Passar flags extras diretamente ao llama-server (após --)
./start-agentic.sh qwen35-9b -- --metrics --slots
```

### Modo Multi-Modelo (Router com `--models-preset`)

Para alternar entre modelos sob demanda pela mesma API/WebUI sem reiniciar manualmente:

```bash
GGML_VK_VISIBLE_DEVICES=0 OMP_WAIT_POLICY=PASSIVE \
./llama.cpp/build/bin/llama-server \
  --host 127.0.0.1 --port 8080 \
  --models-preset ./agentic-models-preset.ini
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

> Você pode ligar ou desligar o raciocínio **por requisição** usando `"chat_template_kwargs": {"enable_thinking": true|false}` sem precisar reiniciar o servidor.

---

## Como Baixar os Modelos (Sem Versionar no Git)

Os arquivos `.gguf` ocupam dezenas de gigabytes e são bloqueados pelo `.gitignore`. Há duas formas de obtê-los:

1. **Automática (recomendada):** rode `./start-agentic.sh qwen35-9b` ou `./start-agentic.sh qwen4-iq4xs`. Se o arquivo local em `models/` não existir, o script faz fallback automático para `-hf <repo>` e o `llama-server` baixa e gerencia o cache sozinho.
2. **Manual em `models/` (para uso 100% offline):**
   ```bash
   # Exemplo usando huggingface-cli / hf:
   hf download unsloth/Qwen3.5-9B-GGUF Qwen3.5-9B-IQ4_XS.gguf \
     --local-dir ./models

   hf download unsloth/Qwen4-35B-A3B-GGUF \
     --include "UD-IQ4_XS/*" \
     --local-dir ./models
   ```
   Caminhos esperados pelos perfis `.env`:
   - `models/Qwen3.5-9B-IQ4_XS.gguf`
   - `models/Qwen4-35B-A3B-UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf`

---

## Benchmarks e Bateria de Avaliação Agêntica

### 1. Benchmark de alocação e throughput (`benchmark-candidates.sh`)

Mede alocação de camadas (`llama-fit-params`), velocidade de prefill (`pp512`, `pp4096`), geração (`tg128`) e degradação em contexto longo (`d=8192`, `d=32768`):

```bash
# Modelo denso (100% RX 580)
./benchmark-candidates.sh ./models/Qwen3.5-9B-IQ4_XS.gguf q4_0 131072 256 dense

# Modelo MoE híbrido (RX 580 + 64 GB RAM)
./benchmark-candidates.sh ./models/Qwen4-35B-A3B-UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf q8_0 131072 1024 moe
```

### 2. Bateria funcional agêntica (`run-eval-with-server.sh` + `eval-agentic.py`)

Testa 5 cenários reais:
1. **Thinking OFF** — classificação rápida retornando JSON estrito em PT-BR
2. **Thinking ON** — debug e correção de bug sutil em Python
3. **Tool Calling** — chamada estruturada de função com JSON Schema (`enum`, `array`, `required`)
4. **Assistente de Estudos** — síntese didática em PT-BR
5. **Needle-in-a-Haystack** — recuperação exata de informação escondida no meio de um documento longo

```bash
# Sobe o servidor na porta 8089, mede VRAM/RAM, roda os 5 testes e encerra o servidor
./run-eval-with-server.sh qwen35-9b 100000

# Rodar apenas o teste de Needle-in-a-Haystack (~30k tokens)
ONLY_NEEDLE=1 ./run-eval-with-server.sh qwen4-iq4xs 120000

# Ou apontar eval-agentic.py para um servidor já em execução
python3 ./eval-agentic.py --url http://127.0.0.1:8080 --haystack-chars 120000
```

---

## Troubleshooting (RX 580 / Polaris / Wayland)

- **Desktop travando ou reset de GPU em prefill longo:**
  - Aumente `FIT_TARGET_MIB` para `1024` (deixa ~1 GiB livre na RX 580 para GNOME/Wayland e navegador).
  - Mantenha `BATCH_SIZE=1024`, `UBATCH_SIZE=256` e `THREADS=5` (reserva 1 núcleo do Ryzen 5 3500X para o SO).
  - Evite rodar jogos/aceleração pesada no navegador enquanto carrega 128k na VRAM.
- **Monitorar VRAM da RX 580 em tempo real:**
  ```bash
  watch -n 1 'awk "{printf \"VRAM usada: %.0f MiB\n\", \$1/1048576}" /sys/class/drm/card*/device/mem_info_vram_used'
  ```
- **Checar se o binário está usando apenas bibliotecas do sistema em runtime:**
  ```bash
  ldd ./llama.cpp/build/bin/llama-server | grep -E "vulkan|ssl|ggml"
  ```
  *(Mesmo quando compilado com `--sysroot`, o binário final usa `libvulkan.so.1` e `libssl.so.3` nativos de `/lib64/`.)*

---

## Documentação Aprofundada

Veja [docs/decisoes-tecnicas.md](docs/decisoes-tecnicas.md) para o registro completo de tudo o que foi feito na engenharia deste setup, incluindo o racional do `.sysroot` rootless, estratégia de KV cache, Engram PLE, MTP e tuning de estabilidade para AMD Polaris.
