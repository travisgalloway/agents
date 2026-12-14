---
trigger: model_decision
description: Architectural guardrails, Xcode-aware tooling, and verification loop for native macOS and iOS development (Swift 6, SwiftUI, AppKit, UIKit, XcodeBuildMCP, and Xcode mcpbridge). Apply whenever creating, modifying, reviewing, or testing native Apple platform code or Xcode projects.
---

# Native macOS / iOS Development Rules

## 1. Core Architectural Guardrails

When building or modifying native macOS and iOS apps, strictly follow these rules to prevent half-baked layouts, unwired controls, and legacy idioms:

- **Pin Platform & Language Targets:** Default to current Swift 6 concurrency (`async/await`, `@MainActor`, `Sendable`) and modern Observation (`@Observable`) rather than legacy `ObservableObject` / `@Published` unless the project explicitly targets older OS versions.
- **Wire State Before Styling:** Implement `@Observable` model state, actions, and unit/state tests *before* building or refactoring SwiftUI view layouts. Never bind interactive controls to throwaway local `@State` or empty closures.
- **Strict View / ViewModel Separation:**
  - Do not `import SwiftUI` inside ViewModels or state stores.
  - Expose state properties as `private(set)` and mutate state exclusively through explicit methods.
- **macOS Human Interface Guidelines (HIG) First:**
  - Avoid web-like or iPad-ported patterns (flat custom cards, oversized padding, custom window chrome).
  - Prefer native macOS primitives: `NavigationSplitView`, system materials/vibrancy, native `.toolbar` items, standard menu bar commands, and proper focus/keyboard navigation.
- **Enforce Consistent Layout Primitives:** Reuse a small, shared set of local layout wrappers (e.g., standard inspector rows, section headers, and toolbar groups) instead of improvising ad-hoc `VStack`/`HStack` padding and spacing in every feature view.
- **Scope Context Tightly:** Reference only the specific models, views, and tests relevant to the current task rather than pulling the entire project into context.

## 2. Xcode-Aware Tooling & Verification Loop

Never treat `xcodebuild` succeeding as "done." Close the visual and behavioral feedback loop on every UI or state change:

1. **Use Xcode-Aware File Tools:** When connected to Xcode via MCP (`xcode`), prefer `XcodeGrep`, `XcodeGlob`, `XcodeRead`, and `XcodeWrite` over raw filesystem commands so edits stay synced with the project navigator and `.pbxproj` files are never corrupted.
2. **Set Session Defaults:** Call `session_set_defaults` (or `sync_xcode_defaults`) at the start of a session to lock in the active macOS/iOS scheme.
3. **Build & Check Diagnostics:** Run `BuildProject` and `XcodeListNavigatorIssues` to catch compiler warnings and errors immediately.
4. **Verify State Wiring:** Run unit tests (`RunAllTests` / Swift Testing) and macOS/iOS UI tests (`test_macos` via `xcodebuildmcp`) to confirm buttons, toolbars, and menu commands actually mutate state.
5. **Inspect Visual Layout:** Call `RenderPreview` (via `xcode` / `xcrun mcpbridge`) on `#Preview` blocks after layout edits to visually verify alignment, clipping, spacing, and control presence.

## 3. Staying Current with Apple SDKs

- **Prefer Installed Apple Xcode Skills:** Activate the Xcode-exported skills (`swiftui-specialist`, `swiftui-whats-new-27`, `app-intents-specialist`, `app-intents-whats-new-27`, `modernize-tests`, `accessibility-*`, `xctrace`, etc.) when working on relevant APIs or migrations.
- **Refresh After Xcode Updates:** Re-export/reinstall Xcode's packaged Gemini plugin via `xcrun agent plugin path --plugin-format gemini` + `agy plugin install` whenever Xcode is updated.
- **Keep Docs Local or Connected:** Prefer an Apple Docs MCP server or local `docs/` Markdown references for newly introduced SwiftUI/AppKit APIs over guessing signatures from memory.
