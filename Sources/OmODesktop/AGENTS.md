# SOURCES/OMODESKTOP

## OVERVIEW
The whole app: one SwiftUI module. Score 9 (symbol density 2, exports 2, centrality 3, code ratio 2 over non-asset files; file count, subdir count, config and module-boundary factors 0). Distinct domain: the RPC bridge and design system live here, not in the parent.

## STRUCTURE
```
OmODesktop/
├── App.swift                  # @main scene, menus, shortcuts, AppDelegate
├── Workspace.swift            # @Observable state, RPC orchestration, persistence
├── RPC.swift                  # EngineLocation, RPC (JSONL child process), runLocal
├── DesktopView.swift          # root layout, DesktopPanel, SettingsPage
├── ConversationViews.swift    # ComposerView, TranscriptView, MarkdownMessage, ToolLog, DialogCard
├── ToolAndSettingsViews.swift # ToolPane, WebPreview, SettingsView
├── ModelPicker.swift          # ModelMenuSource, ModelPicker
├── Design.swift               # Palette, DesignAsset, Glyph, PromptEditor, AppWindow
└── Assets/                    # SVG + font resources (no AGENTS.md; parent covers it)
```

## WHERE TO LOOK
| Task | File | Notes |
|------|------|-------|
| Add an RPC request | Workspace.swift | Call `rpc.request(type, payload, timeout:)`; timeouts are per call |
| Handle a new engine event | Workspace.swift `handle(_:)` | Events arrive on main via `RPC.onEvent` |
| Engine dialogs (prompts, confirms) | Workspace.swift `recordDialog`, `answer` | Answers go out as `extension_ui_response` |
| Process launch and framing | RPC.swift | Reads stdout/stderr on background queues, delivers on main |
| One-shot CLI calls | RPC.swift `runLocal` | Used for things like git status; returns merged output |
| New color or glyph | Design.swift | Add to `Palette` / reference an existing SVG stem |

## CONVENTIONS
- UI zoom is drawn natively: wrap every design-size length in `z()` (padding, frame, spacing, radius, `.system` font size). `korean()`, `Glyph`, `icon(width:)` and `HoverButton(radius:)` already scale, so pass them unscaled values. Never zoom with `scaleEffect`; it blurs text.
- `Workspace` is the only place that talks to `RPC`; views call `Workspace` methods.
- `RPC` and `Workspace` are `@MainActor`; background reader threads (RPC.swift `read`) must hop to main with `DispatchQueue.main.async` before touching RPC state.
- `JSONObject` is `[String: Any]`; decode with `as?` and default, do not force-cast.

## ANTI-PATTERNS
- Do not bypass `Palette` with inline hex colors in views.
- Do not drop the `isClosed` guard in `RPC.request` or `receive`; both run after shutdown.
- Do not rename SVG assets without updating `Glyph(...)` and `DesignAsset.image(...)` call sites.
