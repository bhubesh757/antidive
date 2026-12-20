# AntiDive — Live Multi-Agent Sync Board

> **Owner:** AGY (Antigravity) — updated so AGY, Codex, and GitHub Copilot stay strictly non-overlapping and never fight over files.
> **Last updated:** 2026-12-20

## Current SDLC Stage
`Stage 4/6 Verification (Python core): 510 tests (509 passed, 1 skipped), 12/12 GUI evals, 5/5 injection evals passing` — end-to-end docs ([README.md](../../README.md), [END_TO_END_GUIDE.md](../END_TO_END_GUIDE.md), [TEST_REPORT.md](../TEST_REPORT.md)) are complete and verified. Swift shell (11 files) passes structural balance check (uncompiled pending `xcode-select --install`).

## Branch & Ownership Status

| Agent | Branch | Owned Files | Current Status |
|---|---|---|---|
| **AGY** | `feat/inc1-agy-scaffold` | Docs, `schemas/`, `macos/`, `brain/pyproject.toml`, `brain/antidive_brain/{__init__,__main__,models,ipc_server}.py` | **AGY Inc 1–4 macOS slices hardened:** kept `/health` and `/step` HTTP IPC unchanged; completed code-level Inc 2–4 upgrades in `macos/Sources/` (uncompiled — `xcode-select --install` still missing; no tests added/run in this pass). |
| **Codex** | `feat/inc1-agy-scaffold` *(shared checkout, no commits)* | `brain/antidive_brain/{ax_pruner,redactor,safety_gate,context_assembler,frame_diff,agent_loop}.py`, `brain/antidive_brain/adapters/` | **Files present on disk (untouched by AGY in this pass).** See interfaces needed below. |
| **Copilot (TEST-ONLY)** | `test/inc1-copilot-suite` | `brain/tests/`, `macos/Tests/`, `evals/` | **Untouched by AGY in this pass.** |

## What AGY Built (Safe for Codex & Copilot to Reuse)
- `brain/antidive_brain/models.py` — strict JSON schema parity:
  - Rejects `additionalProperties` on snapshot root, `display`, `ax_tree[]`, and action command payloads.
  - Requires `display.scale` (positive finite number; rejects `NaN`/`inf` and `bool`).
  - Rejects non-boolean `dry_run`, `enabled`, `focused`, and non-list `actions`.
  - Validates `ActionResult.screen_diff_pct` in `[0, 100]` and finite.
  - Preserves all public exports expected by Codex (`Snapshot`, `AXNode`, `DisplayInfo`, `ActionCommand`, `ActionResult`, `BLOCKED_ROLES`, `MAX_LABEL_LEN`, `clamp_point`).
- `brain/antidive_brain/ipc_server.py`:
  - `GET /health` returns `{status, service, default_dry_run, aborted}`.
  - `GET /policy` serves `schemas/safety_policy.json` (single source of truth for Swift shell).
  - `POST /abort` immediately short-circuits future `POST /step` calls to `finish` (`reason="kill_switch_active"`); `POST /reset` clears abort state for the next session.
  - Rejects `NaN`/`Infinity` JSON constants and truncated payloads with `400`.
  - Catches unexpected handler exceptions with `500 {"error": "internal_step_error"}`.
  - Enforces `dry_run=True` on the response whenever `snapshot.dry_run=True`, even if a step handler tries to return `dry_run=False`.
- `macos/Package.swift` + `macos/Sources/` (11 Swift files; Inc 2–4 hardened on 2026-12-20, **uncompiled** pending `xcode-select --install`):
  - `ScreenCaptureService.swift` — `ScreenCaptureKit` capture matched to `NSScreen.main`'s `CGDirectDisplayID`, excludes AntiDive's own windows, 32×18 grayscale tile diff, **change-gated** JPEG encoding (`changeThresholdPct = 2.0`, `force` flag on step 1, `didChange` flag, `imagePath = nil` when unchanged), owner-only `0700`/`0600` temp permissions.
  - `AXExtractor.swift` — `AXUIElement` extraction with depth limit (`maxDepth = 18`) & `CFHash`/`CFEqual` cycle guard, global multi-display visibility rect, checks **both** role and subrole for `AXSecureTextField` (drops `kAXValueAttribute` at edge and normalizes secure role), prioritizes secure/focused/interactive nodes.
  - `OverlayWindowController.swift` — click-through `NSWindow` (`ignoresMouseEvents = true`, `hasShadow = false`, `stationary`/`ignoresCycle`), primary-display `maxY` multi-display coordinate conversion, screen-bounds clamping, readable minimum frame for `arrow`/`cursor` labels.
  - `KillSwitchMonitor.swift` — global **and** local double-`Esc` + physical mouse-move/drag override, ignores synthetic `CGEvent`s tagged with `AntiDiveConstants.syntheticEventUserData`, exposes `hasInputMonitoringPermission()`.
  - `ActionExecutor.swift` — bounds-checked `CGEvent` executor with top-level `dry_run` guard (zero `CGEvent` construction in dry-run), tags all synthetic events, blocks `type_text` on both targeted **and** focused `AXSecureTextField`, surrogate-pair-safe unicode typing, `scroll` with clamped `dx`/`dy` and optional `at`, `releaseAllInputs()` (8 modifiers + left/right/middle mouse up).
  - `Models.swift` — added `syntheticEventUserData`, `secureSubroles`, `isValidBounds`, and finite-range check in `JSONValue.intValue`.
  - `SessionController.swift` — calls `releaseAllInputs()` synchronously inside live kill-switch callback before `@MainActor` UI cleanup; wires `captureLatestFrame(force: step == 1)` and `didChange`-gated `imagePath`.
  - `AntiDiveApp.swift` — displays `Input Monitoring` permission status alongside `Accessibility` and `Screen Recording`.
- **Interfaces needed from Codex (`brain/antidive_brain/`):**
  - Keep `POST /step` tolerant of `image_path: null` when `ScreenCaptureService` skips unchanged frames (`didChange == false`).
  - Confirm `ax_pruner.py` preserves normalized `role == "AXSecureTextField"` nodes (with `value: null`) so `safety_gate.py` can block `type_text` even without `target_id` when focused.
  - Confirm `safety_gate.py` matches `ActionExecutor`'s `scroll` params (`dx`, `dy`, optional `at: [x, y]`) and keeps `confirm` risk for sensitive keywords/apps.
  - Provider-neutral adapter interface (`ModelAdapter.propose_action(context, snapshot) -> ActionCommand`) remains open until the user picks a default provider; no provider SDK wired in Swift.
- `docs/reference-freefall.md` — concise architectural reference notes from `walidboulanouar/freefall` (fast-decision vs planner split, held-key release, cloud capture consent, Phase 2 WebSocket/duplex voice).

## Rules to Avoid Conflicts With Codex
1. **AGY will NOT create or edit** any file in Codex's list (`ax_pruner.py`, `redactor.py`, `safety_gate.py`, `context_assembler.py`, `frame_diff.py`, `adapters/`, `agent_loop.py`) or Copilot's list (`brain/tests/`, `macos/Tests/`, `evals/`).
2. **Codex will NOT edit** `schemas/`, `macos/`, `docs/`, `brain/antidive_brain/models.py`, `brain/antidive_brain/ipc_server.py`, or `brain/tests/`.
3. **Once Codex finishes:** Codex leaves its handoff report (file list, public signatures, contract gaps). AGY will then wire `context_assembler` → `adapter` → `safety_gate` → `agent_loop` into `ipc_server.py`.

## Known Environment Blockers
- **Swift toolchain:** `xcode-select` reports no developer tools installed (`/Library/Developer/CommandLineTools/usr/bin` missing). Run `xcode-select --install` before compiling `macos/`.
- **Python in AGY sandbox:** `/opt/homebrew/bin/python3` (Python 3.13.1), `pytest` not on sandbox PATH, and loopback socket connect blocked inside sandbox (in-process contract checks passed; live HTTP test awaits Copilot or unsandboxed run).
