#!/usr/bin/env python3
"""Bateria funcional agêntica contra um llama-server local (/v1/chat/completions).

Testa:
1. Thinking OFF (automação rápida em PT-BR)
2. Thinking ON (debug e correção de código Python)
3. Tool Calling estruturado (JSON schema + múltiplos argumentos)
4. Assistente de estudos em PT-BR
5. Needle-in-a-Haystack em contexto longo (configurável via --haystack-chars)
"""

import argparse
import json
import sys
import time
import urllib.error
import urllib.request


def post_chat(base_url: str, payload: dict, timeout: int = 300) -> dict:
    req = urllib.request.Request(
        f"{base_url.rstrip('/')}/v1/chat/completions",
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    elapsed = time.perf_counter() - t0
    data["_wall_s"] = elapsed
    return data


def fmt_timings(data: dict) -> str:
    t = data.get("timings", {})
    pp = t.get("prompt_per_second")
    tg = t.get("predicted_per_second")
    pn = t.get("prompt_n")
    gn = t.get("predicted_n")
    parts = [f"wall={data['_wall_s']:.2f}s"]
    if pp is not None:
        parts.append(f"pp={pp:.1f} t/s ({pn} tok)")
    if tg is not None:
        parts.append(f"tg={tg:.1f} t/s ({gn} tok)")
    return " | ".join(parts)


def run_short_tests(base_url: str) -> None:
    # 1. Thinking OFF (automação rápida)
    print("[1/5] Thinking OFF (automação rápida em PT-BR)")
    r1 = post_chat(
        base_url,
        {
            "messages": [
                {"role": "system", "content": "Responda em PT-BR de forma curta e objetiva."},
                {
                    "role": "user",
                    "content": "Classifique esta nota em exatamente 1 categoria entre [estudos, sistema, projeto, inbox] e retorne apenas JSON {\"categoria\": \"...\", \"resumo\": \"...\"}: 'Preciso revisar normalização 3FN de banco de dados para a prova da UFRRJ na sexta.'",
                },
            ],
            "temperature": 0.2,
            "max_tokens": 128,
            "chat_template_kwargs": {"enable_thinking": False},
        },
    )
    msg1 = r1["choices"][0]["message"]
    print("  Métricas :", fmt_timings(r1))
    print("  Reasoning:", repr((msg1.get("reasoning_content") or "")[:80]))
    print("  Content  :", (msg1.get("content") or "").strip().replace("\n", " ")[:220])
    print()

    # 2. Thinking ON (código + debug)
    print("[2/5] Thinking ON (debug e correção de código Python)")
    r2 = post_chat(
        base_url,
        {
            "messages": [
                {"role": "system", "content": "Você é um assistente de programação em PT-BR. Seja direto."},
                {
                    "role": "user",
                    "content": "Encontre o bug sutil nesta função Python e escreva a versão corrigida:\n```python\ndef add_tag(tag, tags=[]):\n    if tag not in tags:\n        tags.append(tag)\n    return tags\n```",
                },
            ],
            "temperature": 0.6,
            "max_tokens": 1536,
            "chat_template_kwargs": {"enable_thinking": True},
        },
    )
    msg2 = r2["choices"][0]["message"]
    print("  Métricas :", fmt_timings(r2))
    print("  Reasoning len:", len(msg2.get("reasoning_content") or ""))
    print("  Content  :", (msg2.get("content") or "").strip().replace("\n", " ")[:260])
    print()

    # 3. Tool Calling estruturado
    print("[3/5] Tool Calling estruturado (JSON schema)")
    tools = [
        {
            "type": "function",
            "function": {
                "name": "criar_nota_vault",
                "description": "Cria uma nota Markdown na vault do usuário.",
                "parameters": {
                    "type": "object",
                    "properties": {
                        "pasta": {"type": "string", "enum": ["00-inbox", "20-sistema", "30-estudos", "40-projetos"]},
                        "arquivo": {"type": "string", "description": "Nome em kebab-case terminando em .md"},
                        "tags": {"type": "array", "items": {"type": "string"}},
                        "resumo": {"type": "string"},
                    },
                    "required": ["pasta", "arquivo", "tags", "resumo"],
                },
            },
        }
    ]
    r3 = post_chat(
        base_url,
        {
            "messages": [
                {"role": "system", "content": "Use as ferramentas disponíveis quando apropriado."},
                {
                    "role": "user",
                    "content": "Salve uma nota de estudos sobre Álgebra Relacional em 30-estudos com tags banco-de-dados e ufrrj.",
                },
            ],
            "tools": tools,
            "tool_choice": "auto",
            "temperature": 0.3,
            "max_tokens": 256,
            "chat_template_kwargs": {"enable_thinking": False},
        },
    )
    msg3 = r3["choices"][0]["message"]
    print("  Métricas  :", fmt_timings(r3))
    print("  ToolCalls :", json.dumps(msg3.get("tool_calls"), ensure_ascii=False))
    print()

    # 4. Assistente de estudos em PT-BR (clareza didática)
    print("[4/5] Assistente de estudos em PT-BR")
    r4 = post_chat(
        base_url,
        {
            "messages": [
                {
                    "role": "system",
                    "content": "Explique em PT-BR com blocos curtos, listas e negrito nos pontos-chave.",
                },
                {
                    "role": "user",
                    "content": "Explique a diferença entre processo e thread em Sistemas Operacionais em no máximo 5 tópicos curtos.",
                },
            ],
            "temperature": 0.5,
            "max_tokens": 300,
            "chat_template_kwargs": {"enable_thinking": False},
        },
    )
    msg4 = r4["choices"][0]["message"]
    print("  Métricas :", fmt_timings(r4))
    print("  Content  :", (msg4.get("content") or "").strip().replace("\n", " | ")[:300])
    print()


def run_needle_test(base_url: str, haystack_chars: int) -> None:
    print(f"[5/5] Needle-in-a-Haystack (~{haystack_chars // 4} tokens estimados)")
    filler = (
        "Registro operacional de estudos em Sistemas de Informação na UFRRJ: revisão de algoritmos de ordenação, "
        "estruturas em árvore B+, redes TCP/IP, gerenciamento de memória virtual e containers Podman no Fedora Linux. "
    )
    half_reps = max(1, (haystack_chars // 2) // len(filler))
    needle = "\n[EVENTO_SECRETO_42]: A senha do laboratório de redes da sala B-204 é 'POLARIS-580-VULKAN' e a entrega do trabalho é dia 19/12.\n"
    doc = (filler * half_reps) + needle + (filler * half_reps)
    r5 = post_chat(
        base_url,
        {
            "messages": [
                {"role": "system", "content": "Leia o documento e responda com precisão em PT-BR."},
                {
                    "role": "user",
                    "content": f"{doc}\n\nPergunta: Qual é a senha do laboratório da sala B-204 e qual a data de entrega do trabalho?",
                },
            ],
            "temperature": 0.0,
            "max_tokens": 128,
            "chat_template_kwargs": {"enable_thinking": False},
        },
        timeout=600,
    )
    msg5 = r5["choices"][0]["message"]
    content5 = (msg5.get("content") or "").strip()
    ok = ("POLARIS-580-VULKAN" in content5) and ("19/12" in content5)
    print("  Métricas :", fmt_timings(r5))
    print("  Passou?  :", "SIM" if ok else "NAO")
    print("  Content  :", content5.replace("\n", " ")[:220])
    print()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", default="http://127.0.0.1:8080")
    parser.add_argument("--haystack-chars", type=int, default=120000, help="~30k tokens por padrão")
    parser.add_argument("--only-needle", action="store_true", help="Roda apenas o teste 5 (Needle-in-a-Haystack)")
    args = parser.parse_args()
    print(f"=== Bateria Funcional Agêntica ({args.url}) ===\n")
    try:
        if not args.only_needle:
            run_short_tests(args.url)
        run_needle_test(args.url, args.haystack_chars)
    except urllib.error.URLError as e:
        print(f"Erro ao conectar em {args.url}: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
