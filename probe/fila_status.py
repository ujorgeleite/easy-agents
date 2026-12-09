#!/usr/bin/env python3
"""Fila de agentes — fase 0: comando manual.

Junta duas fontes e mostra a fila como o app vai mostrar:
  1. `claude agents --json --all`  -> o que está vivo e o estado das sessões de background
  2. ~/.fila/sessions/*.json       -> o que os hooks registraram (última mensagem, permissão, origem)

Uso:
  python3 probe/fila_status.py              a fila, em grupos
  python3 probe/fila_status.py -v           a fila + os sinais usados para cada decisão
  python3 probe/fila_status.py --json       tudo em JSON (para colar no chat)
  python3 probe/fila_status.py --events 20  os últimos 20 eventos brutos dos hooks
  python3 probe/fila_status.py --all        inclui sessões já fechadas
  python3 probe/fila_status.py --days 7     janela dos dados dos hooks (padrão: 3 dias)
"""
import glob
import json
import os
import re
import subprocess
import sys
import time

FILA_HOME = os.path.expanduser(os.environ.get("FILA_HOME", "~/.fila"))
STALE_WAITING_DAYS = 7
WORKING_SILENCE_MIN = 30

GROUPS = [
    ("esperando", "ESPERANDO VOCÊ"),
    ("pronto", "PRONTO"),
    ("andamento", "EM ANDAMENTO"),
    ("aberto", "EM ABERTO"),
    ("sem_dados", "SEM DADOS DO HOOK (abertas antes da instalação)"),
    ("fechada", "FECHADAS"),
]

QUESTION_HINTS = [
    "quer que eu", "você quer", "voce quer", "prefere", "posso seguir", "posso começar",
    "posso fazer", "devo ", "o que acha", "qual você", "qual voce", "fechamos", "confirma",
    "should i", "want me to", "would you like", "do you want", "shall i", "let me know",
    "which do you", "which one",
]


# ---------- fontes ----------

def load_agents():
    try:
        out = subprocess.run(["claude", "agents", "--json", "--all"],
                             capture_output=True, text=True, timeout=30)
    except FileNotFoundError:
        return [], "comando `claude` não encontrado no PATH"
    except subprocess.TimeoutExpired:
        return [], "`claude agents --json --all` demorou mais de 30 s"
    if out.returncode != 0:
        return [], "`claude agents --json --all` falhou: %s" % out.stderr.strip()[:200]
    try:
        data = json.loads(out.stdout or "[]")
    except ValueError:
        return [], "saída de `claude agents --json --all` não é JSON"
    return data if isinstance(data, list) else [], None


def load_hook_states(days):
    cutoff = time.time() - days * 86400
    states = {}
    for path in glob.glob(os.path.join(FILA_HOME, "sessions", "*.json")):
        try:
            with open(path, encoding="utf-8") as fh:
                st = json.load(fh)
        except (OSError, ValueError):
            continue
        if st.get("last_event_at", 0) >= cutoff and st.get("session_id"):
            states[st["session_id"]] = st
    return states


# ---------- leitura dos sinais ----------

def is_question(message):
    if not message:
        return False, None
    paragraphs = [p.strip() for p in re.split(r"\n\s*\n", message.strip()) if p.strip()]
    last = paragraphs[-1] if paragraphs else message.strip()
    last = last[-400:]
    if "?" in last:
        return True, "termina com pergunta"
    low = last.lower()
    for hint in QUESTION_HINTS:
        if hint in low:
            return True, "pede decisão (\"%s\")" % hint.strip()
    return False, None


def project_label(cwd):
    if not cwd:
        return "?"
    marker = "/.claude/worktrees/"
    if marker in cwd:
        base, rest = cwd.split(marker, 1)
        return "%s · worktree %s" % (os.path.basename(base), rest.split("/")[0])
    path = cwd
    while path and path != "/":
        if os.path.exists(os.path.join(path, ".git")):
            return os.path.basename(path)
        path = os.path.dirname(path)
    return os.path.basename(cwd.rstrip("/")) or cwd


def origin_label(origin, agent):
    """Devolve (rótulo, sinal que decidiu)."""
    origin = origin or {}
    anc = origin.get("ancestry") or []
    if origin.get("CLAUDE_JOB_DIR") or (agent or {}).get("kind") == "background":
        return "Background", "CLAUDE_JOB_DIR" if origin.get("CLAUDE_JOB_DIR") else "kind=background"
    entry = origin.get("CLAUDE_CODE_ENTRYPOINT") or ""
    if "desktop" in entry.lower():
        return "Desktop", "CLAUDE_CODE_ENTRYPOINT=%s" % entry
    bundle = origin.get("__CFBundleIdentifier") or ""
    if "anthropic" in bundle.lower():
        return "Desktop", "__CFBundleIdentifier=%s" % bundle
    for name in anc:
        if name == "Claude" or name.startswith("Claude Helper") or name.startswith("Claude.app"):
            return "Desktop", "processo pai: %s" % name
    term = origin.get("TERM_PROGRAM")
    if term == "vscode":
        return "VS Code", "TERM_PROGRAM=vscode"
    if term:
        return "CLI", "TERM_PROGRAM=%s" % term
    if entry:
        return "CLI", "CLAUDE_CODE_ENTRYPOINT=%s" % entry
    if origin:
        return "?", "sem sinal claro"
    return "?", "sem dados do hook"


def age(seconds):
    if seconds is None:
        return "?"
    seconds = max(0, seconds)
    if seconds < 60:
        return "agora"
    if seconds < 3600:
        return "há %d min" % (seconds // 60)
    if seconds < 86400:
        return "há %d h" % (seconds // 3600)
    return "há %d d" % (seconds // 86400)


# ---------- classificação ----------

def classify(agent, hook, now):
    """Devolve (grupo, motivo, desde_quando_em_segundos_epoch)."""
    agent = agent or {}
    alive = bool(agent.get("pid")) or agent.get("kind") == "background"
    status = agent.get("status")
    bstate = agent.get("state")
    started = agent.get("startedAt", 0) / 1000.0 if agent.get("startedAt") else None

    # 1. O estado ao vivo do `claude agents` vence quando é explícito.
    if status == "waiting":
        return "esperando", "pedido aberto na tela: %s" % agent.get("waitingFor", "?"), now
    if status == "busy" or bstate == "working":
        return "andamento", "trabalhando agora (claude agents)", now

    # 2. Dados do hook.
    if hook:
        st = hook.get("state")
        since = hook.get("state_since") or hook.get("last_event_at") or now
        if st == "waiting":
            detail = hook.get("waiting_detail") or hook.get("waiting_for")
            group = "esperando"
            if now - since > STALE_WAITING_DAYS * 86400:
                return "aberto", "esperando há mais de %d dias: %s" % (STALE_WAITING_DAYS, detail), since
            return group, "%s: %s" % (hook.get("waiting_for"), detail), since
        if st == "working":
            if now - since < WORKING_SILENCE_MIN * 60 or status == "busy":
                return "andamento", "turno em curso", since
            return "aberto", "parou no meio (sem resposta há %s)" % age(now - since).replace("há ", ""), since
        if st == "stopped":
            asked, why = is_question(hook.get("last_message"))
            if asked:
                if now - since > STALE_WAITING_DAYS * 86400:
                    return "aberto", "pergunta sem resposta há mais de %d dias" % STALE_WAITING_DAYS, since
                return "esperando", "pergunta no texto (%s)" % why, since
            return "pronto", "terminou o turno", since
        if st == "failed":
            return "aberto", "erro: %s" % hook.get("error"), since
        if st == "ended":
            before = hook.get("state_before_end")
            if before in ("working", "waiting"):
                return "aberto", "fechada no meio (%s)" % before, since
            return "fechada", "fechada (%s)" % hook.get("end_reason"), since
        if st == "started":
            return "fechada" if not alive else "sem_dados", "aberta, ainda sem prompt", since

    # 3. Só o `claude agents`.
    if bstate == "blocked":
        if started and now - started > STALE_WAITING_DAYS * 86400:
            return "aberto", "background bloqueada, aberta %s" % age(now - started), started
        return "esperando", "background bloqueada", started or now
    if bstate == "done":
        return "pronto", "background concluída", started or now
    if bstate in ("failed", "stopped"):
        return "aberto", "background %s" % bstate, started or now
    if status == "idle":
        return "sem_dados", "idle: não dá para saber se terminou ou se perguntou algo", started or now
    return "sem_dados", "sem sinal", started or now


def build(days):
    now = time.time()
    agents, warn = load_agents()
    hooks = load_hook_states(days)
    by_sid = {}
    for a in agents:
        sid = a.get("sessionId") or a.get("id")
        by_sid[sid] = {"agent": a, "hook": hooks.get(sid)}
    for sid, h in hooks.items():
        by_sid.setdefault(sid, {"agent": None, "hook": h})

    rows = []
    for sid, pair in by_sid.items():
        a, h = pair["agent"] or {}, pair["hook"] or {}
        group, reason, since = classify(pair["agent"], pair["hook"], now)
        cwd = a.get("cwd") or h.get("cwd")
        origin, signal = origin_label(h.get("origin"), a)
        name = a.get("name") or h.get("title") or (h.get("first_prompt") or "")[:70] or "(sem nome)"
        if a.get("kind") == "background" and a.get("id"):
            open_cmd = "claude attach %s" % a.get("id")
        elif a.get("pid"):
            open_cmd = "(aberta agora no %s)" % origin
        else:
            open_cmd = "cd '%s' && claude --resume %s" % (cwd, sid)
        rows.append({
            "group": group, "reason": reason, "name": name, "project": project_label(cwd),
            "origin": origin, "origin_signal": signal, "age": age(now - since) if since else "?",
            "since": since, "session_id": sid, "cwd": cwd, "open": open_cmd,
            "in_claude_agents": bool(pair["agent"]), "has_hook_data": bool(pair["hook"]),
            "agent": pair["agent"],
            "hook_state": {k: h.get(k) for k in ("state", "last_event", "waiting_for", "waiting_detail",
                                                    "error", "end_reason", "start_source")} if h else None,
            "last_message": (h.get("last_message") or "")[-300:] or None,
            "origin_raw": h.get("origin"),
        })
    order = {g: i for i, (g, _) in enumerate(GROUPS)}
    rows.sort(key=lambda r: (order[r["group"]], -(r["since"] or 0)))
    return rows, warn, len(agents), len(hooks)


# ---------- saída ----------

def print_events(n):
    path = os.path.join(FILA_HOME, "events.jsonl")
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.readlines()[-n:]
    except FileNotFoundError:
        print("Nenhum evento ainda em %s. Os hooks já rodaram?" % path)
        return
    for line in lines:
        try:
            ev = json.loads(line)
        except ValueError:
            continue
        when = time.strftime("%H:%M:%S", time.localtime(ev.get("ts", 0)))
        print("%s  %-17s %s  %s" % (when, ev.get("event"), ev.get("session_id", "")[:8], ev.get("cwd", "")))
        for key in ("permission_mode", "notification_type", "message", "source", "reason", "error", "tool", "prompt",
                    "last_assistant_message", "origin", "fields"):
            if key in ev:
                print("    %-22s %s" % (key, json.dumps(ev[key], ensure_ascii=False)))


def main():
    args = sys.argv[1:]
    if "--events" in args:
        i = args.index("--events")
        n = int(args[i + 1]) if i + 1 < len(args) else 20
        print_events(n)
        return
    days = 3.0
    if "--days" in args:
        i = args.index("--days")
        days = float(args[i + 1])
    verbose = "-v" in args
    show_all = "--all" in args

    rows, warn, n_agents, n_hooks = build(days)

    if "--json" in args:
        print(json.dumps({"warning": warn, "rows": rows}, indent=2, ensure_ascii=False))
        return

    print("FILA · %s · %d sessões no `claude agents`, %d com dados do hook" %
          (time.strftime("%H:%M"), n_agents, n_hooks))
    if warn:
        print("aviso: %s" % warn)
    errors = os.path.join(FILA_HOME, "errors.log")
    if os.path.exists(errors) and os.path.getsize(errors) > 0:
        print("aviso: o hook registrou erros em %s" % errors)
    for key, title in GROUPS:
        items = [r for r in rows if r["group"] == key]
        if not items or (key == "fechada" and not show_all):
            continue
        print("\n%s (%d)" % (title, len(items)))
        for r in items:
            print("  • %s" % r["name"])
            print("    %s · %s · %s" % (r["project"], r["origin"], r["age"]))
            print("    motivo: %s" % r["reason"])
            if verbose:
                print("    origem decidida por: %s" % r["origin_signal"])
                print("    no claude agents: %s · dados do hook: %s" %
                      ("sim" if r["in_claude_agents"] else "não", "sim" if r["has_hook_data"] else "não"))
                if r["last_message"]:
                    tail = r["last_message"].replace("\n", " ")[-160:]
                    print("    fim da última resposta: …%s" % tail)
            print("    abrir: %s" % r["open"])
    hidden = len([r for r in rows if r["group"] == "fechada"])
    if hidden and not show_all:
        print("\n(%d sessões fechadas escondidas; use --all para ver)" % hidden)


if __name__ == "__main__":
    main()
