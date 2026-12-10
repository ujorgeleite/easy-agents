#!/usr/bin/env python3
"""Prints the EasyAgents queue in the terminal, the way the app sees it.

Merges `claude agents --json --all` with what the hook and the status line recorded in
~/.easy-agents/, and shows the reason for each decision.

  python3 scripts/status.py              the queue, by group
  python3 scripts/status.py -v           plus the signals behind each decision
  python3 scripts/status.py --json       everything as JSON
  python3 scripts/status.py --events 30  the last 30 raw hook events
  python3 scripts/status.py --all        include closed sessions
  python3 scripts/status.py --days 7     how far back to read hook data (default 3)
"""
import glob
import json
import os
import re
import subprocess
import sys
import time

HOME = os.path.expanduser(os.environ.get("EASY_AGENTS_HOME", "~/.easy-agents"))
STALE_WAITING_DAYS = 7
WORKING_SILENCE_MIN = 30

GROUPS = [
    ("waiting", "WAITING ON YOU"),
    ("ready", "READY"),
    ("working", "WORKING"),
    ("open", "OPEN"),
    ("no_data", "NO HOOK DATA (opened before the hooks were installed)"),
    ("closed", "CLOSED"),
]

QUESTION_HINTS = [
    "quer que eu", "você quer", "voce quer", "prefere", "posso seguir", "posso começar",
    "posso fazer", "devo ", "o que acha", "qual você", "qual voce", "fechamos", "confirma",
    "should i", "want me to", "would you like", "do you want", "shall i", "let me know",
    "which do you", "which one",
]


def read_json(path, default=None):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return default


def load_agents():
    try:
        out = subprocess.run(["claude", "agents", "--json", "--all"], capture_output=True, text=True, timeout=30)
    except FileNotFoundError:
        return [], "`claude` is not on the PATH"
    except subprocess.TimeoutExpired:
        return [], "`claude agents --json --all` took more than 30 s"
    if out.returncode != 0:
        return [], "`claude agents --json --all` failed: %s" % out.stderr.strip()[:200]
    try:
        data = json.loads(out.stdout or "[]")
    except ValueError:
        return [], "`claude agents --json --all` did not print JSON"
    return (data if isinstance(data, list) else []), None


def load_hook_states(days):
    cutoff = time.time() - days * 86400
    states = {}
    for path in glob.glob(os.path.join(HOME, "sessions", "*.json")):
        state = read_json(path)
        if state and state.get("last_event_at", 0) >= cutoff and state.get("session_id"):
            states[state["session_id"]] = state
    return states


def is_question(message):
    if not message:
        return False
    paragraphs = [p.strip() for p in re.split(r"\n\s*\n", message.strip()) if p.strip()]
    last = (paragraphs[-1] if paragraphs else message.strip())[-400:]
    return "?" in last or any(hint in last.lower() for hint in QUESTION_HINTS)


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
    origin = origin or {}
    if origin.get("CLAUDE_JOB_DIR") or (agent or {}).get("kind") == "background":
        return "Background"
    entry = (origin.get("CLAUDE_CODE_ENTRYPOINT") or "").lower()
    if "desktop" in entry or "anthropic" in (origin.get("__CFBundleIdentifier") or "").lower():
        return "Desktop"
    if any(n == "Claude" or n.startswith("Claude Helper") for n in origin.get("ancestry") or []):
        return "Desktop"
    if origin.get("TERM_PROGRAM") == "vscode":
        return "VS Code"
    if origin.get("TERM_PROGRAM") or entry == "cli":
        return "CLI"
    return "?"


def age(seconds):
    seconds = max(0, seconds or 0)
    if seconds < 60:
        return "now"
    if seconds < 3600:
        return "%d min ago" % (seconds // 60)
    if seconds < 86400:
        return "%d h ago" % (seconds // 3600)
    return "%d d ago" % (seconds // 86400)


def classify(agent, hook, now):
    agent = agent or {}
    alive = bool(agent.get("pid")) or agent.get("kind") == "background"
    status, bstate = agent.get("status"), agent.get("state")
    started = agent.get("startedAt", 0) / 1000.0 if agent.get("startedAt") else None
    stale = STALE_WAITING_DAYS * 86400

    if status == "waiting":
        return "waiting", "open prompt: %s" % agent.get("waitingFor", "?")
    if status == "busy" or bstate == "working":
        return "working", "working now (claude agents)"
    if hook:
        st = hook.get("state")
        since = hook.get("state_since") or hook.get("last_event_at") or now
        if st == "waiting":
            detail = hook.get("waiting_detail") or hook.get("waiting_for")
            if now - since > stale:
                return "open", "waiting for more than %d days: %s" % (STALE_WAITING_DAYS, detail)
            return "waiting", "%s: %s" % (hook.get("waiting_for"), detail)
        if st == "working":
            if now - since < WORKING_SILENCE_MIN * 60:
                return "working", "turn in progress"
            return "open", "stopped mid-turn"
        if st == "stopped":
            if is_question(hook.get("last_message")):
                if now - since > stale:
                    return "open", "question unanswered for more than %d days" % STALE_WAITING_DAYS
                return "waiting", "asks a question"
            return "ready", "turn finished"
        if st == "failed":
            return "open", "error: %s" % hook.get("error")
        if st == "ended":
            if hook.get("state_before_end") in ("working", "waiting"):
                return "open", "closed mid-turn"
            return "closed", "closed (%s)" % hook.get("end_reason")
        if st == "started":
            return ("no_data" if alive else "closed"), "opened, no prompt yet"
    if bstate == "blocked":
        if started and now - started > stale:
            return "open", "background blocked, started %s" % age(now - started)
        return "waiting", "background blocked"
    if bstate == "done":
        return "ready", "background done"
    if bstate in ("failed", "stopped"):
        return "open", "background %s" % bstate
    if status == "idle":
        return "no_data", "idle: cannot tell whether it finished or asked something"
    return "no_data", "no signal"


def activity_line(hook, now):
    activity = (hook or {}).get("activity")
    if not activity:
        return None
    text = "%s %s" % (activity.get("tool"), activity.get("detail") or "")
    when = activity.get("started_at") if activity.get("running") else activity.get("ended_at")
    return "%s (%s, %s)" % (text.strip(), "running" if activity.get("running") else "done", age(now - (when or now)))


def task_line(hook):
    tasks = (hook or {}).get("tasks") or []
    if not tasks:
        return None
    done = len([t for t in tasks if t.get("status") == "completed"])
    current = next((t for t in tasks if t.get("status") == "in_progress"), None)
    text = "%d of %d tasks" % (done, len(tasks))
    if current:
        text += " · %s" % (current.get("active_form") or current.get("subject"))
    return text


def build(days):
    now = time.time()
    agents, warning = load_agents()
    hooks = load_hook_states(days)
    pairs = {}
    for agent in agents:
        sid = agent.get("sessionId") or agent.get("id")
        pairs[sid] = (agent, hooks.get(sid))
    for sid, hook in hooks.items():
        pairs.setdefault(sid, (None, hook))
    rows = []
    for sid, (agent, hook) in pairs.items():
        a, h = agent or {}, hook or {}
        group, reason = classify(agent, hook, now)
        since = h.get("state_since") or h.get("last_event_at") or (a.get("startedAt", 0) / 1000.0) or now
        cwd = a.get("cwd") or h.get("cwd")
        rows.append({
            "group": group, "reason": reason, "session_id": sid, "cwd": cwd,
            "name": a.get("name") or h.get("title") or (h.get("first_prompt") or "")[:70] or "(unnamed)",
            "project": project_label(cwd), "origin": origin_label(h.get("origin"), a),
            "age": age(now - since), "since": since,
            "activity": activity_line(hook, now), "tasks": task_line(hook),
            "turn": h.get("turn"), "has_socket": bool(h.get("socket")),
            "status_line": read_json(os.path.join(HOME, "status", "%s.json" % sid)),
            "in_claude_agents": agent is not None, "has_hook_data": hook is not None,
            "last_message": (h.get("last_message") or "")[-300:] or None,
        })
    order = {g: i for i, (g, _) in enumerate(GROUPS)}
    rows.sort(key=lambda r: (order[r["group"]], -(r["since"] or 0)))
    return rows, warning, len(agents), len(hooks)


def print_usage():
    usage = read_json(os.path.join(HOME, "usage.json"))
    if not usage:
        print("Usage: no data yet (the status line writes it after a reply in a terminal session)")
        return
    parts = []
    for key, label in (("five_hour", "5h"), ("seven_day", "7d")):
        w = usage.get(key)
        if w:
            reset = time.strftime("%a %H:%M", time.localtime(w["resets_at"])) if w.get("resets_at") else "?"
            parts.append("%s %d%% (resets %s)" % (label, round(w["used_percentage"]), reset))
    print("Usage: %s · updated %s" % (" · ".join(parts), age(time.time() - usage.get("updated_at", 0))))


def print_events(n):
    path = os.path.join(HOME, "events.jsonl")
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.readlines()[-n:]
    except FileNotFoundError:
        print("No events yet in %s. Are the hooks installed (make hooks)?" % path)
        return
    for line in lines:
        try:
            ev = json.loads(line)
        except ValueError:
            continue
        when = time.strftime("%H:%M:%S", time.localtime(ev.get("ts", 0)))
        print("%s  %-17s %s  %s" % (when, ev.get("event"), ev.get("session_id", "")[:8], ev.get("cwd", "")))
        for key in ("state", "permission_mode", "notification_type", "message", "source", "reason", "error",
                    "tool", "detail", "task", "prompt", "last_assistant_message", "origin", "has_socket", "fields"):
            if key in ev:
                print("    %-22s %s" % (key, json.dumps(ev[key], ensure_ascii=False)))


def main():
    args = sys.argv[1:]
    if "--events" in args:
        i = args.index("--events")
        print_events(int(args[i + 1]) if i + 1 < len(args) else 20)
        return
    days = float(args[args.index("--days") + 1]) if "--days" in args else 3.0
    rows, warning, n_agents, n_hooks = build(days)
    if "--json" in args:
        print(json.dumps({"warning": warning, "rows": rows}, indent=2, ensure_ascii=False))
        return
    verbose, show_all = "-v" in args, "--all" in args
    print("EASYAGENTS · %s · %d sessions in `claude agents`, %d with hook data" %
          (time.strftime("%H:%M"), n_agents, n_hooks))
    print_usage()
    if warning:
        print("warning: %s" % warning)
    errors = os.path.join(HOME, "errors.log")
    if os.path.exists(errors) and os.path.getsize(errors) > 0:
        print("warning: the hook logged errors in %s" % errors)
    for key, title in GROUPS:
        items = [r for r in rows if r["group"] == key]
        if not items or (key == "closed" and not show_all):
            continue
        print("\n%s (%d)" % (title, len(items)))
        for r in items:
            print("  • %s" % r["name"])
            print("    %s · %s · %s" % (r["project"], r["origin"], r["age"]))
            print("    reason: %s" % r["reason"])
            if r["activity"]:
                print("    now:    %s" % r["activity"])
            if r["tasks"]:
                print("    tasks:  %s" % r["tasks"])
            if verbose:
                sl = r["status_line"] or {}
                if sl:
                    print("    context: %s%% · model %s" % (sl.get("context_percentage"), sl.get("model")))
                print("    in claude agents: %s · hook data: %s · can receive messages: %s" % (
                    "yes" if r["in_claude_agents"] else "no", "yes" if r["has_hook_data"] else "no",
                    "yes" if r["has_socket"] else "no"))
                if r["last_message"]:
                    print("    last answer ends: …%s" % r["last_message"].replace("\n", " ")[-160:])
    hidden = len([r for r in rows if r["group"] == "closed"])
    if hidden and not show_all:
        print("\n(%d closed sessions hidden; use --all to show them)" % hidden)


if __name__ == "__main__":
    main()
