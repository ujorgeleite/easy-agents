#!/usr/bin/env python3
"""Sends a message to a Claude Code session through its inbox socket, like the widget does.

  python3 scripts/send.py <session-id-or-prefix> "message"
  python3 scripts/send.py --list

Uses the socket path the hook recorded in ~/.easy-agents/sessions/<id>.json. Prints what
the socket answered, which helps when checking the message format on a new Claude Code
version. The format is the stream-json user message Claude Code documents for its inbox,
and must match MessageSender.wireLine in Sources/QueueCore/Messaging.swift.
"""
import glob
import json
import os
import socket
import sys

HOME = os.path.expanduser(os.environ.get("EASY_AGENTS_HOME", "~/.easy-agents"))


def wire_line(text):
    body = {"type": "user", "message": {"role": "user", "content": text}}
    return json.dumps(body, sort_keys=True, ensure_ascii=False) + "\n"


def sessions():
    for path in sorted(glob.glob(os.path.join(HOME, "sessions", "*.json"))):
        try:
            with open(path, encoding="utf-8") as fh:
                yield json.load(fh)
        except (OSError, ValueError):
            continue


def main():
    args = sys.argv[1:]
    if not args or args[0] == "--list":
        for s in sessions():
            if s.get("socket"):
                print("%s  %-8s  %s" % (s["session_id"][:8], s.get("state"), (s.get("first_prompt") or "")[:60]))
        return
    if len(args) < 2:
        sys.exit(__doc__)
    prefix, text = args[0], " ".join(args[1:])
    matches = [s for s in sessions() if s.get("session_id", "").startswith(prefix) and s.get("socket")]
    if len(matches) != 1:
        sys.exit("%d sessions with a socket match '%s'. Use --list." % (len(matches), prefix))
    path = matches[0]["socket"]
    if path.startswith("uds:"):
        path = path[4:]
    client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    client.settimeout(3)
    try:
        client.connect(path)
    except OSError as exc:
        sys.exit("Could not connect to %s: %s" % (path, exc))
    client.sendall(wire_line(text).encode("utf-8"))
    try:
        reply = client.recv(4096).decode("utf-8", "replace").strip()
    except socket.timeout:
        reply = "(no answer within 3 s)"
    client.close()
    print("sent to %s" % path)
    print("socket answered: %s" % (reply or "(nothing)"))


if __name__ == "__main__":
    main()
