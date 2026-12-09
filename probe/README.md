# Fase 0 — teste de dados

> Notas da validação inicial (pt-BR). Para instalar e usar o EasyAgents, veja o [README principal](../README.md): `make install`.

Antes de escrever o app, esta fase confirma que temos as informações que a fila precisa:

1. As sessões da aba **Code do Claude Desktop** disparam os hooks.
2. Dá para saber de onde cada sessão veio (Desktop, terminal, background).
3. Dá para separar **Pronto** de **Esperando você**, inclusive quando o Claude termina a resposta com uma pergunta escrita.

## Como funciona

- `fila_hook.py` roda em segundo plano (hooks `async`) em 8 eventos do Claude Code e grava em `~/.fila/`:
  - `events.jsonl`: um evento por linha, para conferir os campos que chegam
  - `sessions/<id>.json`: o estado mais recente de cada sessão
- `fila_status.py` junta isso com `claude agents --json --all` e mostra a fila em grupos.
- Nada sai do seu Mac. O hook guarda trechos do seu prompt (até 300 caracteres) e da última resposta (até 1200), só em `~/.fila/`.

## Passo a passo

```bash
cd ~/sources/easy-agents

# 1. ver o que vai entrar no ~/.claude/settings.json, sem gravar
python3 probe/install.py --dry-run

# 2. instalar (faz backup do settings.json antes)
python3 probe/install.py
```

**3. Teste no Claude Desktop (aba Code)**, numa sessão nova, em qualquer pasta:

| Prompt | Pare e rode o status | Esperado |
|---|---|---|
| `Liste os arquivos desta pasta e termine me perguntando qual eu quero que você leia.` | quando ele responder | ESPERANDO VOCÊ · pergunta no texto |
| `Rode o comando date no terminal.` | com o pedido de permissão aberto, sem aprovar | ESPERANDO VOCÊ · permissão |
| (aprove e deixe terminar) | quando ele terminar | PRONTO |

**4.** Repita o primeiro prompt numa sessão nova no **terminal** (`claude`).

**5.** Rode e cole o resultado no chat:

```bash
python3 probe/fila_status.py -v
python3 probe/fila_status.py --events 30
```

A linha `origem decidida por:` mostra qual sinal identificou o Desktop. Se aparecer `?`, o `--events` mostra os campos brutos para a gente achar outro sinal.

## Desfazer

```bash
python3 probe/install.py --uninstall   # remove só os hooks da fila
rm -rf ~/.fila                         # apaga os dados coletados
```

Se mudar a pasta do repositório de lugar, rode o `install.py` de novo: o caminho do hook é absoluto.
