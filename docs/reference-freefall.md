# Reference Notes: Freefall (`walidboulanouar/freefall`)

> **Source:** `https://github.com/walidboulanouar/freefall` (MIT license — open-source voice + screen computer-use alternative to OpenAI Skydive)
> **Purpose:** Map Freefall's architecture and language split onto AntiDive while keeping our macOS-first MVP minimal and safe.

## Language Breakdown Comparison

| Freefall Language | Share | Role in Freefall | AntiDive Status |
|---|---|---|---|
| **Python** | 49.8% | Agent brain, model adapters (OpenAI/Anthropic/Gemini/OpenRouter/Ollama/LM Studio/vLLM), planning loop, `demo`, `doctor`, MCP server | **Built** (`brain/antidive_brain/`: `models`, `ipc_server`, `ax_pruner`, `redactor`, `safety_gate`, `frame_diff`, `context_assembler`, `agent_loop`, `adapters/{mock_adapter,openai_compat}`, `demo`, `doctor`) |
| **Swift** | 29.3% | Native macOS menu bar shell (`ScreenCaptureKit`, `AXUIElement`, `CGEvent`, overlay, Keychain, kill switch) | **Written, uncompiled** (`macos/Package.swift`, 11 files in `macos/Sources/` — requires `xcode-select --install`) |
| **Rust** | 19.2% | Cross-platform preview clients (Windows/Linux) & OS-level safety/hook daemon | **Deferred to Phase 3** (AntiDive MVP is macOS 14+ only per [spec.md](spec.md); `rustc`/`cargo` not installed locally) |
| **Shell / PowerShell** | 1.4% | Install & setup scripts (macOS/Linux `install.sh` with SHA256 verify; Windows PowerShell) | **Deferred to Stage 5** (release packaging) |
| **Makefile** | 0.2% | Developer shortcuts (`make test`, `make demo`, `make doctor`, `make serve`, `make build-macos`) | **Built** ([../Makefile](../Makefile)) |

## Concrete Patterns Adopted in AntiDive

| Pattern from Freefall | Where It Fits in AntiDive | Status |
|---|---|---|
| **Release held keys/mouse on kill switch** (prevents stuck `Cmd`/`Shift`/mouse-down on abort) | `ActionExecutor.releaseAllInputs()` wired to live kill-switch abort | Written in `macos/Sources/ActionExecutor.swift` |
| **Explicit consent before sending screen frames** | `ApprovalDialogController.confirmScreenCaptureConsent()` | Written in `macos/Sources/ApprovalDialogController.swift` |
| **OpenAI-compatible backend adapter** (OpenAI, OpenRouter, DeepSeek, Ollama, LM Studio, vLLM) | `brain/antidive_brain/adapters/openai_compat.py` (stdlib `urllib`, zero extra deps) | Built & unit-tested (mocked transport) |
| **`make demo` / `make doctor` / `make test` DX** | `Makefile` + `demo.py` + `doctor.py` | Built & verified |
| **Fast decision model + larger planner split** | Maps to [../CONTEXT_ENGINEERING.md](../CONTEXT_ENGINEERING.md) Profile A (32k) vs Profile B (128k) | Planned for Inc 5 / Inc 7 |
| **MCP server for external agents** | Expose AntiDive screen/action tools safely behind confirmation gate | Planned after live adapter & Swift compile |
| **Local WebSocket + full-duplex voice (`"stop"` barge-in)** | Keep `127.0.0.1` HTTP (`/health`, `/policy`, `/step`, `/abort`, `/reset`) for Inc 1–7; evaluate WebSocket in Phase 2 voice | Planned for Inc 8 |

## AntiDive-Specific Safety Additions
- Strict JSON schema parity (`schemas/*.json`) with `additionalProperties: false` and `AXSecureTextField` stripping at the OS edge.
- `<untrusted_screen_data>` XML fencing with fake closing-tag escaping and secret redaction before cloud calls or trace logs.
- Mandatory code-level safety gate (`allow` / `confirm` / `block`) and fail-safe `dry_run=True` default.
