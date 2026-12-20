# AntiDive — macOS Swift Shell (`macos/`)

> **Owner:** AGY (Antigravity)
> **Status:** 11 Swift source files written in `macos/Sources/` (`macos/Package.swift`, macOS 14+) — **uncompiled** until Xcode Command Line Tools (`xcode-select --install`) are installed.

## Current Structure (`macos/Sources/`)
- `Models.swift` — Codable DTOs matching `schemas/*.json` (`SnapshotDTO`, `ActionCommandDTO`, `SafetyPolicyDTO`, `HealthResponseDTO`, `StatusResponseDTO`), `AXSecureTextField` stripping, `clampPoint`.
- `AntiDiveApp.swift` — SwiftUI menu bar window (`MenuBarExtra`), goal input, Start/Stop controls, `dry_run` toggle (ON by default), permissions status, kill-switch cue.
- `SessionController.swift` — bounded async loop (`max_steps` from `/policy`), first-run screen-share consent, stall detection (2 consecutive `< 1.0%` diff steps), kill-switch `/abort` propagation, `releaseAllInputs()` strictly on live abort.
- `ScreenCaptureService.swift` — `ScreenCaptureKit` capture, downscaling (`maxWidthPx = 1280`), 32×18 grayscale tile-grid frame diffing.
- `AXExtractor.swift` — `AXUIElement` extraction from focused window, interactive actions, decorative/off-screen pruning, focused-first cap, drops `AXSecureTextField` values **before** IPC serialization.
- `OverlayWindowController.swift` — transparent click-through `NSWindow` supporting `box`, `arrow`, and `cursor` styles with multi-display coordinate lookup.
- `KillSwitchMonitor.swift` — global double-`Esc` + physical mouse-move override (< 150 ms target).
- `ApprovalDialogController.swift` — native `NSAlert` confirmation modal (default button `Deny`) and first-run screen-share consent dialog.
- `ActionExecutor.swift` — all 11 `action.schema.json` actions behind kill-switch, `risk`, and top-level `dry_run` guards, plus `releaseAllInputs()`.
- `BrainIPCClient.swift` — loopback-only HTTP client (`GET /health`, `GET /policy`, `POST /step`, `POST /abort`, `POST /reset`).
- `KeychainStore.swift` — API key storage strictly in macOS Keychain.

## Prerequisite to Build Swift
```bash
xcode-select --install
```
Verify with `swift --version`, then run `cd macos && swift build`.
