# Security

EasyAgents runs on your Mac, next to your Claude Code sessions, so it is careful about what it reads, stores and exposes.

## What it touches

| Piece | What it does |
|---|---|
| Hooks (`scripts/hook.py`) | Write each session's state to `~/.easy-agents/`. Read a fixed list of environment variables, never tokens or keys. |
| Plan usage | Reads Claude Code's own access token from the Keychain (via `/usr/bin/security`) only to ask `api.anthropic.com` for your usage. The token is never logged, stored or shown. Turn it off in the gear menu. |
| Messages to sessions | Go through Claude Code's local inbox socket. A message cannot approve a permission and slash commands do not run. |
| Allow or deny from the widget | Off by default. The `PermissionRequest` hook waits for your answer for up to 55 s. |
| iPhone bridge (beta) | Off until you turn it on. A small HTTP server on port 47823, announced over Bonjour, that answers local network addresses only (private, link-local and loopback). The pairing key (256 random bits, in `~/.easy-agents/phone.json`, readable by you only) goes to the phone once, in the QR code. After that every request is signed with it (HMAC-SHA256 over the method, path, time, a one-time nonce and the body), so the key never travels and a captured request cannot be replayed. Requests are size- and time-limited, and "New key" cuts off the phone that had the old one. |

## Known limits of the iPhone bridge

- The channel is signed, not encrypted: someone on the same network who watches traffic can read the queue (session names, steps, Claude's last sentence), but cannot send messages, approve permissions or replay requests. Show the QR code only to your own phone, and press "New key" if someone else may have seen it. Encrypting the channel is on the roadmap.
- Allowing a permission from the phone asks for Face ID on the phone, and also needs "Allow or deny permissions from the widget" on the Mac, and the prompt still open there.
- A pairing link opened from outside the app (the Camera, a message) always asks before pairing, and only points at a local network address.

## Reporting a vulnerability

Please do not open a public issue. Use GitHub's private vulnerability reporting on this repository (Security › Report a vulnerability), with the steps to reproduce. You will get an answer within a week.
