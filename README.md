<div align="center">

<img src="docs/assets/meu-querido.svg" width="200" alt="Meu querido, the EasyAgents mascot: a kind little robot in a hard hat, holding a hammer and a roll of tape">

# EasyAgents

**Mission control for your Claude Code sessions, in the macOS menu bar.**

See which sessions are waiting on you, which are done and what the others are doing right now, across every repository, terminal and Claude Desktop. Answer them, approve them, watch your plan limits, even from your iPhone. Looked after by *Meu querido*, a kind little robot who is ready for anything.

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000?logo=apple)](#requirements)
[![Swift 5.9](https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white)](Package.swift)
[![Version](https://img.shields.io/badge/version-1.2.0-6f9bf5)](CHANGELOG.md)
[![License: MIT](https://img.shields.io/badge/license-MIT-3fb27f)](LICENSE)
[![iPhone companion: beta](https://img.shields.io/badge/iPhone-beta-f6b938)](#iphone-companion-beta)

[**Website**](https://ujorgeleite.github.io/easy-agents/) · [Quick start](#quick-start) · [How it works](#how-it-works) · [iPhone](#iphone-companion-beta) · [Privacy](#privacy-and-security) · [Contributing](CONTRIBUTING.md)

Made by [Jorge Leite](https://jorgeleite.dev) · [jorgeleite.dev](https://jorgeleite.dev)

</div>

---

## Why

Running several Claude Code sessions in parallel works well until you lose track of them. One is asking a question in a terminal tab, another is waiting for a permission in Claude Desktop, a third finished ten minutes ago and nobody noticed, and meanwhile the 5-hour limit is running out.

EasyAgents puts **every** session in one place, the menu bar, shows live progress on each one, and taps you on the shoulder as soon as something needs you. You stop opening chats just to check on them.

## Highlights

- **One queue for everything.** Terminal, Claude Desktop (Code tab) and background sessions, grouped into *Waiting on you*, *Working*, *Ready* and *Open*.
- **Live cards.** What Claude is doing now (*Running `npm test` · 42 s*), a step trail through its task list, the last sentence it wrote, time, actions, files and context used.
- **Act without switching windows.** Answer a question, send the next prompt, leave a note for a working session, or allow and deny permissions right from the card.
- **Plan usage that looks ahead.** 5-hour and weekly limits, when they reset, and where your pace leads: *"at this pace it reaches 100% at 13:55, 45 min before it resets"*. Alerts at 80% and 95%.
- **Your iPhone as a control panel** (beta). Pair with a QR code, then follow the queue, read the steps, reply and approve with Face ID from anywhere in the house.
- **Meu querido.** The mascot shows the state of the queue at a glance: calm and blinking, hammer up when someone needs you, hammering while sessions work, happy when one finishes.
- **Local first.** No account, no telemetry. The only network request is the optional plan usage check, and the iPhone bridge stays off until you turn it on.
- **English and Brazilian Portuguese.**

## Meet Meu querido

<div align="center">
<img src="docs/assets/moods.svg" width="720" alt="Meu querido calm, alert with the hammer up, hammering, and happy">
</div>

*Meu querido* ("my dear" in Portuguese) is a kind little robot in a hard hat, with a hammer in one hand and a roll of electrical tape in the other: ready for any challenge. He sits at the top of the panel, pops up in the notifications, and his head is the app icon. He smiles, blinks now and then, and never interrupts you for nothing.

| Mood | When |
|---|---|
| Calm, blinking | Nothing needs you |
| Hammer up, orange "!" | A session is waiting on you |
| Hammering | Sessions are working |
| Happy, with sparkles | A session just finished |

## Quick start

```bash
git clone https://github.com/ujorgeleite/easy-agents.git
cd easy-agents
make install
```

That installs the Claude Code hooks and status line (backing up `~/.claude/settings.json` first), builds the app into `/Applications` (or `~/Applications` if that is not writable) and starts it. Look for Meu querido's hard hat in the menu bar. To start it at login:

```bash
make autostart
```

Sessions that were already open show up after their next turn. The first time *Open* opens a Terminal window, macOS asks whether EasyAgents may control Terminal.

## Requirements

- macOS 14 (Sonoma) or later
- Xcode, or the Command Line Tools (`xcode-select --install`)
- Claude Code 2.1.257 or later (the queue itself works from 2.1.139)
- Python 3 (`/usr/bin/python3` comes with the Command Line Tools)
- Plan usage needs a Pro or Max plan
- iPhone companion: iOS 17+, Xcode with an Apple ID, the iPhone on the same network as the Mac

## Using it

- **Click the menu bar icon** to open the queue. A click outside or `Esc` closes it.
- **Click a count** at the top (*Waiting*, *Working*, *Ready*) to show only that group. Click it again to see everything.
- **Click a card** or its **Open** button to go to the session:

  | Session | What *Open* does |
  |---|---|
  | Claude Desktop | Opens that exact session in Desktop |
  | Terminal, still open | Brings the terminal app forward |
  | Background (`claude --bg`) | Opens Terminal with `claude attach <id>` |
  | Closed | Opens Terminal with `claude --resume <id>` |

- **Type in a card and press Return** to message the session. The field clears as soon as you send.

  | Session | Your message becomes |
  |---|---|
  | Asking you a question | The answer, starting the next turn |
  | Ready | The next prompt |
  | Working | A note Claude reads between tool calls, without stopping |
  | Closed or in the background | `claude --bg --resume <id> "<message>"` |

  Live sessions are reached through Claude Code's own cross-session inbox. A message cannot approve a permission, and slash commands do not run.

- **Remove from queue** hides a session until it does something new.
- The queue **pops up by itself** when a session starts waiting on you or finishes, and when usage crosses 80% or 95%. It hides after a few seconds. Both the queue and the pop-ups always show on your main display (System Settings › Displays) and move with it when that changes.

### Allow or deny from the widget

Off by default (gear menu › *Allow or deny permissions from the widget*). When it is on, the `PermissionRequest` hook waits up to 55 seconds for your answer, and waiting cards show **Allow** and **Deny** with a countdown. Answering in the session itself still works.

Why it is off by default: in Claude Desktop the session's own prompt and the widget race, and the first answer wins. In a terminal, Claude Code may wait for the hook before showing its own prompt, so an unanswered widget can delay the prompt by up to 55 seconds. Try it on your setup first.

### Settings

| Setting (gear menu) | Default |
|---|---|
| Language: English or Português (Brasil) | your system language |
| Steps in cards: step trail, checklist, now and next, or progress bar | step trail |
| Show usage in the menu bar | on |
| Fetch plan usage from Anthropic | on |
| Allow or deny permissions from the widget | off |
| Pair iPhone… | off until you turn it on |

## iPhone companion (beta)

Turn your iPhone into a control panel for the agents running on your Mac: the queue with its filters, each session's steps and last words, replies, and permission approvals with Face ID.

**Install it** (it is not on the App Store yet, so you build it with your own Apple ID):

1. Connect the iPhone to the Mac, unlock it, and turn on **Settings › Privacy & Security › Developer Mode**.
2. Find your team id in Xcode › Settings › Accounts (a free Apple ID works; the app then lasts 7 days).
3. Run:

   ```bash
   make ios-device TEAM=<your team id>
   ```

4. The first time, on the iPhone: **Settings › General › VPN & Device Management** › your Apple ID › **Trust**.

**Pair it:** on the Mac, gear menu › **Pair iPhone…** shows a QR code. Scan it with the app (or the iPhone Camera) and allow local network access when asked.

How it works: the Mac stays the hub. The iPhone never talks to Claude: it reads the state the Mac app already has and asks the Mac to deliver a message or answer a permission. It runs over your local network only, on port 47823. The key from the QR code never travels again: every request is signed with it and can't be replayed. When the Mac's address changes, the iPhone finds it again over Bonjour. See [SECURITY.md](SECURITY.md) for the details and current limits.

## How it works

```mermaid
flowchart LR
    S["Claude Code sessions<br/>terminal · Desktop · background"] -- hooks --> H["~/.easy-agents<br/>state, tool, tasks, turn"]
    S -- status line --> U["usage.json<br/>plan limits, context"]
    A["claude agents --json"] --> M
    API["Anthropic usage endpoint<br/>(optional)"] --> U
    H --> M(("EasyAgents<br/>menu bar"))
    U --> M
    M -- "inbox socket: your message" --> S
    M <-- "local network, paired key" --> P["iPhone companion"]
```

1. **Claude Code hooks.** `scripts/hook.py` runs on 15 hook events (session start and end, each prompt, each tool call, permission requests, notifications, tasks, subagents, compaction, stop) and keeps each session's state in `~/.easy-agents/`. Hooks run the same way in the terminal and in Claude Desktop's Code tab. This is what tells "finished" apart from "ended with a question", what Claude is doing now, and where a session came from. Claude Desktop's task list (its `update_plan` tool) is read too.
2. **The status line.** `scripts/statusline.py` receives the plan limits and the context used after each answer. If you already had a status line, it keeps running: ours runs yours and prints its output.
3. **Plan usage from Anthropic.** Claude Desktop does not run the status line, so every 3 minutes the app asks the endpoint behind Claude Code's `/usage`, with the sign-in Claude Code keeps in the Keychain. When that sign-in has expired, it runs `claude -p /usage` once, which has Claude Code renew it without calling a model. Optional.
4. **`claude agents --json --all`.** The live list of sessions, background state and open permission prompts, polled every 4 s while a session works and every 15 s otherwise.
5. **The app** merges everything, classifies each session, reads the end of working transcripts for Claude's last sentence, and refreshes the panel every 2 s.

How the data was validated is in [docs/phase-0-findings.md](docs/phase-0-findings.md).

## Commands

| Command | What it does |
|---|---|
| `make install` | Install the hooks, the status line and the app, then start it |
| `make update` | `git pull` and reinstall |
| `make uninstall` | Remove the app, the hooks, the status line and the login item (keeps `~/.easy-agents`) |
| `make run` / `stop` / `restart` | Start, quit or restart the installed app |
| `make autostart` / `no-autostart` | Start, or stop starting, at login |
| `make hooks` / `unhooks` | Install or remove only the hooks and the status line |
| `make status` / `events` | The queue with the reason for each decision / the last raw hook events |
| `make doctor` | Check that everything is set up and receiving data, and say what to fix |
| `make send TO=<id> MSG="…"` | Message a session from the terminal, like the widget does |
| `make ios-sim` / `ios-device TEAM=…` | Build the iPhone app for the simulator / install it on your iPhone |
| `make dev` / `test` / `app` / `icons` / `clean` | Development: run from `.build`, unit tests, package, render icons, clean |

Run `make` alone to list them.

### Configuration

| Variable | Default | Use |
|---|---|---|
| `INSTALL_DIR` | `/Applications` (`~/Applications` if not writable) | Where `make install` puts the app |
| `EASY_AGENTS_HOME` | `~/.easy-agents` | Where the hooks write and the app reads |
| `EASY_AGENTS_CLAUDE` | first of `~/.local/bin/claude`, `/opt/homebrew/bin/claude`, … | Path to the `claude` binary |

## Privacy and security

- **Network:** the only request is the optional plan usage check to `api.anthropic.com`, every 3 minutes. Turn it off in the gear menu. No telemetry, no account.
- **Credentials:** for that check the app reads Claude Code's access token from the Keychain through `/usr/bin/security`, the same tool Claude Code uses. It is sent only to Anthropic in that request, and never logged, stored or shown. With the setting off, no credentials are read.
- **What is stored** in `~/.easy-agents/`, per session: its state, folder and origin, the first 300 characters of your last prompt, the last 1,200 characters of Claude's last answer, the current tool with a short detail, its task list, and the path of its inbox socket.
- **Hooks** read only a fixed list of environment variables (entry point, app bundle id, terminal name, inbox socket path), never tokens or keys.
- **iPhone bridge:** off until you turn it on, answers local network addresses only, and every request is signed with the 256-bit key from the QR code (the key itself never travels, and requests can't be replayed). The channel is signed but not yet encrypted, so someone on your network could read the queue. Details in [SECURITY.md](SECURITY.md).
- **Delete everything:** `make uninstall && rm -rf ~/.easy-agents`.

## Limitations

- **Only sessions that run on your Mac.** Cloud sessions do not run the local hooks and are not listed by `claude agents`.
- **Undocumented pieces.** Opening a Desktop session (`claude://resume`), the inbox message format and the plan usage endpoint are not public APIs. An update can change them; EasyAgents falls back gracefully and `make doctor` and `make send` show what is going on.
- **iPhone, beta.** Local network only, no push or Live Activity yet, and the channel is signed but not encrypted.

## Troubleshooting

| Symptom | What to do |
|---|---|
| Something is missing or looks stale | Run `make doctor` first |
| A session says "No hook data" | It was opened before the hooks were installed; it fills in after its next turn |
| No numbers on the usage card | The card says why. `/Applications/EasyAgents.app/Contents/MacOS/EasyAgents --fetch-usage` asks once and prints the answer |
| No message field on a live session | It has not reported its inbox yet (next hook event), or it waits on a permission, which a message cannot answer |
| "Not sent: …" under the message field | `make send TO=<id>` shows what the session's socket answers; open an issue with it |
| *Open* brings Claude Desktop forward but not the session | The `claude://resume` link changed in a Desktop update; open an issue |
| The iPhone says it cannot reach the Mac | Same Wi-Fi? *Pair iPhone…* on, with a green dot? Local network allowed for EasyAgents on the iPhone? It looks for the Mac over Bonjour by itself; if the Mac was renamed, scan the QR again |
| A session is in the wrong group | Run `make status` and `make events` and open an issue with the output |

## Roadmap

- [x] One queue for terminal, Desktop and background sessions, with live cards
- [x] Message a session and allow or deny permissions from the card
- [x] Plan usage with pace and alerts, also for Claude Desktop
- [x] Step trail and three other looks for Claude's task list
- [x] Count tiles that filter the queue
- [x] Meu querido, the mascot and app icon
- [x] iPhone companion: pairing, queue, replies, Face ID approvals (beta)
- [ ] Open the panel on hover and with a global shortcut (⌃⌥A)
- [ ] Notifications with Allow / Deny / Reply actions, and a desktop widget
- [ ] Encrypted iPhone channel (today it is signed), push notifications and Live Activities
- [ ] Sessions running in the cloud

Ideas and designs for what is next are welcome in [issues](https://github.com/ujorgeleite/easy-agents/issues).

## Contributing

Contributions are welcome: bug reports with `make doctor` output, classification fixes with a test from a real event, translations, and Meu querido fan art. Read [CONTRIBUTING.md](CONTRIBUTING.md) to get set up.

```
Sources/QueueCore/      models, classification, data sources, usage, messaging, local HTTP (unit tested)
Sources/EasyAgents/     the menu bar app, the iPhone bridge, Meu querido and the translations
ios/                    the iPhone companion app
Tests/QueueCoreTests/   tests built from real session data
scripts/                hook, status line, installer, doctor, status, send, icon renderer
docs/                   the website, images and findings
```

## Author

EasyAgents is made by **Jorge Leite**. More projects, writing and contact at **[jorgeleite.dev](https://jorgeleite.dev)**.

## License

[MIT](LICENSE). Meu querido is part of the project and shares its license.

EasyAgents is an independent project. It is not affiliated with, or endorsed by, Anthropic. Claude and Claude Code are trademarks of Anthropic.
