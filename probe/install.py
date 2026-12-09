#!/usr/bin/env python3
"""Instala (ou remove) os hooks da fila no ~/.claude/settings.json.

  python3 probe/install.py              instala
  python3 probe/install.py --uninstall  remove só o que este script colocou
  python3 probe/install.py --dry-run    mostra o resultado sem gravar

Antes de gravar, faz um backup ao lado: settings.json.bak-fila-<data>.
Os hooks são async: rodam em segundo plano e não atrasam nenhuma sessão.
"""
import json
import os
import shutil
import sys
import time

MARKER = "fila_hook.py"
EVENTS = [
    ("SessionStart", None),
    ("UserPromptSubmit", None),
    ("PermissionRequest", "*"),
    ("PostToolUse", "*"),
    ("Notification", None),
    ("Stop", None),
    ("StopFailure", None),
    ("SessionEnd", None),
]


def settings_path():
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
    return os.path.join(base, "settings.json")


def strip_ours(hooks):
    """Remove de cada evento os handlers que chamam fila_hook.py."""
    removed = 0
    for event in list(hooks.keys()):
        groups = hooks.get(event) or []
        kept_groups = []
        for group in groups:
            handlers = group.get("hooks") or []
            kept = [h for h in handlers if MARKER not in str(h.get("command", ""))]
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


def main():
    args = set(sys.argv[1:])
    uninstall = "--uninstall" in args
    dry = "--dry-run" in args

    path = settings_path()
    # The hook is copied to ~/.fila/bin so the hooks keep working if the repo moves.
    source = os.path.abspath(os.path.join(os.path.dirname(__file__), "fila_hook.py"))
    fila_home = os.path.expanduser(os.environ.get("FILA_HOME", "~/.fila"))
    hook_script = os.path.join(fila_home, "bin", "fila_hook.py")
    python = sys.executable or "/usr/bin/python3"
    if not uninstall and not dry:
        os.makedirs(os.path.dirname(hook_script), exist_ok=True)
        shutil.copy2(source, hook_script)

    try:
        with open(path, encoding="utf-8") as fh:
            settings = json.load(fh)
    except FileNotFoundError:
        settings = {}
    except ValueError as exc:
        sys.exit("Não consegui ler %s (JSON inválido: %s). Nada foi alterado." % (path, exc))

    hooks = settings.get("hooks") or {}
    removed = strip_ours(hooks)

    if not uninstall:
        command = "'%s' '%s'" % (python, hook_script)
        for event, matcher in EVENTS:
            group = {"hooks": [{"type": "command", "command": command, "async": True, "timeout": 10}]}
            if matcher is not None:
                group = {"matcher": matcher, "hooks": group["hooks"]}
            hooks.setdefault(event, []).append(group)

    if hooks:
        settings["hooks"] = hooks
    else:
        settings.pop("hooks", None)

    if dry:
        print(json.dumps(settings.get("hooks", {}), indent=2, ensure_ascii=False))
        return

    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.exists(path):
        backup = "%s.bak-fila-%s" % (path, time.strftime("%Y%m%d-%H%M%S"))
        n = 1
        while os.path.exists(backup):
            n += 1
            backup = "%s.bak-fila-%s-%d" % (path, time.strftime("%Y%m%d-%H%M%S"), n)
        shutil.copy2(path, backup)
        print("Backup: %s" % backup)
    tmp = path + ".tmp-fila"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(settings, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    os.replace(tmp, path)

    if uninstall:
        print("Removidos %d hooks da fila de %s." % (removed, path))
    else:
        print("Hooks da fila instalados em %s (%d eventos)." % (path, len(EVENTS)))
        print("Python: %s" % python)
        print("Hook:   %s" % hook_script)
        print("Dados:  %s" % fila_home)
        print("Para o teste, abra uma sessão nova; se uma sessão já aberta não registrar nada, reabra.")


if __name__ == "__main__":
    main()
