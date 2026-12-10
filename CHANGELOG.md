# Changelog

## [1.2.0] - 2026-12-10

### Added

- **Meu querido**, the EasyAgents mascot: a kind little robot in a hard hat, with a hammer and a roll of tape. He sits at the top of the panel and in the pop-up, and shows the state of the queue: calm and blinking, hammer up when someone waits on you, hammering while sessions work, happy when one finishes. His head is the new app icon, and his hard hat the menu bar icon.
- **iPhone companion (beta).** Pair with a QR code (gear menu › Pair iPhone…) and follow the queue from the iPhone: count tiles that filter, the step trail, each session's steps and last words, replies, and permission approvals with Face ID. Local network only: every request is signed with the pairing key (HMAC-SHA256, one-time nonces), so the key never travels after pairing and requests can't be replayed. The iPhone finds the Mac again over Bonjour when its address changes. `make ios-device TEAM=<id>` installs it.
- The first widget shows how many sessions are waiting, working and ready, and each count is a filter: click to see only that group.
- `make icons` renders the app icons and the docs images from the SwiftUI drawing of the mascot.
- MIT license, contributing guide, security policy and a website on GitHub Pages.

### Changed

- `make install` puts the app in `/Applications`, like any other app (`~/Applications` if that is not writable), removes a copy left in the other folder, and refreshes the icon cache so the new icon shows.
- The queue and the pop-ups follow the main display when it changes (System Settings › Displays, a monitor plugged in or out, the lid closed), also while on screen.
- Meu querido only animates while you can see him, and stands still with Reduce Motion.
- The README was rewritten for the open-source release.
- Local HTTP parsing moved to `QueueCore`, with tests.

## [1.1.0] - 2026-12-10

### Added

- Live cards for working sessions: the tool Claude is using and for how long, progress through its task list, the last sentence it wrote, turn time, actions, files edited, subagents and context used, and a warning when a session goes quiet.
- Message a session from its card: answer a question, send the next prompt, or leave a note for a working session. Uses Claude Code's cross-session inbox; closed sessions continue with `claude --bg --resume`.
- Plan usage widget: 5-hour and weekly limits, reset times, and a projection from the pace of the last 30 minutes. Optional percentage in the menu bar (`2 · 72%`) and a pop-up at 80% and 95%.
- Plan usage also works in Claude Desktop, which does not run the status line: the app asks Anthropic for it every 3 minutes with Claude Code's own sign-in, and has Claude Code renew that sign-in (`claude -p /usage`) when it expires. On by default, "Fetch plan usage from Anthropic" in the gear menu. `EasyAgents --fetch-usage` asks once from the terminal.
- Claude's task list in a working card has four looks, picked under "Steps in cards" in the gear menu: a step trail (one dot per step, the default), a checklist (the step in progress and the next ones, finished steps folded into one line), now and next (a ring with the count), or the original progress bar.
- Task steps also show for Claude Desktop sessions: the hook reads the Code tab's task list (`update_plan`), and rebuilds it from the transcript for a session that started its list before the update.
- Allow or deny permission prompts from the widget, opt-in and off by default.
- English and Brazilian Portuguese, with a language picker in the new gear menu.
- Ready cards show how long the turn took, files changed and lines added/removed.
- Status line: records plan usage and context per session, and keeps running your existing status line.
- `make doctor` checks the hooks, the status line and the data. `make send` messages a session from the terminal.

### Changed

- Data moved from `~/.fila` to `~/.easy-agents` (moved automatically by `make install`). `FILA_HOME` is now `EASY_AGENTS_HOME`.
- Sessions opened before the update keep reporting: they still call `~/.fila/bin/fila_hook.py`, so `~/.fila` becomes a link to `~/.easy-agents`, where that file now runs the current hook.
- The scripts moved from `probe/` to `scripts/` and were renamed: `hook.py`, `statusline.py`, `install.py`, `status.py`, `doctor.py`, `send.py`.
- The hook now listens to 15 events, including each tool call, tasks, subagents and compaction.
- Every file, comment and document is in English.

### Fixed

- A long answer is now trimmed at its start instead of its end, so the question or summary at the end is kept. Before, a question at the end of an answer longer than 1,200 characters was missed and the session showed as ready.

## [1.0.0] - 2026-12-10

First version.

### Added

- Menu bar icon with the number of sessions waiting on you.
- Queue panel in the top-right corner of the screen, as macOS-style widgets for sessions waiting on you, ready, working and open (interface in Portuguese).
- Pop-up when a session starts waiting on you or finishes.
- "Open": opens the exact session in Claude Desktop, brings the terminal forward, attaches to background sessions or resumes closed ones.
- "Remove from queue": hides a session until it changes state again.
- Claude Code hooks that record each session's state in `~/.fila/`, with an installer that backs up `~/.claude/settings.json`.
- `probe/fila_status.py` to inspect the queue and the raw hook events from the terminal.
- Makefile: install, update, uninstall, autostart, status and development commands.
