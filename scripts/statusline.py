#!/usr/bin/env python3
"""EasyAgents status line: records plan usage and per-session context, then prints a status line.

Claude Code runs the status line command after each assistant message and passes a JSON
object on stdin. This script keeps what the app needs:

  ~/.easy-agents/usage.json             5-hour and 7-day plan usage and when they reset
  ~/.easy-agents/usage-history.jsonl    usage over time, to estimate the pace
  ~/.easy-agents/status/<id>.json       context used, model and lines changed, per session

Then it prints a status line. If you already had a status line command, `install.py`
saved it to ~/.easy-agents/statusline-original.json and this script runs it with the same
input and prints its output, so your status line looks exactly as before.
"""
import json
import os
import subprocess
import sys
import time
import traceback

HOME = os.path.expanduser(os.environ.get("EASY_AGENTS_HOME", "~/.easy-agents"))
USAGE = os.path.join(HOME, "usage.json")
HISTORY = os.path.join(HOME, "usage-history.jsonl")
STATUS = os.path.join(HOME, "status")
ORIGINAL = os.path.join(HOME, "statusline-original.json")
ERRORS = os.path.join(HOME, "errors.log")

HISTORY_EVERY = 300     # seconds between samples when nothing changes
HISTORY_MAX = 3000      # lines kept in usage-history.jsonl
ORIGINAL_TIMEOUT = 5    # seconds


def read_json(path, default=None):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return default


def write_atomic(path, data):
    tmp = "%s.tmp%d" % (path, os.getpid())
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(data, fh, ensure_ascii=False)
    os.replace(tmp, path)


def window(limits, key):
    value = (limits or {}).get(key)
    if not isinstance(value, dict) or value.get("used_percentage") is None:
        return None
    return {"used_percentage": value.get("used_percentage"), "resets_at": value.get("resets_at")}


def record_usage(data, now):
    limits = data.get("rate_limits")
    five = window(limits, "five_hour")
    seven = window(limits, "seven_day")
    if not five and not seven:
        return
    previous = read_json(USAGE, {}) or {}
    usage = {"five_hour": five, "seven_day": seven, "updated_at": now,
             "history_at": previous.get("history_at", 0)}
    changed = (five or {}).get("used_percentage") != ((previous.get("five_hour") or {}).get("used_percentage")) \
        or (seven or {}).get("used_percentage") != ((previous.get("seven_day") or {}).get("used_percentage"))
    if changed or now - usage["history_at"] >= HISTORY_EVERY:
        usage["history_at"] = now
        sample = {"t": round(now), "five": (five or {}).get("used_percentage"),
                  "five_resets": (five or {}).get("resets_at"),
                  "seven": (seven or {}).get("used_percentage")}
        append_history(sample)
    write_atomic(USAGE, usage)


def append_history(sample):
    with open(HISTORY, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(sample) + "\n")
    try:
        if os.path.getsize(HISTORY) > HISTORY_MAX * 120:
            with open(HISTORY, encoding="utf-8") as fh:
                lines = fh.readlines()[-HISTORY_MAX // 2:]
            tmp = HISTORY + ".tmp%d" % os.getpid()
            with open(tmp, "w", encoding="utf-8") as fh:
                fh.writelines(lines)
            os.replace(tmp, HISTORY)
    except OSError:
        pass


def record_session(data, now):
    sid = data.get("session_id")
    if not sid:
        return
    context = data.get("context_window") or {}
    cost = data.get("cost") or {}
    model = data.get("model") or {}
    status = {
        "session_id": sid,
        "context_percentage": context.get("used_percentage"),
        "model": model.get("display_name") or model.get("id"),
        "cost_usd": cost.get("total_cost_usd"),
        "lines_added": cost.get("total_lines_added"),
        "lines_removed": cost.get("total_lines_removed"),
        "updated_at": now,
    }
    os.makedirs(STATUS, exist_ok=True)
    write_atomic(os.path.join(STATUS, "%s.json" % sid), status)


def default_line(data):
    parts = []
    model = (data.get("model") or {}).get("display_name")
    if model:
        parts.append(model)
    context = (data.get("context_window") or {}).get("used_percentage")
    if context is not None:
        parts.append("ctx %d%%" % round(context))
    limits = data.get("rate_limits") or {}
    five = window(limits, "five_hour")
    if five:
        text = "5h %d%%" % round(five["used_percentage"])
        if five.get("resets_at"):
            text += " (resets %s)" % time.strftime("%H:%M", time.localtime(five["resets_at"]))
        parts.append(text)
    seven = window(limits, "seven_day")
    if seven:
        parts.append("7d %d%%" % round(seven["used_percentage"]))
    return " · ".join(parts)


def main():
    raw = sys.stdin.read()
    try:
        data = json.loads(raw) if raw.strip() else {}
    except ValueError:
        data = {}
    now = time.time()
    try:
        os.makedirs(HOME, exist_ok=True)
        record_usage(data, now)
        record_session(data, now)
    except Exception:
        with open(ERRORS, "a", encoding="utf-8") as fh:
            fh.write(time.strftime("%Y-%m-%d %H:%M:%S statusline ") + traceback.format_exc() + "\n")

    original = read_json(ORIGINAL)
    command = (original or {}).get("command")
    if command:
        try:
            result = subprocess.run(command, shell=True, input=raw, capture_output=True,
                                    text=True, timeout=ORIGINAL_TIMEOUT)
            sys.stdout.write(result.stdout)
            return
        except Exception:
            pass
    line = default_line(data)
    if line:
        sys.stdout.write(line + "\n")


if __name__ == "__main__":
    main()
