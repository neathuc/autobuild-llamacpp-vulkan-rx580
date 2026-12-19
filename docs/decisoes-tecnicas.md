# Decisões Técnicas e Arquitetura do Setup

Este documento explica o **racional técnico** por trás do autobuild e dos scripts de execução do `llama.cpp` com backend **Vulkan**, de forma **agnóstica de modelo** (*model-agnostic*) e adaptável a diferentes faixas de VRAM e RAM.

---

## 1. Por que compilar do fonte com Vulkan (`ggml-vulkan`)

1. **Portabilidade de GPU sem ROCm/CUDA:** o backend **ggml-vulkan** funciona sobre qualquer driver Vulkan compatível (como **Mesa RADV** em GPUs AMD — incluindo gerações sem suporte oficial ao ROCm moderno — além de GPUs Intel e NVIDIA), sem exigir drivers proprietários no Linux.
2. **Suporte a arquiteturas modernas (tag padrão `b13019`):** a referência padrão do `autobuild-vulkan.sh` (`b13019`, atualizável via `--latest` ou `--tag <ref>`) traz recursos essenciais para modelos atuais:
   - **Auto-fit de memória** (`--fit on`, `--fit-ctx`, `--fit-target`) para distribuir camadas automaticamente entre VRAM e RAM
   - **MoE Cache LRU** (`-cmoe`, `--moe-cache-mib`) para modelos *Mixture-of-Experts*
   - **Arquiteturas híbridas** (ex.: camadas recorrentes/DeltaNet + Full Attention)
   - **Controle de residência de memória** (`--load-mode`, `--lazy-mode`) para tabelas auxiliares grandes (ex.: *Per-Layer Embeddings* / Engram)
   - **Decodificação especulativa MTP** (`--spec-type draft-mtp`) quando suportada pelo modelo
   - **Templates Jinja** (`--jinja`) com *tool calling* estruturado e campo separado de raciocínio (`--reasoning`, `--reasoning-format`)
3. **Flags de compilação pensadas para inferência GPU + CPU híbrida:**
   - `-DGGML_NATIVE=ON`: ativa automaticamente as extensões suportadas pela CPU local (ex.: AVX2/FMA) no momento do build.
   - `-DGGML_LTO=ON`: otimização em tempo de linkagem entre módulos.
   - `-DGGML_LLAMAFILE=ON` + `-DGGML_CPU_REPACK=ON`: acelera camadas executadas em CPU/RAM (especialmente útil em modelos maiores que a VRAM ou MoEs com experts em RAM).
   - `-DLLAMA_OPENSSL=ON`: habilita download direto via HTTPS do Hugging Face (`-hf`).
   - `-DGGML_CCACHE=OFF`: evita conflitos de cache quando flags nativas/LTO mudam entre builds.

---

## 2. Estratégia `.sysroot` Rootless (Fedora)

Nem sempre o usuário deseja (ou pode) instalar dezenas de pacotes `-devel` globalmente no sistema operacional.

### Como funciona
- Quando `cmake`, `glslc` ou os headers `vulkan-headers` / `openssl-devel` / `spirv-headers-devel` não estão instalados em `/usr`, o `autobuild-vulkan.sh` consegue montar um **sysroot local em `.sysroot/`** (no Fedora) baixando os RPMs oficiais com `dnf download --resolve` e extraindo-os com `rpm2cpio | cpio -idmu`, **sem `sudo`**.
- **Runtime limpo:** os binários resultantes (`llama-server`, `libggml-vulkan.so`, etc.) fazem link dinâmico contra `/lib64/libvulkan.so.1`, `/lib64/libssl.so.3` e `/lib64/libcrypto.so.3` nativos do sistema. O `.sysroot/` só é usado durante a compilação.
- **Modos do script:**
  - `auto` (padrão): usa `/usr` se as dependências estiverem instaladas -> senão reutiliza `.sysroot/` se existir -> senão cria `.sysroot/` automaticamente no Fedora.
  - `--system`: força uso exclusivamente de bibliotecas do sistema.
  - `--sysroot`: força uso/criação do `.sysroot/` local.

---

## 3. Tuning de Estabilidade Vulkan (Desktop + Contexto Longo)

Em máquinas de uso diário (com compositor gráfico desktop e navegador abertos), geralmente há **1 a 1,5 GiB a menos de VRAM livre** do que o total físico da GPU. Saturar 100% da VRAM ou disparar *batches* muito grandes em prefills longos pode causar engasgos na interface ou *GPU timeout/reset*.

| Parâmetro | Valor Seguro Recomendado | Motivo Técnico |
| :--- | :--- | :--- |
| `GGML_VK_VISIBLE_DEVICES=0` + `-dev Vulkan0` | GPU dedicada | Isola o dispositivo físico e evita fallback acidental para renderizador em software (`llvmpipe`) |
| `OMP_WAIT_POLICY=PASSIVE` | Passivo | Reduz contenção de CPU entre threads OpenMP, compositor gráfico e driver Vulkan |
| `FIT_TARGET_MIB` | `512` a `1024` MiB | Reserva folga na VRAM para o ambiente gráfico e buffers temporários do driver Vulkan |
| `BATCH_SIZE` / `UBATCH_SIZE` | `1024` / `256` | Diminui picos de *compute* e tempo por *dispatch* em prefills longos (previne *hang/reset* em GPUs de entrada/intermediárias) |
| `THREADS` / `THREADS_BATCH` | `(núcleos físicos - 1)` | Reserva 1 núcleo da CPU para manter o SO responsivo durante inferência híbrida |
| `FLASH_ATTN=on` (`-fa on`) | Ligado | Reduz o consumo de memória do KV cache e melhora escalabilidade em contextos de 64k–128k |
| `PARALLEL_SLOTS=1` (`-np 1`) | 1 slot | Direciona todo o orçamento de KV cache para a sessão ativa |

---

## 4. Padrões de Alocação por Faixa de Memória (Model-Agnostic)

Os perfis `.env` incluídos no repositório servem como **templates de referência** para dois padrões de memória:

### Padrão A — Modelo 100% na GPU (ex.: 8 GB VRAM, 16 GB RAM)
- **Indicado para:** modelos densos ou híbridos de **3B a 9B** em quantizações `Q4_K_M` / `IQ4_XS` (~4–5,5 GiB de pesos).
- **KV Cache quantizado (`K=q8_0`, `V=q4_0` ou `q8_0/q8_0`):** manter `K` em `q8_0` preserva qualidade em contexto longo enquanto `V` em `q4_0` economiza VRAM quando se busca 128k dentro de 8 GB.
- **Prompt cache (`CACHE_RAM_MIB=8192`, `CACHE_REUSE=256`):** reutiliza prefixos comuns em loops agênticos.
- **Exemplo incluído:** `qwen35-9b-agentic.env` (usando Qwen3.5-9B `IQ4_XS` como referência).

### Padrão B — Híbrido GPU + RAM para Modelos MoE / Grandes (ex.: 8 GB VRAM, 32–64 GB RAM)
- **Indicado para:** modelos *Mixture-of-Experts* (ex.: 30B–35B totais com poucos bilhões de parâmetros ativos por token) ou modelos densos maiores que a VRAM.
- **Estratégia `--fit on` (`OFFLOAD_MODE=fit`):** mantém automaticamente camadas densas, atenção e KV cache na VRAM, preenchendo o restante da GPU até o limite de `FIT_TARGET_MIB` e alocando os experts excedentes na RAM.
- **Alternativa `OFFLOAD_MODE=moe_cache`:** usa `-ngl 99 -cmoe --moe-cache-mib 2048 --fit off` para manter um cache LRU dinâmico dos experts mais acessados na VRAM.
- **Residência em RAM (`LOAD_MODE=none` + `LAZY_MODE=off`):** quando há **48–64 GB de RAM**, carregar todo o modelo (e eventuais tabelas auxiliares grandes) direto em RAM no boot elimina *page-faults* de disco durante a geração. Em máquinas com **16–32 GB de RAM**, prefira `LOAD_MODE=auto` (mmap).
- **MTP opcional (`ENABLE_MTP=1`):** para modelos que embutem cabeça *Multi-Token Prediction* (como o exemplo Qwen4-35B-A3B), `--spec-type draft-mtp --spec-draft-n-max 1` melhora tokens/s quando o gargalo é banda de RAM. Em modelos sem MTP, mantenha `ENABLE_MTP=0`.
- **Exemplos incluídos:** `qwen4-iq4xs-agentic.env` e `qwen4-agentic.env`.

---

## 5. Sampling & Modo Thinking

O `start-agentic.sh` mantém `--jinja` e `--reasoning-format deepseek` ativos para compatibilidade com clientes OpenAI-compatible que separam `reasoning_content` e `tool_calls`.

- **Modelos com suporte a reasoning/thinking:** use `--think` ou `--no-think` no boot, ou controle por requisição com `chat_template_kwargs.enable_thinking`.
- **Modelos tradicionais (sem thinking):** inicie com `--no-think` e ajuste `TEMP`, `TOP_P`, `TOP_K` e `PRESENCE_PENALTY` conforme a recomendação do modelo escolhido.

---

## 6. Suíte de Benchmark e Validação

1. **`benchmark-candidates.sh`:** aceita qualquer `.gguf` e mede alocação estimada (`llama-fit-params`) + velocidade em prefill curto/longo (`p=512,4096`), geração (`n=128`) e profundidade de contexto (`d=8192,32768`).
2. **`eval-agentic.py` + `run-eval-with-server.sh`:** valida qualquer modelo servido em `/v1/chat/completions` com 5 testes práticos (JSON estrito, debug de código, *Tool Calling* com JSON Schema, síntese estruturada e *Needle-in-a-Haystack*).
