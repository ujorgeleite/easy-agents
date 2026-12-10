#!/usr/bin/env python3
"""Installs (or removes) the EasyAgents hooks and status line in ~/.claude/settings.json.

  python3 scripts/install.py              install
  python3 scripts/install.py --uninstall  remove only what this script added
  python3 scripts/install.py --dry-run    print the result without writing anything

Before writing, it backs up settings.json next to it (settings.json.bak-easy-agents-<date>).
It copies hook.py and statusline.py to ~/.easy-agents/bin, so moving the repository does
not break anything. An existing status line is kept: it is saved and run by ours.
Data from earlier versions (~/.fila) is moved to ~/.easy-agents.
"""
import json
import os
import shutil
import sys
import time

HOME = os.path.expanduser(os.environ.get("EASY_AGENTS_HOME", "~/.easy-agents"))
LEGACY_HOME = os.path.expanduser("~/.fila")
BIN = os.path.join(HOME, "bin")
ORIGINAL_STATUSLINE = os.path.join(HOME, "statusline-original.json")

# Commands this project ever installed, current and earlier (and the current BIN, when
# EASY_AGENTS_HOME points somewhere else).
HOOK_MARKERS = ("/.easy-agents/bin/hook.py", "fila_hook.py", os.path.join(BIN, "hook.py"))
STATUSLINE_MARKERS = ("/.easy-agents/bin/statusline.py", os.path.join(BIN, "statusline.py"))

# (event, matcher, async). PermissionRequest is synchronous so it can return a decision.
EVENTS = [
    ("SessionStart", None, True),
    ("UserPromptSubmit", None, True),
    ("PreToolUse", "*", True),
    ("PostToolUse", "*", True),
    ("PermissionRequest", "*", False),
    ("Notification", None, True),
    ("Stop", None, True),
    ("StopFailure", None, True),
    ("SessionEnd", None, True),
    ("SubagentStart", None, True),
    ("SubagentStop", None, True),
    ("TaskCreated", None, True),
    ("TaskCompleted", None, True),
    ("PreCompact", None, True),
    ("PostCompact", None, True),
]
PERMISSION_TIMEOUT = 120  # seconds; the hook itself gives up earlier (approvalWaitSeconds)


def settings_path():
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
    return os.path.join(base, "settings.json")


def is_ours(command):
    return any(marker in str(command or "") for marker in HOOK_MARKERS)


def is_our_statusline(status_line):
    command = str((status_line or {}).get("command", "")) if isinstance(status_line, dict) else ""
    return any(marker in command for marker in STATUSLINE_MARKERS)


def strip_hooks(hooks):
    """Removes, from every event, the handlers this project installed."""
    removed = 0
    for event in list(hooks.keys()):
        kept_groups = []
        for group in hooks.get(event) or []:
            handlers = group.get("hooks") or []
            kept = [h for h in handlers if not is_ours(h.get("command"))]
            removed += len(handlers) - len(kept)
            if kept:
                group = dict(group)
                group["hooks"] = kept
                kept_groups.append(group)
        if kept_groups:
            hooks[event] = kept_groups
        else:
            del hooks[event]
    return removed


def migrate_legacy_home():
    if os.path.isdir(LEGACY_HOME) and not os.path.exists(HOME):
        os.rename(LEGACY_HOME, HOME)
        return True
    return False


LEGACY_SHIM = os.path.join(BIN, "fila_hook.py")
SHIM_SOURCE = """#!/usr/bin/env python3
# Compatibility with EasyAgents 1.0. Sessions opened before the update keep calling
# ~/.fila/bin/fila_hook.py, the hook list they read when they started. ~/.fila now points
# to ~/.easy-agents, so they land here and run the current hook.
import os
import runpy

runpy.run_path(os.path.join(os.path.dirname(os.path.realpath(__file__)), "hook.py"), run_name="__main__")
"""


def install_legacy_shim(migrated, legacy_hooks):
    """Keeps sessions opened before the update reporting, until they are closed.

    Only for users of 1.0: when the data was just moved, 1.0 hooks were just removed, or the
    moved data still holds the 1.0 hook script.
    """
    if not (migrated or legacy_hooks or os.path.exists(LEGACY_SHIM)):
        return None
    with open(LEGACY_SHIM, "w", encoding="utf-8") as fh:
        fh.write(SHIM_SOURCE)
    if os.path.islink(LEGACY_HOME) or not os.path.lexists(LEGACY_HOME):
        if os.path.islink(LEGACY_HOME):
            os.remove(LEGACY_HOME)
        os.symlink(HOME, LEGACY_HOME)
        return "~/.fila points to %s, so sessions opened before the update keep reporting" % HOME
    return "~/.fila is still a folder; sessions opened before the update report there until restarted"


def remove_legacy_shim():
    if os.path.islink(LEGACY_HOME) and os.path.realpath(LEGACY_HOME) == os.path.realpath(HOME):
        os.remove(LEGACY_HOME)


def quote(path):
    return "'%s'" % path.replace("'", "'\\''")


def install_statusline(settings, python, script, dry):
    current = settings.get("statusLine")
    command = "%s %s" % (quote(python), quote(script))
    if is_our_statusline(current):
        updated = dict(current)
        updated["command"] = command
        settings["statusLine"] = updated
        return "kept (already EasyAgents)"
    if isinstance(current, dict) and current:
        if not dry:
            with open(ORIGINAL_STATUSLINE, "w", encoding="utf-8") as fh:
                json.dump(current, fh, indent=2)
        updated = dict(current)
        updated["type"] = "command"
        updated["command"] = command
        settings["statusLine"] = updated
        return "wraps your status line (it still shows the same)"
    settings["statusLine"] = {"type": "command", "command": command}
    return "installed"


def uninstall_statusline(settings):
    current = settings.get("statusLine")
    if not is_our_statusline(current):
        return "not ours, left as is"
    original = None
    try:
        with open(ORIGINAL_STATUSLINE, encoding="utf-8") as fh:
            original = json.load(fh)
    except (OSError, ValueError):
        pass
    if original:
        settings["statusLine"] = original
        return "restored your original status line"
    del settings["statusLine"]
    return "removed"


def main():
    args = set(sys.argv[1:])
    uninstall = "--uninstall" in args
    dry = "--dry-run" in args

    path = settings_path()
    here = os.path.dirname(os.path.abspath(__file__))
    python = sys.executable or "/usr/bin/python3"
    hook_script = os.path.join(BIN, "hook.py")
    statusline_script = os.path.join(BIN, "statusline.py")

    try:
        with open(path, encoding="utf-8") as fh:
            settings = json.load(fh)
    except FileNotFoundError:
        settings = {}
    except ValueError as exc:
        sys.exit("Could not read %s (invalid JSON: %s). Nothing was changed." % (path, exc))

    hooks = settings.get("hooks") or {}
    legacy_hooks = any("fila_hook.py" in json.dumps(groups) for groups in hooks.values())

    shim_result = None
    if not dry and not uninstall:
        migrated = migrate_legacy_home()
        if migrated:
            print("Moved data from ~/.fila to %s" % HOME)
        os.makedirs(BIN, exist_ok=True)
        # copy, not copy2: the file's time is the install time, which `make doctor` reads.
        shutil.copy(os.path.join(here, "hook.py"), hook_script)
        shutil.copy(os.path.join(here, "statusline.py"), statusline_script)
        shim_result = install_legacy_shim(migrated, legacy_hooks)
    if not dry and uninstall:
        remove_legacy_shim()

    removed = strip_hooks(hooks)
    if uninstall:
        statusline_result = uninstall_statusline(settings)
    else:
        command = "%s %s" % (quote(python), quote(hook_script))
        for event, matcher, is_async in EVENTS:
            handler = {"type": "command", "command": command}
            if is_async:
                handler["async"] = True
                handler["timeout"] = 10
            else:
                handler["timeout"] = PERMISSION_TIMEOUT
            group = {"hooks": [handler]}
            if matcher is not None:
                group = {"matcher": matcher, "hooks": [handler]}
            hooks.setdefault(event, []).append(group)
        statusline_result = install_statusline(settings, python, statusline_script, dry)

    if hooks:
        settings["hooks"] = hooks
    else:
        settings.pop("hooks", None)

    if dry:
        print(json.dumps({"hooks": settings.get("hooks", {}), "statusLine": settings.get("statusLine")},
                         indent=2, ensure_ascii=False))
        return

    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.exists(path):
        stamp = time.strftime("%Y%m%d-%H%M%S")
        backup = "%s.bak-easy-agents-%s" % (path, stamp)
        n = 1
        while os.path.exists(backup):
            n += 1
            backup = "%s.bak-easy-agents-%s-%d" % (path, stamp, n)
        shutil.copy2(path, backup)
        print("Backup:      %s" % backup)
    tmp = path + ".tmp-easy-agents"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(settings, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    os.replace(tmp, path)

    if uninstall:
        print("Removed %d EasyAgents hooks from %s." % (removed, path))
        print("Status line: %s" % statusline_result)
    else:
        print("Hooks:       %d events in %s" % (len(EVENTS), path))
        print("Status line: %s" % statusline_result)
        print("Python:      %s" % python)
        print("Data:        %s" % HOME)
        if shim_result:
            print("1.0 sessions: %s" % shim_result)
        print("New sessions start reporting right away; open ones after their next turn.")


if __name__ == "__main__":
    main()
