# Phase 0 findings (2026-12-09)

Goal: confirm the data a session queue needs exists before building any UI.
Tested on macOS (Apple silicon) with Claude Code sessions in Claude Desktop (Code tab) and in Terminal.

| Question | Result |
|---|---|
| Do Claude Desktop (Code tab) sessions fire user-level hooks from `~/.claude/settings.json`? | **Yes.** `SessionStart`, `UserPromptSubmit`, `Stop` all arrived. |
| Do Desktop sessions show up in `claude agents --json --all`? | **Yes**, as `kind: "interactive"`, with an auto-generated `name`. |
| Can we tell Desktop from terminal? | **Yes**, three signals agree (below). |
| Can we separate "ready" from "waiting on you"? | **Yes.** `Stop.last_assistant_message` ending in a question → waiting; otherwise ready. |
| Permission prompts | **Yes.** `claude agents` reports `status: "waiting"`, `waitingFor: "permission prompt"`; after approval the session moves to ready. |

## Origin signals

| Signal (read by the hook) | Desktop | Terminal |
|---|---|---|
| `CLAUDE_CODE_ENTRYPOINT` | `claude-desktop` | `cli` |
| `__CFBundleIdentifier` | `com.anthropic.claudefordesktop` | `com.apple.Terminal` |
| Parent processes | `claude` → `disclaimer` → `Claude` | `claude` → `-zsh` → `login` → `Terminal` |

The app uses `CLAUDE_CODE_ENTRYPOINT` first and the other two as fallbacks.

## What `claude agents --json --all` alone cannot do

- Interactive sessions only report `status: "idle"` after a turn, which does not say whether the session finished or ended its answer with a question. The `Stop` hook fills that gap.
- Interactive sessions that were closed disappear from the list, so "closed mid-turn" comes from the hooks (`SessionEnd` after `UserPromptSubmit` with no `Stop`).
- Sessions opened before the hooks were installed have no hook data until they run another turn.

## Opening a specific Desktop session

Claude Desktop documents only `claude://code/new`. Its app bundle also handles these routes (found in `app.asar`, tested 2026-12-10):

| Link | Result |
|---|---|
| `claude://resume?session=<session_id>` | Opens that session in Desktop. Used by "Abrir". |
| `claude://code/needs-input` | Opens Desktop's list of sessions waiting on you. |
| `claude://code/continue?session=<session_id>` | Did not open the given session. |

These are undocumented and may change with a Desktop update, so "Abrir" falls back to bringing Desktop forward.

## Notes

- `Notification` with `idle_prompt` arrives ~60 s after `Stop` and must not change the state.
- Desktop `SessionStart` has no `model` field; terminal sessions do.
- In "Auto" permission mode no permission prompt appears, so test permissions in the mode that asks first.
