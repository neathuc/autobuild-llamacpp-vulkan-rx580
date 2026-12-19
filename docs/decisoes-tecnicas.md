# Decisões Técnicas e Histórico do Setup

Este documento registra **tudo o que foi feito** para construir o ambiente `llama.cpp` + **Vulkan** otimizado para **AMD RX 580 8 GB (Polaris 10)** + **Ryzen 5 3500X (6C/6T)** + **64 GB DDR4-3200** no **Fedora Workstation (GNOME/Wayland)**, explicando o *porquê* de cada escolha.

---

## 1. Por que compilar do fonte com Vulkan (`ggml-vulkan`)

1. **Limitação do ROCm em Polaris:** a RX 580 (gfx803 / Polaris 10) foi descontinuada nas versões atuais do ROCm. Compilar `llama.cpp` com `-DGGML_VULKAN=ON` utiliza o driver open-source **Mesa RADV** nativo do Fedora, que é estável, mantido ativamente e não exige kernel/driver proprietário.
2. **Suporte às arquiteturas recentes (tag `b13019`):** a versão base validada (`b13019`, commit `7f6ead1`) inclui suporte completo para:
   - **Gated DeltaNet** + **Full Attention / QSA** (arquiteturas híbridas Qwen3.5 e Qwen4)
   - **Engram / PLE** (*Per-Layer Embeddings*) e controle de residência (`--load-mode`, `--lazy-mode`)
   - **MTP** (*Multi-Token Prediction* via `--spec-type draft-mtp`)
   - **Auto-fit de VRAM** (`--fit on`, `--fit-ctx`, `--fit-target`) e **MoE Cache LRU** (`-cmoe`, `--moe-cache-mib`)
   - **Jinja tool calling** e separação limpa de raciocínio (`--reasoning`, `--reasoning-format deepseek`)
3. **Otimizações de compilação para carga híbrida GPU + CPU:**
   - `-DGGML_NATIVE=ON`: ativa instruções AVX2/FMA específicas do Ryzen 5 3500X (Zen 2).
   - `-DGGML_LTO=ON`: otimização em tempo de linkagem para reduzir overhead de chamadas internas.
   - `-DGGML_LLAMAFILE=ON` + `-DGGML_CPU_REPACK=ON`: acelera multiplicações de matriz em CPU quando experts MoE rodam em RAM DDR4.
   - `-DLLAMA_OPENSSL=ON`: habilita download direto via HTTPS do Hugging Face (`-hf`) sem ferramentas externas.
   - `-DGGML_CCACHE=OFF`: evita interferência de cache antigo ao alternar flags de arquitetura/LTO.

---

## 2. Estratégia `.sysroot` Rootless no Fedora

No ambiente original (Fedora 44 Workstation), o sistema tinha `gcc`, `g++`, `ninja-build` e o runtime `vulkan-loader`, mas não tinha os pacotes `-devel` nem `cmake`/`glslc` instalados globalmente.

### O que foi feito
- Criou-se um sysroot local em `.sysroot/` extraindo pacotes RPM oficiais do Fedora com `dnf download --resolve` + `rpm2cpio | cpio -idmu`, sem usar `sudo` e sem poluir o sistema operacional.
- Os pacotes-chave incluídos no `.sysroot` são:
  - **Build:** `cmake`, `rhash`
  - **Vulkan / Shaders:** `vulkan-headers`, `vulkan-loader-devel`, `glslc`, `spirv-headers-devel`, `vulkan-tools`
  - **HTTPS / Hugging Face:** `openssl-devel`, `libcurl-devel` e dependências de linkagem (`libnghttp2-devel`, `libnghttp3`, `ngtcp2-devel`, `libidn2-devel`, `libpsl-devel`, `pcre2-devel`, `krb5-libs`)
- **Portabilidade em runtime:** os binários compilados (`llama-server`, `libggml-vulkan.so`, etc.) fazem link dinâmico contra `/lib64/libvulkan.so.1`, `/lib64/libssl.so.3` e `/lib64/libcrypto.so.3` do próprio sistema. Ou seja, `.sysroot/` é necessário **somente na etapa de compilação**.
- No `autobuild-vulkan.sh`, essa lógica ficou automatizada com 3 modos:
  - `auto` (padrão): usa `/usr` se os headers estiverem instalados no sistema -> senão reutiliza `.sysroot/` se já existir -> senão cria `.sysroot/` automaticamente no Fedora.
  - `--system`: exige dependências globais do sistema.
  - `--sysroot`: força o modo rootless via `.sysroot/`.

---

## 3. Tuning de Estabilidade para AMD RX 580 (Polaris) + GNOME Wayland

A RX 580 tem **8 GB de VRAM**, mas sob **GNOME Wayland** (compositor + navegador + apps), normalmente há cerca de **6,5 a 7,0 GiB livres**. Estourar a VRAM ou saturar o pipeline de compute em prefills de 128k pode causar travamento da interface ou *GPU hang/reset* do `amdgpu`.

### Ajustes aplicados e seus motivos

| Parâmetro | Valor Adotado | Motivo Técnico |
| :--- | :--- | :--- |
| `GGML_VK_VISIBLE_DEVICES=0` + `-dev Vulkan0` | GPU física única | Garante que apenas a RX 580 seja exposta ao `ggml-vulkan`, evitando dispositivos virtuais (`llvmpipe`) |
| `OMP_WAIT_POLICY=PASSIVE` | Passivo | Evita *busy-waiting* de threads OpenMP competindo com o compositor GNOME e com o driver Vulkan |
| `FIT_TARGET_MIB` | `512` (9B) / `1024` (Qwen4) | Reserva folga de VRAM para o desktop Wayland e buffers temporários do driver RADV |
| `BATCH_SIZE` / `UBATCH_SIZE` | `1024` / `256` | Reduz picos de compute, consumo elétrico e tempo por *dispatch* Vulkan em prefills longos (evita TDR/GPU reset em Polaris) |
| `THREADS` / `THREADS_BATCH` | `5` (em CPU 6C/6T) | Mantém 1 núcleo físico do Ryzen 5 3500X livre para manter o sistema responsivo durante inferência pesada |
| `FLASH_ATTN=on` (`-fa on`) | Ligado | Reduz drasticamente o consumo de memória de atenção e melhora escalabilidade até 128k |
| `PARALLEL_SLOTS=1` (`-np 1`) | 1 slot | Concentra 100% do budget de KV cache em uma única sessão de 128k tokens |

---

## 4. Estratégia por Arquitetura de Modelo

### Perfil A: `qwen35-9b` — 100% na RX 580 com 128k nativo
- **Modelo:** `Qwen3.5-9B` em `IQ4_XS` (~5,0 GiB de pesos).
- **Arquitetura híbrida:** 24 camadas Gated DeltaNet + 8 camadas Full Attention -> o KV cache cresce muito menos do que em Transformers puros.
- **KV Cache assimétrico (`K=q8_0`, `V=q4_0`):** preserva precisão nas *Keys* (mais sensíveis para atenção em contexto longo) enquanto economiza VRAM nos *Values*, mantendo os 128k inteiros dentro dos 8 GB da RX 580 com folga.
- **Cache de prompt:** `CACHE_RAM_MIB=8192` + `CACHE_REUSE=256` acelera ciclos agênticos repetitivos (system prompts longos, histórico de ferramentas).
- **Residência:** `LOAD_MODE=auto` + `LAZY_MODE=off`.

### Perfil B: `qwen4-iq4xs` e `qwen4-35b` — Híbrido RX 580 + 64 GB DDR4-3200
- **Modelo:** `Qwen4-35B-A3B` (MoE de 35B totais com ~3B ativos por token + tabela **Engram/PLE** ~11,5 GB + cabeça **MTP**).
- **Offload automático (`OFFLOAD_MODE=fit`):** mantém todas as camadas densas/GDN/QSA e o KV cache (`q8_0/q8_0`) na RX 580, preenchendo a VRAM restante com camadas MoE respeitando `FIT_TARGET_MIB=1024` e deixando os demais experts na DDR4-3200.
- **Alternativa (`OFFLOAD_MODE=moe_cache`):** disponível para experimentos usando `-ngl 99 -cmoe --moe-cache-mib 2048 --fit off` (cache LRU adaptativo de experts quentes na VRAM).
- **Zero *page-faults* em SSD:** `LOAD_MODE=none` + `LAZY_MODE=off` força a carga completa da tabela PLE/Engram e dos experts nos **64 GB de RAM** no boot do servidor, eliminando engasgos de disco durante a geração.
- **Decodificação especulativa MTP:** `ENABLE_MTP=1` (`--spec-type draft-mtp --spec-draft-n-max 1`) aproveita a cabeça MTP nativa do Qwen4 para melhorar tokens/s quando o gargalo é a banda da RAM DDR4.
- **Prompt cache reforçado:** `CACHE_RAM_MIB=16384` (16 GiB) para checkpoints de estado híbrido (Gated DeltaNet + QSA) em loops agênticos longos.

---

## 5. Parâmetros de Sampling & Modo Thinking

O launcher `start-agentic.sh` permite alternar `--think` e `--no-think` ajustando automaticamente os parâmetros recomendados:

| Perfil / Modo | `reasoning` | `temp` | `top_p` | `top_k` | `presence_penalty` |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `qwen35-9b` (padrão / `--think`) | `on` | `0.7` | `0.95` | `20` | `0.0` |
| `qwen4-*` com `--think` | `on` | `1.0` | `0.95` | `20` | `0.0` |
| `qwen4-*` com `--no-think` | `off` | `0.7` | `0.80` | `20` | `1.5` |

- `--jinja` e `--reasoning-format deepseek` ficam sempre ativos para garantir compatibilidade com clientes OpenAI-compatible que leem `reasoning_content` e `tool_calls` separadamente.

---

## 6. Suíte de Benchmark e Validação

Para não depender apenas de achismo ou métricas sintéticas isoladas, o setup inclui duas camadas de validação:

1. **`benchmark-candidates.sh` (Performance & Memória):**
   - Valida antes se o modelo cabe na configuração com `llama-fit-params`.
   - Roda `llama-bench` em prefill curto/longo (`p=512,4096`), geração (`n=128`) e profundidade de contexto (`d=8192,32768`).
   - Lê VRAM diretamente via sysfs (`/sys/class/drm/card*/device/mem_info_vram_used`) e RAM via `/proc/meminfo`.
2. **`run-eval-with-server.sh` + `eval-agentic.py` (Qualidade Funcional Agêntica):**
   - Sobe o servidor de forma isolada na porta `8089`, aguarda `/health`, registra o consumo real de VRAM/RAM em 128k e executa 5 testes práticos contra `/v1/chat/completions` (incluindo *Tool Calling* estruturado e *Needle-in-a-Haystack*).
   - Usa `trap EXIT` para garantir o encerramento limpo do `llama-server` ao final da bateria.
