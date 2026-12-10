#!/usr/bin/env python3
"""Checks that EasyAgents is set up and receiving data, and says what to fix.

  python3 scripts/doctor.py

Read only: it changes nothing. Each line starts with ✓ (fine), ! (needs a look) or · (info).
"""
import glob
import hashlib
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import install  # noqa: E402  (same folder: the list of events and the markers)

HOME = install.HOME
NOW = time.time()
problems = 0



def app_binary():
    """The installed app's executable: /Applications first, then ~/Applications."""
    for folder in ("/Applications", os.path.expanduser("~/Applications")):
        path = os.path.join(folder, "EasyAgents.app/Contents/MacOS/EasyAgents")
        if os.path.exists(path):
            return path
    return "/Applications/EasyAgents.app/Contents/MacOS/EasyAgents"

def say(ok, text):
    global problems
    if ok is None:
        print("  · " + text)
    elif ok:
        print("  ✓ " + text)
    else:
        problems += 1
        print("  ! " + text)


def ago(ts):
    if not ts:
        return "never"
    s = max(0, NOW - ts)
    if s < 60:
        return "just now"
    if s < 3600:
        return "%d min ago" % (s // 60)
    if s < 86400:
        return "%d h ago" % (s // 3600)
    return "%d days ago" % (s // 86400)


def read_json(path, default=None):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return default


def md5(path):
    try:
        with open(path, "rb") as fh:
            return hashlib.md5(fh.read()).hexdigest()
    except OSError:
        return None


def check_settings():
    print("Claude Code settings")
    path = install.settings_path()
    settings = read_json(path)
    if settings is None:
        say(False, "cannot read %s" % path)
        return
    hooks = settings.get("hooks") or {}
    ours, legacy = set(), 0
    for event, groups in hooks.items():
        for group in groups or []:
            for handler in group.get("hooks") or []:
                command = str(handler.get("command") or "")
                if "fila_hook.py" in command:
                    legacy += 1
                elif install.is_ours(command):
                    ours.add(event)
    expected = {event for event, _, _ in install.EVENTS}
    missing = sorted(expected - ours)
    say(not missing, "hooks: %d of %d events" % (len(ours & expected), len(expected))
        + ("" if not missing else " (missing: %s; run make hooks)" % ", ".join(missing)))
    if legacy:
        say(False, "%d hooks from the old version (fila_hook.py) are still there; run make hooks" % legacy)
    status_line = settings.get("statusLine") or {}
    command = str(status_line.get("command") or "")
    ours_line = install.is_our_statusline(status_line)
    say(ours_line, "status line: " + ("EasyAgents" if ours_line else (command or "none") + "; run make hooks"))
    original = read_json(install.ORIGINAL_STATUSLINE) or {}
    if original.get("command"):
        say(None, "it also runs your previous status line: %s" % original["command"])


def check_installed_scripts():
    print("Installed scripts (%s)" % install.BIN)
    for name in ("hook.py", "statusline.py"):
        installed = os.path.join(install.BIN, name)
        repo = os.path.join(HERE, name)
        if not os.path.exists(installed):
            say(False, "%s is missing; run make hooks" % name)
        elif md5(installed) != md5(repo):
            say(False, "%s is older than the one in this repository; run make hooks" % name)
        else:
            say(True, "%s is up to date" % name)


def check_legacy():
    """1.0 users: sessions opened before the update still call ~/.fila/bin/fila_hook.py."""
    if not os.path.exists(install.LEGACY_SHIM):
        return
    print("Sessions opened before 1.1")
    with open(install.LEGACY_SHIM, encoding="utf-8") as fh:
        is_shim = "runpy" in fh.read()
    points_here = os.path.realpath(install.LEGACY_HOME) == os.path.realpath(HOME)
    say(is_shim and points_here,
        "they keep reporting through ~/.fila" if is_shim and points_here
        else "they call ~/.fila/bin/fila_hook.py, which is not set up; run make hooks")


def check_data():
    print("Data (%s)" % HOME)
    events = os.path.join(HOME, "events.jsonl")
    last = os.path.getmtime(events) if os.path.exists(events) else None
    hook = os.path.join(install.BIN, "hook.py")
    installed = os.path.getmtime(hook) if os.path.exists(hook) else None
    # Nothing happened since the install: missing data is expected, not a problem.
    quiet = bool(installed) and (last is None or last < installed)
    if quiet:
        say(None, "no hook event since the install (%s): sessions report at their next prompt or tool call"
            % ago(installed))
    else:
        say(last is not None and NOW - last < 86400, "last hook event: %s" % ago(last))

    states = [s for s in (read_json(p) for p in glob.glob(os.path.join(HOME, "sessions", "*.json"))) if s]
    recent = [s for s in states if NOW - (s.get("last_event_at") or 0) < 86400]
    with_socket = [s for s in recent if s.get("socket")]
    say(None, "%d sessions known, %d active in the last 24 h" % (len(states), len(recent)))
    say(None if quiet else (bool(with_socket) or not recent),
        "%d of them can receive messages from the widget (they report an inbox socket)" % len(with_socket))

    usage = read_json(os.path.join(HOME, "usage.json"))
    if not usage:
        say(None if quiet else False,
            "no plan usage yet: the app asks Anthropic for it every 3 min (Claude Desktop does not run the "
            "status line). Try: %s --fetch-usage" % app_binary())
    else:
        updated = usage.get("updated_at")
        five = (usage.get("five_hour") or {}).get("used_percentage")
        source = "Anthropic" if usage.get("source") == "api" else "status line"
        say(NOW - (updated or 0) < 6 * 3600,
            "plan usage: 5 h at %s%%, updated %s (from %s)" % (five, ago(updated), source))

    lines = [s for s in (read_json(p) for p in glob.glob(os.path.join(HOME, "status", "*.json"))) if s]
    by_id = {s.get("session_id"): s for s in states}
    desktop_ids = {sid for sid, s in by_id.items()
                   if "desktop" in str((s.get("origin") or {}).get("CLAUDE_CODE_ENTRYPOINT") or "")}
    from_desktop = [l for l in lines if l.get("session_id") in desktop_ids]
    say(None, "status line ran for %d sessions (%d of them in Claude Desktop)" % (len(lines), len(from_desktop)))

    settings = read_json(os.path.join(HOME, "settings.json")) or {}
    say(None, "allow or deny from the widget: %s" % ("on" if settings.get("approveFromWidget") else "off"))

    errors = os.path.join(HOME, "errors.log")
    if os.path.exists(errors) and os.path.getsize(errors) > 0:
        with open(errors, encoding="utf-8", errors="replace") as fh:
            tail = fh.read().splitlines()[-3:]
        say(NOW - os.path.getmtime(errors) > 86400, "errors.log, last lines:")
        for line in tail:
            print("      " + line[:200])


def check_claude():
    print("Claude Code")
    try:
        out = subprocess.run(["claude", "--version"], capture_output=True, text=True, timeout=15)
        say(out.returncode == 0, "claude %s" % (out.stdout.strip() or out.stderr.strip()))
    except (OSError, subprocess.TimeoutExpired) as exc:
        say(False, "cannot run claude: %s" % exc)


def main():
    check_settings()
    check_installed_scripts()
    check_legacy()
    check_data()
    check_claude()
    print()
    print("All good." if problems == 0 else "%d thing(s) to look at." % problems)


if __name__ == "__main__":
    main()
