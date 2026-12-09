# EasyAgents

**A macOS menu bar queue for your Claude Code sessions.**
See which sessions are waiting on you, which are done and which are still working, across every repository, the terminal and Claude Desktop. Everything stays on your Mac.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange)
![Version 1.0.0](https://img.shields.io/badge/version-1.0.0-blue)

---

## Why

Running several Claude Code sessions in parallel works well until you lose track of them. One is asking a question in a terminal tab, another is waiting for a permission in Claude Desktop, a third finished ten minutes ago and nobody noticed.

`claude agents` shows background sessions in one terminal. EasyAgents puts **every** session in one place, the menu bar, including the ones open in Claude Desktop and in other terminals, and pops up as soon as something needs you.

## Features

- **Menu bar icon** with the number of sessions waiting on you.
- **Queue panel** in the top-right corner of the screen, as a column of widgets:

  | Widget | What is in it |
  |---|---|
  | **Esperando você** (waiting on you) | A permission prompt is open, or the last answer ends with a question. Shows the question. |
  | **Pronto** (ready) | The turn finished and nothing is being asked. Shows the summary. |
  | **Em andamento** (working) | Claude is working right now. Shows your last prompt. |
  | **Em aberto** (open) | Stopped mid-turn, failed, or waiting for more than 7 days. |

- **Pops up by itself** when a session starts waiting on you or finishes, then hides after a few seconds. The session stays in the queue.
- **Abrir** (open) takes you to the session:

  | Session | What "Abrir" does |
  |---|---|
  | Claude Desktop | Opens that exact session in Desktop |
  | Terminal, still open | Brings the terminal app forward |
  | Background (`claude --bg`) | Opens a Terminal window with `claude attach <id>` |
  | Closed | Opens a Terminal window with `claude --resume <id>` |

- **Tirar da fila** (remove from queue) hides a session until it does something new, such as asking another question.
- **Groups clones and worktrees** by repository name.
- **Local only.** No account, no network, no telemetry.

> The interface is in Portuguese (pt-BR) for now.

## How it works

```
 Claude Code sessions                       ~/.fila/sessions/<id>.json
 (terminal, Claude Desktop, background) ──hooks──▶  state, last message, origin  ─┐
                                                                                   ├──▶ EasyAgents
 claude agents --json --all  ──────────────────────────────────────────────────────┘    (menu bar)
 which sessions are alive, background state, open permission prompts
```

1. **Claude Code hooks.** A small Python script (`probe/fila_hook.py`) runs in the background on `SessionStart`, `UserPromptSubmit`, `PermissionRequest`, `PostToolUse`, `Notification`, `Stop`, `StopFailure` and `SessionEnd`, and writes each session's state to `~/.fila/`. Hooks run the same way in the terminal and in the Code tab of Claude Desktop. This is what tells "finished" apart from "ended with a question", and where a session came from.
2. **`claude agents --json --all`.** The live list of sessions, the state of background sessions and open permission prompts. Polled every 4 s while a session is working and every 15 s otherwise.
3. **The app** merges both, classifies each session and keeps the panel up to date.

How the data was validated is in [docs/phase-0-findings.md](docs/phase-0-findings.md).

## Requirements

- macOS 14 (Sonoma) or later
- Xcode, or the Command Line Tools (`xcode-select --install`)
- Claude Code 2.1.139 or later (for `claude agents`)
- Python 3 (`/usr/bin/python3` comes with the Command Line Tools)

## Installation

```bash
git clone https://github.com/ujorgeleite/easy-agents.git
cd easy-agents
make install
```

`make install`:

1. installs the hooks in `~/.claude/settings.json`, after writing a backup next to it;
2. builds the app and installs `EasyAgents.app` in `~/Applications`;
3. starts it. Look for the stack icon in the menu bar.

To start EasyAgents when you log in:

```bash
make autostart
```

**Good to know**

- Sessions that were already open before the install show up after their next turn.
- The first time "Abrir" opens a Terminal window, macOS asks whether EasyAgents may control Terminal.

## Usage

- **Click the menu bar icon** to open or close the queue. A click outside or `Esc` closes it.
- **Click a session**, or its **Abrir** button, to go to it.
- **Tirar da fila** to hide a session you already handled.
- **↻** refreshes now, **⏻** quits.

To see what the app sees, from the terminal:

```bash
make status    # the queue, with the reason for each decision
make events    # the last 30 raw hook events
```

## Commands

| Command | What it does |
|---|---|
| `make install` | Install the hooks and the app, then start it |
| `make update` | `git pull` and reinstall |
| `make uninstall` | Remove the app, the hooks and the login item (keeps `~/.fila`) |
| `make run` / `make stop` / `make restart` | Start, quit or restart the installed app |
| `make autostart` / `make no-autostart` | Start, or stop starting, at login |
| `make hooks` / `make unhooks` | Install or remove only the hooks |
| `make status` / `make events` | Inspect the queue and the hook events in the terminal |
| `make dev` | Build and run from `.build`, for development |
| `make test` | Run the unit tests |
| `make app` | Package `dist/EasyAgents.app` without installing it |
| `make clean` | Remove build output |

Run `make` alone to list them.

## Configuration

| Variable | Default | Use |
|---|---|---|
| `INSTALL_DIR` | `~/Applications` | Where `make install` puts the app, e.g. `make install INSTALL_DIR=/Applications` |
| `FILA_HOME` | `~/.fila` | Where the hooks write and the app reads |
| `EASY_AGENTS_CLAUDE` | first found of `~/.local/bin/claude`, `/opt/homebrew/bin/claude`, … | Path to the `claude` binary, if it lives somewhere else |

## Privacy

- Nothing leaves your Mac. EasyAgents makes no network requests.
- `~/.fila/` keeps, per session: its state, its folder, where it was started, the first 300 characters of your last prompt and the last 1,200 characters of Claude's last answer.
- The hook reads only a fixed list of environment variables (entry point, app bundle id, terminal name). It never reads tokens or keys.
- Delete everything with `make uninstall && rm -rf ~/.fila`.

## Troubleshooting

| Symptom | What to do |
|---|---|
| A session says "sem dados do hook" | It was opened before the hooks were installed. It fills in after its next turn. |
| An orange error at the bottom of the panel | `claude agents --json --all` failed. Check `claude --version` (2.1.139+), or set `EASY_AGENTS_CLAUDE`. |
| "Abrir" brings Claude Desktop forward but not the session | It uses `claude://resume?session=<id>`, an undocumented Desktop link. If a Desktop update changes it, EasyAgents falls back to bringing Desktop forward. |
| A session is in the wrong group | Run `make status` and `make events`, and open an issue with the output. |

## Uninstall

```bash
make uninstall     # app, hooks and login item
rm -rf ~/.fila     # collected data
```

## Roadmap

- [x] Validate the data: Desktop and terminal, ready vs waiting, permissions
- [x] Menu bar app with the queue, "Abrir" and "Tirar da fila"
- [x] Pop-up when a session starts waiting on you or finishes
- [x] Panel in the top-right corner, as macOS-style widgets
- [ ] Open the panel on hover and with a global shortcut (⌃⌥A)
- [ ] Quick reply and approve from the panel
- [ ] English interface

## Development

```bash
make dev     # build and run from .build
make test    # unit tests (needs Xcode)
```

```
Sources/QueueCore/      models, classification, data sources (Foundation only, unit tested)
Sources/EasyAgents/     the menu bar app (AppKit + SwiftUI)
Tests/QueueCoreTests/   classification tests, built from real session data
probe/                  the hook, its installer and the command-line status tool
packaging/              Info.plist and the login item template
docs/                   findings and decisions
```

## Disclaimer

EasyAgents is an independent project. It is not affiliated with, or endorsed by, Anthropic. Claude and Claude Code are trademarks of Anthropic.
