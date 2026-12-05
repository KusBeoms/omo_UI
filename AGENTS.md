# PROJECT KNOWLEDGE BASE

**Generated:** 2026-12-04
**Commit:** 88a9e8a
**Branch:** master

## OVERVIEW
SwiftUI macOS 14+ desktop app (OmO Desktop) that runs the installed `omo` CLI as a local JSONL RPC child process (`omo --mode rpc`). Several SwiftPM targets (see docs/adapter.md), no third-party dependencies, Korean UI strings.

## STRUCTURE
```
omo_UI/
├── Package.swift           # AgentKit, JSONLAgent, adapters, executable OmODesktop
├── Sources/AgentKit/       # engine-neutral models, events, protocols, runLocal
├── Sources/JSONLAgent/     # JSONL framing, JSON decoding, executable lookup
├── Sources/OmoAdapter/     # omo arguments and omo-only requests
├── Sources/PiAdapter/      # pi arguments and pi-only requests
├── Sources/*Adapter/       # opencode, codex, claude (see docs/adapter.md)
├── Sources/OmODesktop/     # UI and app state (see AGENTS.md there)
│   └── Assets/             # 63 SVG icons + NotoSansKR.ttf + OFL license; loaded by name
├── Support/                # build-app.sh (packaging), MakeIcon.swift (icns helper), Info.plist
├── dist/                   # build output, gitignored
└── README.md               # run instructions, behavior notes (Korean)
```

## WHERE TO LOOK
| Task | Location | Notes |
|------|----------|-------|
| Engine process, JSONL framing, request timeouts | `Sources/JSONLAgent/RPC.swift` | `RPC` is `@MainActor`; reader threads hop to main |
| Chat/Code state, send, stop, dialogs, persistence | `Sources/OmODesktop/Workspace.swift` | `@Observable` god object; all engine calls go through `AgentSession` |
| Engine requests and event decoding | `Sources/JSONLAgent/JSONLSession.swift`, `JSONLDecoder.swift`, `*Adapter/*Session.swift` | |
| Window, menus, keyboard shortcuts, UI zoom | `Sources/OmODesktop/App.swift` | Shortcuts live here, not in views |
| Main layout, sidebar, panels | `Sources/OmODesktop/DesktopView.swift` | `DesktopPanel`, `SettingsPage` enums |
| Composer, transcript, markdown, tool log | `Sources/OmODesktop/ConversationViews.swift` | |
| Model picker | `Sources/OmODesktop/ModelPicker.swift` | |
| Tool pane, web preview, settings | `Sources/OmODesktop/ToolAndSettingsViews.swift` | |
| Colors, fonts, SVG asset loading | `Sources/OmODesktop/Design.swift` | `Palette`, `DesignAsset`, `Glyph` |
| Packaging, signing, app bundle | `Support/build-app.sh` | Produces `dist/OmO.app` |

## CODE MAP
Measured by grep over tracked Swift files (counts are regex name matches, not LSP refs; LSP was not available).

| Symbol | Type | Location | Refs | Role |
|--------|------|----------|------|------|
| Palette | enum (static colors) | Design.swift | 70 | Single color source for all views |
| JSONObject | typealias | JSONLAgent/RPC.swift | 32 | `[String: Any]` for RPC payloads |
| Glyph | struct | Design.swift | 31 | Renders a named SVG asset at half size |
| Workspace | final class | Workspace.swift | 11 | App state and command entry point (line matches outside its own file: 8) |
| RPC | final class | JSONLAgent/RPC.swift | 4 | Child-process JSONL channel to omo |
| ExecutableLocator | enum | JSONLAgent/ExecutableLocator.swift | 6 | Finds the `omo` binary and builds PATH |

## CONVENTIONS
- Engine contract follows the Senpi RPC doc linked in README.md; request types are plain strings (`prompt`, `get_state`, `set_model`, `extension_ui_response`, ...).
- Every RPC request has a timeout; defaults 25s, `prompt` 120s, `abort` 30s, `extension_ui_response` 8s.
- Permission presets and their Korean labels are defined in `OmoAdapter/OmoEngine.swift`.
- Packaged app loads Assets from `Bundle.main`; outside the bundle, `Bundle.module` is used (Design.swift `DesignAsset.root`). Keep both paths working.

## ANTI-PATTERNS (THIS PROJECT)
- No DO NOT / NEVER / ALWAYS / FIXME / TODO markers exist in tracked Swift, shell, or Markdown files (grep, 2026-12-04).
- `build-app.sh` runs with `set -euo pipefail` and restores the previous `dist/OmO.app` on failed move; keep that behavior when editing.

## UNIQUE STYLES
- Korean user-facing strings; English identifiers.
- Design tokens are hex literals in `Palette`; do not add ad hoc colors in views.
- SVG assets are referenced by file stem (e.g. `08f95`), so renaming an asset breaks `Glyph` call sites.

## COMMANDS
```bash
./Support/build-app.sh                  # release build + ad-hoc signed dist/OmO.app
OMO_BUILD_CONFIGURATION=debug ./Support/build-app.sh
swift build -c release --jobs 4         # what the script runs first
open dist/OmO.app
./Support/test.sh
```

## NOTES
- Requires macOS 14+ and Swift 5.10+ (Package.swift, README.md). Local toolchain: `/usr/bin/swift`.
- Unit tests: `./Support/test.sh` (Swift Testing, see docs/testing.md). Views are verified manually.
- The app needs an `omo` binary: `~/.local/bin/omo`, `~/.bun/bin/omo`, Homebrew paths, or PATH, or the path set in Settings.
- Conversation files are written under `~/Library/Application Support/OmO Desktop/Sessions` (Workspace.swift).
- Working tree had uncommitted edits to App.swift, DesktopView.swift, Workspace.swift and an untracked UI_UX_IMPROVEMENTS.md when this file was generated; this file describes the working tree as read.
