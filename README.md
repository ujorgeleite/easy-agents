# EasyAgents

**A macOS menu bar queue for your Claude Code sessions.**
See which sessions are waiting on you, which are done and what the others are doing right now, across every repository, the terminal and Claude Desktop. Answer them, keep an eye on your plan limits, and never open a chat just to check on it. Everything stays on your Mac.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange)
![Version 1.1.0](https://img.shields.io/badge/version-1.1.0-blue)

---

## Why

Running several Claude Code sessions in parallel works well until you lose track of them. One is asking a question in a terminal tab, another is waiting for a permission in Claude Desktop, a third finished ten minutes ago and nobody noticed, and meanwhile the 5-hour limit is running out.

`claude agents` shows background sessions in one terminal. EasyAgents puts **every** session in one place, the menu bar, including the ones open in Claude Desktop and in other terminals, shows live progress on each card, and pops up as soon as something needs you.

## Features

- **Menu bar icon** with the number of sessions waiting on you and, if you want, the 5-hour usage: `2 · 72%`.
- **Queue panel** in the top-right corner of the screen, as a column of macOS-style widgets:

  | Widget | What is in it |
  |---|---|
  | **Plan usage** | 5-hour and weekly limits, when they reset, and where your pace leads: *"At the pace of the last 30 min, it reaches 100% at 13:55, 45 min before it resets."* |
  | **Waiting on you** | A permission prompt is open (with the exact command), or the last answer ends with a question (with the question). |
  | **Ready** | The turn finished and nothing is being asked. Shows the summary, how long it took, files changed and lines added/removed. |
  | **Working** | Claude is working right now. See below. |
  | **Open** | Stopped mid-turn, failed, or waiting for more than 7 days. |

- **Live cards** for working sessions, so you do not have to open the chat:
  - what Claude is doing now and for how long: *Running `npm test` · 42 s*, *Editing `serve.ts`*, *Thinking*;
  - progress through Claude's task list: *5 of 8 tasks · Writing the tests*;
  - the last sentence Claude wrote;
  - turn time, actions, files edited, subagents and context used;
  - a warning when a session goes quiet: *No activity for 4 min*.
- **Message a session from its card.** Answer a question, send the next prompt, or leave a note for a session that is working (Claude reads it between steps). Closed sessions continue in the background.
- **Allow or deny permissions from the widget** (optional, off by default). See [Allow or deny from the widget](#allow-or-deny-from-the-widget).
- **Pops up by itself** when a session starts waiting on you or finishes, and when usage crosses 80% or 95%. It hides after a few seconds and the session stays in the queue.
- **Open** takes you to the session:

  | Session | What "Open" does |
  |---|---|
  | Claude Desktop | Opens that exact session in Desktop |
  | Terminal, still open | Brings the terminal app forward |
  | Background (`claude --bg`) | Opens a Terminal window with `claude attach <id>` |
  | Closed | Opens a Terminal window with `claude --resume <id>` |

- **Remove from queue** hides a session until it does something new, such as asking another question.
- **Groups clones and worktrees** by repository name.
- **English and Brazilian Portuguese.** Pick the language in the gear menu; it starts in your system language.
- **Local only.** No account, no network, no telemetry.

## How it works

```
 Claude Code sessions ──hooks──────▶ ~/.easy-agents/sessions/<id>.json ──┐
 (terminal, Desktop,                 state, current tool, tasks, turn     │
  background)                                                            │
                     ──status line──▶ ~/.easy-agents/usage.json          ├──▶ EasyAgents
                                      ~/.easy-agents/status/<id>.json    │    (menu bar)
                                      plan limits, context used          │        │
 claude agents --json --all ─────────────────────────────────────────────┘        │
 live sessions, background state, open permission prompts                        │
                                                                                  │
 session transcript (last lines) ◀── read: Claude's last sentence ────────────────┤
 session inbox socket            ◀── write: your message ─────────────────────────┘
```

1. **Claude Code hooks.** `scripts/hook.py` runs on 15 hook events (session start and end, each prompt, each tool call, permission requests, notifications, tasks, subagents, compaction, stop) and keeps each session's state in `~/.easy-agents/`. Hooks run the same way in the terminal and in the Code tab of Claude Desktop. This is what tells "finished" apart from "ended with a question", what Claude is doing now, and where a session came from.
2. **The status line.** `scripts/statusline.py` receives the plan limits (`rate_limits`) and the context used, which Claude Code sends to the status line after each answer. If you already had a status line, it keeps running and showing the same thing: ours runs yours and prints its output. Claude Desktop (the Code tab) does not run the status line, so:
3. **Plan usage from Anthropic.** Every 3 minutes the app asks `api.anthropic.com/api/oauth/usage`, the endpoint behind Claude Code's `/usage`, with the sign-in Claude Code keeps in the Keychain (`Claude Code-credentials`). Desktop sessions do not renew that sign-in, so when it has expired the app runs `claude -p /usage` once: a local command that has Claude Code renew it, with no model call, no hooks and no saved session. The answer goes to `usage.json` in the status line's format. Turn it off in the gear menu.
4. **`claude agents --json --all`.** The live list of sessions, the state of background sessions and open permission prompts. Polled every 4 s while a session is working and every 15 s otherwise.
5. **The app** merges everything, classifies each session, reads the end of working sessions' transcripts for Claude's last sentence, and keeps the panel up to date every 2 s.

How the data was validated is in [docs/phase-0-findings.md](docs/phase-0-findings.md).

## Requirements

- macOS 14 (Sonoma) or later
- Xcode, or the Command Line Tools (`xcode-select --install`)
- Claude Code 2.1.257 or later (messaging sessions and resuming them in the background; the queue itself works from 2.1.139)
- Python 3 (`/usr/bin/python3` comes with the Command Line Tools)
- Plan usage needs a Pro or Max plan: Claude Code only reports the limits for those.

## Installation

```bash
git clone https://github.com/ujorgeleite/easy-agents.git
cd easy-agents
make install
```

`make install`:

1. installs the hooks and the status line in `~/.claude/settings.json`, after writing a backup next to it;
2. builds the app and installs `EasyAgents.app` in `~/Applications`;
3. starts it. Look for the stack icon in the menu bar.

To start EasyAgents when you log in:

```bash
make autostart
```

**Good to know**

- Sessions that were already open before the install show up after their next turn.
- Plan usage shows up after the next answer in any session.
- The first time "Open" opens a Terminal window, macOS asks whether EasyAgents may control Terminal.
- Updating from 1.0? `make install` moves your data from `~/.fila` to `~/.easy-agents` and replaces the old hooks. Sessions that were open during the update keep calling the old hook path, so `~/.fila` becomes a link to `~/.easy-agents` and they keep reporting until you close them.

## Usage

- **Click the menu bar icon** to open or close the queue. A click outside or `Esc` closes it.
- **Click a card**, or its **Open** button, to go to the session.
- **Type in a card's field and press Return** to send a message to that session.
- **Remove from queue** hides a session you already handled.
- **↻** refreshes now. The **gear** has the settings and Quit.

### Messaging a session

| Session | What happens to your message |
|---|---|
| Asking you a question | It is the answer, and starts the next turn. |
| Ready | It is the next prompt. |
| Working | Claude reads it between tool calls, without stopping the turn. |
| Closed or in the background | `claude --bg --resume <id> "<message>"` continues the conversation in the background. |

Live sessions are reached through Claude Code's own cross-session messaging: each session has a local inbox socket. Claude is told the message came from another session and was not typed in it, so **a message cannot approve a permission** and **slash commands do not run**. Sessions in bypass-permissions mode hold such messages instead of reading them. A session reports its inbox after its next hook event, so the field shows up on its card from then on.

### Allow or deny from the widget

Off by default. Turn it on in the gear menu ("Allow or deny permissions from the widget").

When it is on, the `PermissionRequest` hook waits up to 55 seconds for your answer from the widget, and a waiting card shows **Allow** and **Deny** with a countdown. Answering in the session itself still works; the hook stops waiting as soon as the session moves on.

Why it is off by default: in Claude Desktop the session's own prompt and the widget race, and the first answer wins. In a terminal session, Claude Code may wait for the hook before it shows its own prompt, so if you do not answer in the widget the prompt can appear up to 55 seconds late. Try it on your setup before you rely on it.

### Settings

The gear menu in the panel:

| Setting | Default |
|---|---|
| Language: English or Português (Brasil) | your system language |
| Steps in cards: step trail, checklist, now and next, or progress bar | step trail |
| Show usage in the menu bar | on |
| Fetch plan usage from Anthropic | on |
| Allow or deny permissions from the widget | off |

### From the terminal

```bash
make status     # the queue, with the reason for each decision
make events     # the last 30 raw hook events
make doctor     # checks the hooks, the status line and the data, and says what to fix
make send       # lists the sessions you can message
make send TO=a1b2 MSG="run the tests again"
```

## Commands

| Command | What it does |
|---|---|
| `make install` | Install the hooks, the status line and the app, then start it |
| `make update` | `git pull` and reinstall |
| `make uninstall` | Remove the app, the hooks, the status line and the login item (keeps `~/.easy-agents`) |
| `make run` / `make stop` / `make restart` | Start, quit or restart the installed app |
| `make autostart` / `make no-autostart` | Start, or stop starting, at login |
| `make hooks` / `make unhooks` | Install or remove only the hooks and the status line |
| `make status` / `make events` | Inspect the queue and the hook events in the terminal |
| `make doctor` | Check that everything is set up and receiving data |
| `make send` | Message a session from the terminal, like the widget does |
| `make dev` | Build and run from `.build`, for development |
| `make test` | Run the unit tests |
| `make app` | Package `dist/EasyAgents.app` without installing it |
| `make clean` | Remove build output |

Run `make` alone to list them.

## Configuration

| Variable | Default | Use |
|---|---|---|
| `INSTALL_DIR` | `~/Applications` | Where `make install` puts the app, e.g. `make install INSTALL_DIR=/Applications` |
| `EASY_AGENTS_HOME` | `~/.easy-agents` | Where the hooks write and the app reads |
| `EASY_AGENTS_CLAUDE` | first found of `~/.local/bin/claude`, `/opt/homebrew/bin/claude`, … | Path to the `claude` binary, if it lives somewhere else |

## Privacy

- EasyAgents makes one network request: every 3 minutes it asks Anthropic (`api.anthropic.com`) for your plan usage. Nothing else leaves your Mac. Turn it off with "Fetch plan usage from Anthropic" in the gear menu.
- `~/.easy-agents/` keeps, per session: its state, its folder, where it was started, the first 300 characters of your last prompt, the last 1,200 characters of Claude's last answer, the tool it is using with a short detail (a command or a file name), its task list, and the path of its inbox socket.
- For that request the app reads the access token Claude Code keeps in the Keychain, through `/usr/bin/security`, the same tool Claude Code uses. The token is only sent to Anthropic in that request: it is never logged, stored or shown. With the setting off, plan usage comes only from the status line, and no credentials are read.
- The hook reads only a fixed list of environment variables (entry point, app bundle id, terminal name, inbox socket path). It never reads tokens or keys.
- The app reads the last lines of a working session's transcript to show Claude's last sentence. It does not store them.
- Delete everything with `make uninstall && rm -rf ~/.easy-agents`.

## Limitations

- **Only sessions that run on your Mac.** Claude Code sessions that run in the cloud (for example, a cloud session opened from the Claude app) do not run the local hooks and are not listed by `claude agents`, so they do not show up.
- **Undocumented pieces.** Opening a Desktop session uses `claude://resume?session=<id>`, and the inbox message format is the one Claude Code documents in its own help text. A Claude Code or Desktop update can change either; EasyAgents falls back to bringing the app forward, and `make send` shows what the socket answers.
- **Plan usage uses an undocumented endpoint.** If Anthropic changes it, the card says it could not get the usage, and the status line (terminal sessions) still feeds it. The card says when the numbers were updated.

## Troubleshooting

| Symptom | What to do |
|---|---|
| Something is missing or looks stale | Run `make doctor` first. |
| A session says "No hook data" | It was opened before the hooks were installed. It fills in after its next turn. |
| No usage card numbers | The card says why. Run `~/Applications/EasyAgents.app/Contents/MacOS/EasyAgents --fetch-usage` to ask once and see the answer, and `make doctor`. Usage needs Claude Code signed in with a Pro or Max plan. |
| No message field on a live session | It has not reported its inbox yet (next hook event), or it is waiting on a permission, which a message cannot answer. |
| "Not sent: …" under the message field | Run `make send TO=<id>` to see what the session's socket answers, and open an issue with it. |
| An orange error at the bottom of the panel | `claude agents --json --all` failed. Check `claude --version`, or set `EASY_AGENTS_CLAUDE`. |
| "Open" brings Claude Desktop forward but not the session | The `claude://resume` link changed in a Desktop update. Open an issue. |
| A session is in the wrong group | Run `make status` and `make events`, and open an issue with the output. |

## Uninstall

```bash
make uninstall          # app, hooks, status line (yours is restored) and login item
rm -rf ~/.easy-agents   # collected data
```

## Roadmap

- [x] Validate the data: Desktop and terminal, ready vs waiting, permissions
- [x] Menu bar app with the queue, "Open" and "Remove from queue"
- [x] Pop-up when a session starts waiting on you or finishes
- [x] Panel in the top-right corner, as macOS-style widgets
- [x] Live progress on the cards
- [x] Message a session from its card
- [x] Plan usage card, with pace and alerts
- [x] Allow or deny permissions from the widget (opt-in)
- [x] English and Brazilian Portuguese
- [ ] Open the panel on hover and with a global shortcut (⌃⌥A)

## Development

```bash
make dev     # build and run from .build
make test    # unit tests (needs Xcode)
```

```
Sources/QueueCore/      models, classification, data sources, usage, messaging (Foundation only, unit tested)
Sources/EasyAgents/     the menu bar app (AppKit + SwiftUI) and its translations (L10n.swift)
Tests/QueueCoreTests/   classification and usage tests, built from real session data
scripts/                the hook, the status line, the installer, and the status, doctor and send tools
packaging/              Info.plist and the login item template
docs/                   findings and decisions
```

## Disclaimer

EasyAgents is an independent project. It is not affiliated with, or endorsed by, Anthropic. Claude and Claude Code are trademarks of Anthropic.
