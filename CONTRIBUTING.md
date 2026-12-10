# Contributing to EasyAgents

Thanks for wanting to help Meu querido look after more agents.

## Getting set up

```bash
git clone https://github.com/ujorgeleite/easy-agents.git
cd easy-agents
make hooks   # install the hooks and the status line
make dev     # build and run the app from .build
make test    # unit tests (needs Xcode)
```

The iPhone companion lives in `ios/`. Open `ios/EasyAgentsPhone.xcodeproj` in Xcode, or run `make ios-sim`, or `make ios-device TEAM=<your Apple team id>` with an iPhone connected.

## How the code is laid out

| Path | What is in it |
|---|---|
| `Sources/QueueCore/` | Models, classification, data sources, plan usage, messaging, local HTTP. Foundation only and unit tested: put logic here. |
| `Sources/EasyAgents/` | The menu bar app (AppKit + SwiftUI), the iPhone bridge, Meu querido (`Mascot.swift`) and the translations (`L10n.swift`). |
| `ios/EasyAgentsPhone/` | The iPhone app (SwiftUI). `Mascot.swift` is a link to the Mac one. |
| `scripts/` | The hook, the status line, the installer, `doctor`, `status`, `send`, and the icon renderer. |
| `docs/` | The website (GitHub Pages), images and the findings behind the design. |

## Ground rules

- **Real data first.** Claude Code's hooks and files are not a stable API. When you change how a session is classified, add a test built from a real event (see `Tests/QueueCoreTests`), and say which Claude Code version you saw it on.
- **Local first.** Nothing leaves the Mac unless the user turned it on, and the README's Privacy section says so.
- **Both languages.** Every string goes through `t("English", "Português")`.
- **Meu querido stays kind.** Short, friendly messages that say what happened and what you can do.
- Changed the mascot? Run `make icons` to render the app icons and the docs images again.

## Pull requests

1. Open an issue first for anything bigger than a fix, so we agree on the direction.
2. Keep the change focused, with tests for logic in `QueueCore`.
3. `make test` passes, and you tried the app with `make dev`.
4. Add a line to `CHANGELOG.md`.

By contributing you agree that your work is released under the [MIT License](LICENSE).
