#!/usr/bin/env python3
"""Fila de agentes — fase 0: hook coletor.

Roda em cada evento do Claude Code (configurado por install.py) e grava:
  ~/.fila/events.jsonl            um evento por linha (para conferir os campos)
  ~/.fila/sessions/<id>.json      o estado mais recente de cada sessão

Nunca bloqueia nem falha a sessão: qualquer erro vai para ~/.fila/errors.log
e o script sai com código 0. Não envia nada para a rede.
"""
import json
import os
import subprocess
import sys
import time
import traceback

try:
    import fcntl
except ImportError:  # pragma: no cover
    fcntl = None

FILA_HOME = os.path.expanduser(os.environ.get("FILA_HOME", "~/.fila"))
SESSIONS = os.path.join(FILA_HOME, "sessions")
EVENTS = os.path.join(FILA_HOME, "events.jsonl")
ERRORS = os.path.join(FILA_HOME, "errors.log")

# Só estas variáveis de ambiente são lidas: nunca tokens nem chaves.
ENV_KEYS = (
    "CLAUDE_CODE_ENTRYPOINT",
    "CLAUDE_CODE_REMOTE",
    "CLAUDE_JOB_DIR",
    "CLAUDE_CODE_BRIDGE_SESSION_ID",
    "CLAUDE_PROJECT_DIR",
    "__CFBundleIdentifier",
    "TERM_PROGRAM",
    "TMUX",
)

WAITING_NOTIFICATIONS = ("permission_prompt", "elicitation_dialog", "agent_needs_input")


def cut(text, n):
    if text is None:
        return None
    text = str(text)
    return text if len(text) <= n else text[: n - 1] + "…"


def ancestry(max_levels=8):
    """Nomes dos processos acima do hook: diz se veio do Terminal, iTerm, Claude Desktop…"""
    chain = []
    pid = os.getppid()
    for _ in range(max_levels):
        if pid <= 1:
            break
        try:
            out = subprocess.run(
                ["ps", "-o", "ppid=,comm=", "-p", str(pid)],
                capture_output=True, text=True, timeout=1,
            ).stdout.strip()
        except Exception:
            break
        if not out:
            break
        parts = out.split(None, 1)
        if len(parts) < 2:
            break
        ppid, comm = parts
        chain.append(os.path.basename(comm.strip()))
        try:
            pid = int(ppid)
        except ValueError:
            break
    return chain


def origin_info():
    info = {k: os.environ.get(k) for k in ENV_KEYS if os.environ.get(k)}
    if "TMUX" in info:
        info["TMUX"] = "yes"
    info["ancestry"] = ancestry()
    return info


def write_atomic(path, data):
    tmp = path + ".tmp%d" % os.getpid()
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=1)
    os.replace(tmp, path)


def tool_summary(tool_name, tool_input):
    if not isinstance(tool_input, dict):
        return cut(tool_name, 80)
    for key in ("command", "file_path", "url", "pattern", "description"):
        if tool_input.get(key):
            return cut("%s: %s" % (tool_name, tool_input[key]), 160)
    return cut(tool_name, 80)


def apply(state, ev, data, ts):
    """Atualiza o estado da sessão. Devolve True se algo mudou."""
    name = ev
    changed = False

    def set_state(value, **extra):
        state["state"] = value
        state["state_since"] = ts
        state.update(extra)

    # Eventos async podem chegar fora de ordem: um evento mais antigo que o
    # estado atual não muda o estado (só fica registrado no events.jsonl).
    older = ts < state.get("state_since", 0)

    if name == "SessionStart":
        state.setdefault("first_seen", ts)
        state["start_source"] = data.get("source")
        if data.get("session_title"):
            state["title"] = data.get("session_title")
        if data.get("model"):
            state["model"] = data.get("model")
        if not older and state.get("state") in (None, "ended"):
            set_state("started")
        changed = True
    elif name == "UserPromptSubmit":
        prompt = cut(data.get("prompt"), 300)
        state.setdefault("first_prompt", prompt)
        state["last_prompt"] = prompt
        if not older:
            set_state("working", waiting_for=None, waiting_detail=None)
        changed = True
    elif name == "PostToolUse":
        if not older and state.get("state") != "working":
            set_state("working", waiting_for=None, waiting_detail=None)
            changed = True
    elif name == "PermissionRequest":
        if not older:
            set_state("waiting", waiting_for="permission",
                      waiting_detail=tool_summary(data.get("tool_name"), data.get("tool_input")))
        changed = True
    elif name == "Notification":
        ntype = data.get("notification_type")
        state["last_notification"] = {
            "type": ntype, "message": cut(data.get("message"), 200),
            "title": cut(data.get("title"), 120), "at": ts,
        }
        if ntype in WAITING_NOTIFICATIONS and not older:
            set_state("waiting", waiting_for=ntype, waiting_detail=cut(data.get("message"), 200))
        changed = True
    elif name == "Stop":
        if not older:
            set_state("stopped", last_message=cut(data.get("last_assistant_message"), 1200),
                      waiting_for=None, waiting_detail=None)
            bg = data.get("background_tasks") or []
            state["background_running"] = len([t for t in bg if t.get("status") == "running"])
        changed = True
    elif name == "StopFailure":
        if not older:
            set_state("failed", error=data.get("error"),
                      error_details=cut(data.get("error_details"), 200))
        changed = True
    elif name == "SessionEnd":
        state["end_reason"] = data.get("reason")
        state["state_before_end"] = state.get("state")
        if not older:
            set_state("ended")
        changed = True
    return changed


def main():
    ts = time.time()
    raw = sys.stdin.read()
    data = json.loads(raw) if raw.strip() else {}
    ev = data.get("hook_event_name") or "unknown"
    sid = data.get("session_id")
    if not sid:
        return

    os.makedirs(SESSIONS, exist_ok=True)
    path = os.path.join(SESSIONS, "%s.json" % sid)
    lock_path = path + ".lock"

    lock = open(lock_path, "w")
    try:
        if fcntl:
            fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            with open(path, encoding="utf-8") as fh:
                state = json.load(fh)
        except (OSError, ValueError):
            state = {"session_id": sid}

        is_new = "origin" not in state
        if is_new:
            state["origin"] = origin_info()
        state["cwd"] = data.get("cwd") or state.get("cwd")
        state["transcript_path"] = data.get("transcript_path") or state.get("transcript_path")
        state.setdefault("first_seen", ts)

        changed = apply(state, ev, data, ts) or is_new
        if changed:
            state["last_event"] = ev
            state["last_event_at"] = ts
            write_atomic(path, state)
    finally:
        lock.close()

    # PostToolUse dispara em toda chamada de ferramenta: só entra no log
    # quando muda o estado, para o arquivo não crescer à toa.
    if ev == "PostToolUse" and not changed:
        return
    record = {
        "ts": round(ts, 3), "event": ev, "session_id": sid, "cwd": data.get("cwd"),
        "notification_type": data.get("notification_type"), "message": cut(data.get("message"), 200),
        "source": data.get("source"), "reason": data.get("reason"), "error": data.get("error"),
        "permission_mode": data.get("permission_mode"),
        "tool": tool_summary(data.get("tool_name"), data.get("tool_input")) if data.get("tool_name") else None,
        "prompt": cut(data.get("prompt"), 200),
        "last_assistant_message": cut(data.get("last_assistant_message"), 400),
        "fields": sorted(data.keys()),
    }
    if is_new:
        record["origin"] = state.get("origin")
    record = {k: v for k, v in record.items() if v is not None}
    with open(EVENTS, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(record, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        try:
            os.makedirs(FILA_HOME, exist_ok=True)
            with open(ERRORS, "a", encoding="utf-8") as fh:
                fh.write(time.strftime("%Y-%m-%d %H:%M:%S ") + traceback.format_exc() + "\n")
        except Exception:
            pass
    sys.exit(0)
