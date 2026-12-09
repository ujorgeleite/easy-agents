# Changelog

## [1.0.0] - 2026-12-10

First version.

### Added

- Menu bar icon with the number of sessions waiting on you.
- Queue panel in the top-right corner of the screen, as macOS-style widgets: Esperando você, Pronto, Em andamento, Em aberto.
- Pop-up when a session starts waiting on you or finishes.
- "Abrir": opens the exact session in Claude Desktop, brings the terminal forward, attaches to background sessions or resumes closed ones.
- "Tirar da fila": hides a session until it changes state again.
- Claude Code hooks that record each session's state in `~/.fila/`, with an installer that backs up `~/.claude/settings.json`.
- `probe/fila_status.py` to inspect the queue and the raw hook events from the terminal.
- Makefile: install, update, uninstall, autostart, status and development commands.
