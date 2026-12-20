# Freefall v0.3.0 & OpenAI Skydive — Adopted Patterns

> Reviewed from local reference bundle `freefall-skydive/` (gitignored; Freefall commit `67d3757`, MIT license + public OpenAI Skydive notes).

## Adopted Directly Into AntiDive (`macos/Sources/`)

| Source Pattern | What It Prevents | AntiDive Implementation |
|---|---|---|
| **Password-field pixel blackout** (`freefall/repo-md/SECURITY.md`) | Password chars leaking visually inside screenshots | `ScreenCaptureService.maskSensitiveRects(...)` paints opaque black rectangles over every `AXSecureTextField` rect **before** frame diffing and JPEG encoding (`SessionController.swift` collects rects from `AXExtractor`) |
| **Client-enforced Guide Mode** (`freefall/repo-md/protocol/README.md`) | Teaching mode accidentally executing clicks or typing | `guideModeEnabled` toggle in `AntiDiveApp.swift`; `ActionExecutor` refuses ALL input-posting commands with `.guideBlocked` and draws arrow overlay only |
| **`stale_target` rejection** (`freefall/extracted-from-code/05-context-sources-and-guards.md`) | Clicking or typing against a vanished/stale AX element | `ExecutionStatus.staleTarget` check in `ActionExecutor.swift` refuses input actions when `target_id` is absent from `axTree` |
| **Newline confirmation gate** (`freefall/extracted-from-code/04-harness-loop-guard-gate.md`) | Multi-line `type_text` pressing Return mid-text and accidentally sending a message | `ActionExecutor.swift` returns `.confirmRequired` for unapproved `type_text` containing `\n` or `\r`; `SessionController` prompts native `NSAlert` (`Deny` default) |
| **Synthetic event tagging & kill switch** (`freefall/repo-md/SECURITY.md`) | Agent self-triggering its own mouse-move abort; stuck modifiers | `ActionExecutor` tags posted `CGEvent`s and calls `releaseAllInputs()` synchronously on kill-switch abort |
| **Zero-sudo SHA256-verified release installer** (`freefall/repo-md/README.md`) | Tampered downloads | `scripts/install.sh` + `scripts/build_macos_app.sh` + `.github/workflows/release-macos.yml` (`macos-latest`) |

## Noted for Later Increments
- **StreamGuard offset deduplication** (`04-harness-loop-guard-gate.md`) — adopt when switching to streaming line-by-line LLM responses.
- **Per-app sanitized `app_notes`** (`05-context-sources-and-guards.md`, `plain_note`) — adopt in `context_assembler.py` when user-editable per-app preferences ship.
- **Chromium AX tree password-field probing** (`SECURITY.md`) — verify on a real Mac once `AntiDive.app` is compiled and tested interactively.
- **Egress allowlist (`allowed_providers`)** (`05-context-sources-and-guards.md`) — adopt before exposing remote/non-mock `ModelAdapter` switching via MCP.
