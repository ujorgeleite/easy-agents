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
| `claude://resume?session=<session_id>` | Opens that session in Desktop. Used by "Open". |
| `claude://code/needs-input` | Opens Desktop's list of sessions waiting on you. |
| `claude://code/continue?session=<session_id>` | Did not open the given session. |

These are undocumented and may change with a Desktop update, so "Open" falls back to bringing Desktop forward.

## Notes

- `Notification` with `idle_prompt` arrives ~60 s after `Stop` and must not change the state.
- Desktop `SessionStart` has no `model` field; terminal sessions do.
- In "Auto" permission mode no permission prompt appears, so test permissions in the mode that asks first.

## Findings for 1.1 (2026-12-10)

| Question | Result |
|---|---|
| Where do plan limits come from? | The status line input: `rate_limits.five_hour` and `rate_limits.seven_day`, each with `used_percentage` and `resets_at` (epoch seconds). Only on Pro and Max plans, and only after the first answer of a session. |
| Can another process message a live session? | Yes, through its inbox socket. Hooks get its path in `CLAUDE_CODE_MESSAGING_SOCKET`. Claude Code's own help text shows the format: an auth line, `{"type":"auth","token":"$CLAUDE_CODE_MESSAGING_TOKEN"}`, then a stream-json user message, `{"type":"user","message":{"role":"user","content":"hello"}}`, one JSON object per line. |
| Do cloud sessions show up? | No. A Claude Code session running in the cloud (opened from the Claude app) is not in `claude agents --json --all` on the Mac and does not run the local hooks. |
| Live progress | `PreToolUse` / `PostToolUse` give the current tool and its input; `TaskCreated` / `TaskCompleted` and the `TodoWrite`, `TaskCreate` and `TaskUpdate` tool calls give the task list; the transcript's last assistant text gives Claude's last sentence. |
