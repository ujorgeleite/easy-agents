#!/usr/bin/env python3
"""EasyAgents hook: records what each Claude Code session is doing.

`scripts/install.py` copies this file to ~/.easy-agents/bin/ and registers it for
SessionStart, UserPromptSubmit, PreToolUse, PostToolUse, PermissionRequest,
Notification, Stop, StopFailure, SessionEnd, SubagentStart, SubagentStop,
TaskCreated, TaskCompleted, PreCompact and PostCompact.

It writes:
  ~/.easy-agents/sessions/<id>.json   the latest state of each session (read by the app)
  ~/.easy-agents/events.jsonl         one line per state change (for `make events`)

Every event runs async except PermissionRequest. That one waits for a decision from
the widget, but only when "approve from the widget" is turned on in the app.
The hook never fails a session: errors go to ~/.easy-agents/errors.log and it exits 0.
It makes no network requests and never reads tokens or keys.
"""
import json
import os
import re
import subprocess
import sys
import time
import traceback
import uuid

try:
    import fcntl
except ImportError:  # pragma: no cover
    fcntl = None

HOME = os.path.expanduser(os.environ.get("EASY_AGENTS_HOME", "~/.easy-agents"))
SESSIONS = os.path.join(HOME, "sessions")
PERMISSIONS = os.path.join(HOME, "permissions")
EVENTS = os.path.join(HOME, "events.jsonl")
ERRORS = os.path.join(HOME, "errors.log")
SETTINGS = os.path.join(HOME, "settings.json")

# The only environment variables read. Never CLAUDE_CODE_MESSAGING_TOKEN or any credential.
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
SOCKET_ENV = "CLAUDE_CODE_MESSAGING_SOCKET"

WAITING_NOTIFICATIONS = ("permission_prompt", "elicitation_dialog", "agent_needs_input")
FILE_TOOLS = ("Edit", "Write", "MultiEdit", "NotebookEdit")
TOOL_EVENTS = ("PreToolUse", "PostToolUse")
MAX_FILES = 50
MAX_TASKS = 100


def cut(text, n):
    if text is None:
        return None
    text = str(text)
    return text if len(text) <= n else text[: n - 1] + "…"


def cut_start(text, n):
    """Keeps the end: the question or the summary is at the end of an answer."""
    if text is None:
        return None
    text = str(text)
    return text if len(text) <= n else "…" + text[-(n - 1):]


def ancestry(max_levels=8):
    """Names of the processes above the hook: tells Terminal, iTerm, Claude Desktop… apart."""
    chain = []
    pid = os.getppid()
    for _ in range(max_levels):
        if pid <= 1:
            break
        try:
            out = subprocess.run(["ps", "-o", "ppid=,comm=", "-p", str(pid)],
                                 capture_output=True, text=True, timeout=1).stdout.strip()
        except Exception:
            break
        parts = out.split(None, 1)
        if len(parts) < 2:
            break
        chain.append(os.path.basename(parts[1].strip()))
        try:
            pid = int(parts[0])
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
    tmp = "%s.tmp%d" % (path, os.getpid())
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=1)
    os.replace(tmp, path)


def read_json(path, default=None):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return default


def tool_detail(tool_input):
    """A short human detail for a tool call: the command, the file, the URL…"""
    if not isinstance(tool_input, dict):
        return None
    for key in ("command", "file_path", "notebook_path", "url", "query", "pattern",
                "description", "subject", "prompt"):
        value = tool_input.get(key)
        if value:
            return cut(str(value).replace("\n", " "), 160)
    return None


# ---------- tasks (Claude's own task list) ----------

def find_task(tasks, task_id=None, subject=None):
    for task in tasks:
        if task_id is not None and str(task.get("id")) == str(task_id):
            return task
        if subject is not None and task.get("subject") == subject:
            return task
    return None


PLAN_STATUSES = ("pending", "in_progress", "completed")


def is_plan_tool(tool_name):
    """Claude Desktop's task list: the `update_plan` tool of its `ccd_turn` server."""
    name = str(tool_name or "")
    return name.endswith("__update_plan") and "ccd_turn" in name


def update_tasks_from_plan(state, tool_input):
    """Claude Desktop keeps the session's task list with one tool and three kinds of call:
    {"items": [{"content", "status"}, ...]} sends the whole list; {"advance": true} completes
    the step in progress and starts the next; {"done": [2], "start": 4} marks steps by number."""
    items = tool_input.get("items")
    if isinstance(items, list):
        state["tasks"] = [
            {"id": "p%d" % (i + 1), "subject": cut(item.get("content"), 160),
             "status": item.get("status") if item.get("status") in PLAN_STATUSES else "pending"}
            for i, item in enumerate(items[:MAX_TASKS]) if isinstance(item, dict) and item.get("content")
        ]
        return True
    tasks = state.get("tasks") or []
    if not tasks:
        # The list was sent before this hook knew the tool (or before the hook was
        # installed): rebuild it from the plan calls in the transcript.
        return replay_plan(state, tool_input)
    changed = False
    if tool_input.get("advance"):
        current = next((i for i, t in enumerate(tasks) if t.get("status") == "in_progress"), None)
        if current is not None:
            tasks[current]["status"] = "completed"
        start = (current + 1) if current is not None else 0
        upcoming = next((i for i in range(start, len(tasks)) if tasks[i].get("status") == "pending"), None)
        if upcoming is not None:
            tasks[upcoming]["status"] = "in_progress"
        changed = True
    for number in tool_input.get("done") or []:
        if isinstance(number, int) and 1 <= number <= len(tasks):
            tasks[number - 1]["status"] = "completed"
            changed = True
    start = tool_input.get("start")
    if isinstance(start, int) and 1 <= start <= len(tasks):
        for task in tasks:
            if task.get("status") == "in_progress":
                task["status"] = "pending"
        tasks[start - 1]["status"] = "in_progress"
        changed = True
    return changed


TRANSCRIPT_TAIL = 2 * 1024 * 1024
PLAN_SCAN_TAIL = 8 * 1024 * 1024


def plan_calls(path, max_bytes=TRANSCRIPT_TAIL):
    """The inputs of the plan tool calls in the end of a transcript, oldest first."""
    try:
        with open(path, "rb") as fh:
            fh.seek(0, os.SEEK_END)
            size = fh.tell()
            fh.seek(max(0, size - max_bytes))
            lines = fh.read().decode("utf-8", errors="replace").splitlines()
    except (OSError, TypeError):
        return []
    calls = []
    seen = set()  # a transcript can hold the same tool call twice
    for line in lines:
        if "update_plan" not in line:
            continue
        try:
            content = (json.loads(line).get("message") or {}).get("content")
        except ValueError:
            continue
        for block in content if isinstance(content, list) else []:
            if isinstance(block, dict) and block.get("type") == "tool_use" \
                    and is_plan_tool(block.get("name")) and isinstance(block.get("input"), dict):
                if block.get("id") in seen:
                    continue
                seen.add(block.get("id"))
                calls.append(block["input"])
    return calls


def replay_plan(state, tool_input, max_bytes=TRANSCRIPT_TAIL):
    calls = plan_calls(state.get("transcript_path"), max_bytes)
    start = max((i for i, c in enumerate(calls) if isinstance(c.get("items"), list)), default=None)
    if start is None:
        return False
    for call in calls[start:]:
        if call.get("items") is not None or state.get("tasks"):
            update_tasks_from_plan(state, call)
    # The call being handled is usually in the transcript already; apply it only if not.
    if tool_input is not None and calls[-1] != tool_input:
        update_tasks_from_plan(state, tool_input)
    return bool(state.get("tasks"))


def update_tasks_from_tool(state, tool_name, tool_input, tool_response):
    if not isinstance(tool_input, dict):
        return False
    tasks = state.setdefault("tasks", [])
    if tool_name == "TodoWrite" and isinstance(tool_input.get("todos"), list):
        state["tasks"] = [
            {"id": str(i + 1), "subject": cut(t.get("content"), 160), "status": t.get("status"),
             "active_form": cut(t.get("activeForm"), 160)}
            for i, t in enumerate(tool_input["todos"][:MAX_TASKS]) if isinstance(t, dict)
        ]
        return True
    if tool_name == "TaskCreate":
        subject = cut(tool_input.get("subject"), 160)
        task = find_task(tasks, subject=subject)
        if task is None:
            match = re.search(r"#(\d+)", str(tool_response or ""))
            task = {"id": match.group(1) if match else "c%d" % (len(tasks) + 1),
                    "subject": subject, "status": "pending"}
            tasks.append(task)
        if tool_input.get("activeForm"):
            task["active_form"] = cut(tool_input.get("activeForm"), 160)
        del tasks[:-MAX_TASKS]
        return True
    if is_plan_tool(tool_name):
        return update_tasks_from_plan(state, tool_input)
    if tool_name == "TaskUpdate":
        task = find_task(tasks, task_id=tool_input.get("taskId"))
        if task is None:
            return False
        status = tool_input.get("status")
        if status == "deleted":
            tasks.remove(task)
        elif status:
            task["status"] = status
        if tool_input.get("subject"):
            task["subject"] = cut(tool_input.get("subject"), 160)
        if tool_input.get("activeForm"):
            task["active_form"] = cut(tool_input.get("activeForm"), 160)
        return True
    return False


# ---------- state ----------

def apply(state, ev, data, ts, request_id):
    """Updates the session state. Returns True if anything changed."""

    def set_state(value, **extra):
        state["state"] = value
        state["state_since"] = ts
        state.update(extra)

    # Async events can arrive out of order: an event older than the current state
    # does not change the state (it is still logged).
    older = ts < state.get("state_since", 0)
    turn = state.setdefault("turn", {})

    if ev == "SessionStart":
        state.setdefault("first_seen", ts)
        state["start_source"] = data.get("source")
        if data.get("session_title"):
            state["title"] = data.get("session_title")
        if data.get("model"):
            state["model"] = data.get("model")
        if not older and state.get("state") in (None, "ended"):
            set_state("started")
        return True

    if ev == "UserPromptSubmit":
        prompt = cut(data.get("prompt"), 300)
        state.setdefault("first_prompt", prompt)
        state["last_prompt"] = prompt
        state["turn"] = {"started_at": ts, "tool_count": 0, "files": [], "subagents": 0}
        state["activity"] = None
        state["permission"] = None
        if not older:
            set_state("working", waiting_for=None, waiting_detail=None)
        return True

    if ev == "PreToolUse":
        name = data.get("tool_name")
        state["activity"] = {"tool": name, "detail": tool_detail(data.get("tool_input")),
                             "started_at": ts, "running": True}
        turn["tool_count"] = turn.get("tool_count", 0) + 1
        turn.setdefault("started_at", ts)
        tool_input = data.get("tool_input") or {}
        if name in FILE_TOOLS and isinstance(tool_input, dict):
            path = tool_input.get("file_path") or tool_input.get("notebook_path")
            files = turn.setdefault("files", [])
            if path and path not in files and len(files) < MAX_FILES:
                files.append(path)
        if not older and state.get("state") not in ("working",):
            set_state("working", waiting_for=None, waiting_detail=None)
        return True

    if ev == "PostToolUse":
        activity = state.get("activity")
        if activity and activity.get("tool") == data.get("tool_name"):
            activity["running"] = False
            activity["ended_at"] = ts
        update_tasks_from_tool(state, data.get("tool_name"), data.get("tool_input"), data.get("tool_response"))
        if not state.get("tasks") and not state.get("plan_scanned"):
            # Once per session: a list sent before this hook knew the plan tool shows up now,
            # not only at the next plan call.
            state["plan_scanned"] = True
            replay_plan(state, None, max_bytes=PLAN_SCAN_TAIL)
        if not older and state.get("state") != "working":
            set_state("working", waiting_for=None, waiting_detail=None)
        state["permission"] = None
        return True

    if ev == "PermissionRequest":
        detail = tool_detail(data.get("tool_input"))
        state["permission"] = {"id": request_id, "tool": data.get("tool_name"), "detail": detail, "at": ts}
        if not older:
            label = data.get("tool_name") or "?"
            set_state("waiting", waiting_for="permission",
                      waiting_detail="%s: %s" % (label, detail) if detail else label)
        return True

    if ev == "Notification":
        ntype = data.get("notification_type")
        state["last_notification"] = {"type": ntype, "message": cut(data.get("message"), 200), "at": ts}
        if ntype in WAITING_NOTIFICATIONS and not older and state.get("state") != "waiting":
            set_state("waiting", waiting_for=ntype, waiting_detail=cut(data.get("message"), 200))
        return True

    if ev == "Stop":
        if not older:
            set_state("stopped", last_message=cut_start(data.get("last_assistant_message"), 1200),
                      waiting_for=None, waiting_detail=None)
            turn["ended_at"] = ts
            if turn.get("started_at"):
                turn["duration"] = round(ts - turn["started_at"], 1)
            turn["subagents"] = 0
            state["activity"] = None
            state["permission"] = None
        return True

    if ev == "StopFailure":
        if not older:
            error = data.get("error")
            set_state("failed", error=cut(error, 200) if error is not None else None,
                      error_details=cut(data.get("error_details"), 200))
            state["activity"] = None
        return True

    if ev == "SessionEnd":
        state["end_reason"] = data.get("reason")
        state["state_before_end"] = state.get("state")
        if not older:
            set_state("ended")
            state["activity"] = None
        return True

    if ev == "SubagentStart":
        turn["subagents"] = turn.get("subagents", 0) + 1
        return True

    if ev == "SubagentStop":
        turn["subagents"] = max(0, turn.get("subagents", 0) - 1)
        return True

    if ev == "TaskCreated":
        tasks = state.setdefault("tasks", [])
        if find_task(tasks, task_id=data.get("task_id")) is None:
            tasks.append({"id": str(data.get("task_id")), "subject": cut(data.get("task_subject"), 160),
                          "status": "pending"})
            del tasks[:-MAX_TASKS]
        return True

    if ev == "TaskCompleted":
        task = find_task(state.setdefault("tasks", []), task_id=data.get("task_id"))
        if task is not None:
            task["status"] = "completed"
        return True

    if ev == "PreCompact":
        state["activity"] = {"tool": "Compact", "detail": None, "started_at": ts, "running": True}
        return True

    if ev == "PostCompact":
        activity = state.get("activity")
        if activity and activity.get("tool") == "Compact":
            activity["running"] = False
            activity["ended_at"] = ts
        return True

    return False


class SessionLock(object):
    def __init__(self, path):
        self.path = path + ".lock"
        self.fh = None

    def __enter__(self):
        self.fh = open(self.path, "w")
        if fcntl:
            fcntl.flock(self.fh, fcntl.LOCK_EX)
        return self

    def __exit__(self, *exc):
        self.fh.close()


def update_state(sid, ev, data, ts, request_id):
    path = os.path.join(SESSIONS, "%s.json" % sid)
    with SessionLock(path):
        state = read_json(path) or {"session_id": sid}
        previous = state.get("state")
        is_new = "origin" not in state
        if is_new:
            state["origin"] = origin_info()
        if os.environ.get(SOCKET_ENV):
            state["socket"] = os.environ.get(SOCKET_ENV)
        state["cwd"] = data.get("cwd") or state.get("cwd")
        state["transcript_path"] = data.get("transcript_path") or state.get("transcript_path")
        state.setdefault("first_seen", ts)
        changed = apply(state, ev, data, ts, request_id) or is_new
        if changed:
            state["last_event"] = ev
            state["last_event_at"] = ts
            write_atomic(path, state)
    return state, is_new, previous != state.get("state")


def log_event(ev, sid, data, state, is_new, ts):
    record = {
        "ts": round(ts, 3), "event": ev, "session_id": sid, "cwd": data.get("cwd"),
        "state": state.get("state"),
        "permission_mode": data.get("permission_mode"),
        "notification_type": data.get("notification_type"), "message": cut(data.get("message"), 200),
        "source": data.get("source"), "reason": data.get("reason"), "error": data.get("error"),
        "tool": data.get("tool_name"), "detail": tool_detail(data.get("tool_input")),
        "task": cut(data.get("task_subject"), 120),
        "prompt": cut(data.get("prompt"), 200),
        "last_assistant_message": cut_start(data.get("last_assistant_message"), 400),
        "fields": sorted(data.keys()),
    }
    if is_new:
        record["origin"] = state.get("origin")
        record["has_socket"] = bool(state.get("socket"))
    record = {k: v for k, v in record.items() if v is not None}
    with open(EVENTS, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(record, ensure_ascii=False) + "\n")


# ---------- approve from the widget ----------

def mark_resolved(session_path, request_id):
    """The widget answered: the session goes back to working."""
    with SessionLock(session_path):
        state = read_json(session_path)
        if not state or (state.get("permission") or {}).get("id") != request_id:
            return
        now = time.time()
        state["permission"] = None
        if state.get("state") == "waiting":
            state.update({"state": "working", "state_since": now, "waiting_for": None, "waiting_detail": None})
        state["last_event_at"] = now
        write_atomic(session_path, state)


def wait_for_decision(sid, request_id):
    """Waits for the app to write a decision for this permission request.

    Only when "approve from the widget" is on. Gives up when the session moves on
    (you answered in the session itself) or after `approvalWaitSeconds`.
    """
    settings = read_json(SETTINGS, {}) or {}
    if not settings.get("approveFromWidget"):
        return
    wait = float(settings.get("approvalWaitSeconds", 55))
    os.makedirs(PERMISSIONS, exist_ok=True)
    decision_path = os.path.join(PERMISSIONS, "%s.json" % request_id)
    session_path = os.path.join(SESSIONS, "%s.json" % sid)
    deadline = time.time() + wait
    try:
        while time.time() < deadline:
            decision = read_json(decision_path)
            if decision and decision.get("behavior") in ("allow", "deny"):
                out = {"behavior": decision["behavior"]}
                if decision["behavior"] == "deny":
                    out["message"] = "Denied from EasyAgents."
                sys.stdout.write(json.dumps({"hookSpecificOutput": {
                    "hookEventName": "PermissionRequest", "decision": out}}))
                mark_resolved(session_path, request_id)
                return
            state = read_json(session_path, {}) or {}
            if (state.get("permission") or {}).get("id") != request_id:
                return  # answered somewhere else
            time.sleep(0.25)
    finally:
        try:
            os.remove(decision_path)
        except OSError:
            pass


def main():
    ts = time.time()
    raw = sys.stdin.read()
    data = json.loads(raw) if raw.strip() else {}
    ev = data.get("hook_event_name") or "unknown"
    sid = data.get("session_id")
    if not sid:
        return
    os.makedirs(SESSIONS, exist_ok=True)
    request_id = uuid.uuid4().hex[:12] if ev == "PermissionRequest" else None
    state, is_new, state_changed = update_state(sid, ev, data, ts, request_id)
    # Tool events fire on every tool call: only log them when the session changes state.
    if ev not in TOOL_EVENTS or state_changed or is_new:
        log_event(ev, sid, data, state, is_new, ts)
    if ev == "PermissionRequest":
        wait_for_decision(sid, request_id)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        try:
            os.makedirs(HOME, exist_ok=True)
            with open(ERRORS, "a", encoding="utf-8") as fh:
                fh.write(time.strftime("%Y-%m-%d %H:%M:%S ") + traceback.format_exc() + "\n")
        except Exception:
            pass
    sys.exit(0)
