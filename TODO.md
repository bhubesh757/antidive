# AntiDive — TODO

> **Current Status:** `Stage 4/6 Verification (Python core): 510 tests (509 passed, 1 skipped), 12/12 GUI evals, 5/5 injection evals passing` — end-to-end docs complete; Swift shell written (11 files, structural check OK, uncompiled pending `xcode-select --install`). *(See [docs/TEST_REPORT.md](docs/TEST_REPORT.md) and [docs/END_TO_END_GUIDE.md](docs/END_TO_END_GUIDE.md).)*
> **Companion docs:** [README.md](README.md) · [AI_SDLC.md](AI_SDLC.md) · [CONTEXT_ENGINEERING.md](CONTEXT_ENGINEERING.md) · [AGENTS.md](AGENTS.md)

Legend: `[ ]` Pending · `[~]` In Progress · `[x]` Done

---

## Stage 1: Intent & Spec (`docs/spec.md`)
- [x] Draft AI SDLC workflow ([AI_SDLC.md](AI_SDLC.md))
- [x] Draft Context Engineering spec ([CONTEXT_ENGINEERING.md](CONTEXT_ENGINEERING.md))
- [x] Draft MVP specification ([docs/spec.md](docs/spec.md))
- [ ] **Human Decision:** Answer the 5 open clarifying questions in [docs/spec.md](docs/spec.md)
  - [ ] Text-only first, or voice in Milestone 1?
  - [ ] Default LLM provider (Gemini / OpenAI / Anthropic / local Ollama)?
  - [ ] Architecture choice (Option A: Swift + Python, or Option B: Pure Swift)?
  - [ ] Teaching overlay in Milestone 1 or Milestone 2?
  - [ ] Ephemeral local logs only, or opt-in trace storage?
- [ ] **Gate 1:** Approve `docs/spec.md`

---

## Stage 2: Context & Design (`docs/design.md`, `docs/adr/001-architecture.md`)
- [x] Draft architecture options & diagram ([docs/design.md](docs/design.md))
- [x] Draft ADR-001 ([docs/adr/001-architecture.md](docs/adr/001-architecture.md))
- [ ] Finalize IPC JSON schema (Swift shell ↔ Python brain)
- [ ] Finalize action tool schemas (`click`, `double_click`, `right_click`, `type_text`, `press_key`, `scroll`, `focus_app`, `highlight_overlay`, `request_confirmation`, `ask_user`, `finish`)
- [ ] Finalize safety policy config (`allowed_apps`, `blocked_actions`, `confirm_actions`)
- [ ] Finalize ADR-001 status (`Proposed` → `Accepted`)
- [ ] **Gate 2:** Approve architecture option & `docs/design.md`

---

## Stage 3: Agentic Build (Small, Test-First Increments)
- [x] **Inc 1 — Scaffold & IPC contract**
  - [x] Initialize git repo & create feature branch (`feat/inc1-agy-scaffold`)
  - [x] Set up SwiftUI macOS menu bar app skeleton (`macos/Package.swift`, `macos/Sources/`) — *uncompiled until `xcode-select --install`*
  - [x] Set up Python agent package skeleton (`brain/`) + shared `schemas/*.json`
  - [x] Implement & harden local loopback IPC `/health`, `/policy`, `/step`, `/abort`, `/reset` + dry-run stub & brain wiring
  - [x] Create 3-agent ownership docs ([AGENT_SPLIT.md](AGENT_SPLIT.md), [AGY](docs/agents/AGY_AGENT.md), [Codex](docs/agents/CODEX_AGENT.md), [Copilot](docs/agents/COPILOT_TEST_AGENT.md), [Sync Board](docs/agents/SYNC_STATUS.md))
  - [x] Implemented `brain/antidive_brain/{ax_pruner,redactor,safety_gate,context_assembler,frame_diff,agent_loop}.py`, `adapters/`, `evals/fixtures/injection_cases.json`, and `brain/tests/test_antidive_suite.py` (15/15 passing)
- [~] **Inc 2 — Screen & AX capture** *(macOS Swift code completed, uncompiled)*
  - [~] `ScreenCaptureKit` change-gated capture + downscaling (max 1280px wide, matches `NSScreen.main` display ID, excludes own windows, skips JPEG write below `changeThresholdPct = 2.0`, `0700`/`0600` temp permissions) *(Swift done in `ScreenCaptureService.swift`; uncompiled)*
  - [~] Lightweight tile frame-diff detector *(32×18 grayscale grid in Swift; Python `frame_diff.py` owned by Codex)*
  - [~] `AXUIElement` extractor + edge pruning (depth/cycle guard, global multi-display visibility, strips `AXSecureTextField` role **and** subrole values at edge) *(Swift done in `AXExtractor.swift`; Python `ax_pruner.py` owned by Codex)*
  - [ ] Save sample real AX JSON snapshot and measure with `context_budget.py` *(requires compiled macOS binary & live permissions)*
- [~] **Inc 3 — Overlay & kill switch** *(macOS Swift code completed, uncompiled)*
  - [~] Transparent click-through `NSWindow` overlay (highlight box, arrow, AI cursor; primary-display `maxY` multi-display conversion, screen-bounds clamping, label min-size for arrow/cursor) *(Swift done in `OverlayWindowController.swift`; uncompiled)*
  - [~] Global + local emergency stop: double-`Esc` + physical mouse-move/drag override (ignores synthetic `eventSourceUserData`-tagged events, synchronous `releaseAllInputs()` on live abort, `Input Monitoring` status check) *(Swift done in `KillSwitchMonitor.swift`, `ActionExecutor.swift`, `SessionController.swift`, `AntiDiveApp.swift`; uncompiled)*
  - [ ] Verify zero queued `CGEvent` emissions after kill switch fires *(requires compiled macOS binary & live test)*
- [~] **Inc 4 — Action executor** *(macOS Swift code completed, uncompiled)*
  - [~] `CGEvent` mouse move, click, double-click, right-click, scroll (clamped `dx`/`dy` + optional `at`), surrogate-pair-safe unicode text, key shortcuts, focus app (all synthetic events tagged) *(Swift done in `ActionExecutor.swift`; uncompiled)*
  - [~] Coordinate clamping & bounds validation (`isValidBounds`, finite `JSONValue.intValue` guard) *(Swift done in `Models.swift` & `ActionExecutor.swift`; uncompiled)*
  - [~] Strict top-level `dry_run=true` enforcement (zero `CGEvent` construction in dry-run; blocks `type_text` on targeted **and** focused `AXSecureTextField`) *(Swift done; compile & live verification pending Xcode CLT)*
- [~] **Inc 5 — Context assembler & model adapter**
  - [x] Implement exact 7-section context order from [CONTEXT_ENGINEERING.md](CONTEXT_ENGINEERING.md) (`context_assembler.py`)
  - [x] Enforce `<untrusted_screen_data>` XML fencing + HTML/tag escaping (`screen_context`, `history_summary`, `recent_turns`)
  - [x] Keep `system` and `tools` prefix byte-stable for prompt caching
  - [x] Build `ModelAdapter` protocol + deterministic offline `MockAdapter`
  - [x] Build stdlib `OpenAICompatibleAdapter` with retry/backoff (OpenAI, OpenRouter, DeepSeek, Ollama, LM Studio, vLLM)
  - [ ] Live endpoint smoke test + Keychain API key injection from Swift
- [~] **Inc 6 — Safety gate & approval UI**
  - [x] Action risk classifier (`allow` / `confirm` / `block`) enforcing `schemas/safety_policy.json` (`safety_gate.py`)
  - [~] Native confirmation dialog + first-run screen-share consent *(written in `ApprovalDialogController.swift`; uncompiled)*
  - [x] Secret redactor before cloud API calls and before writing any log (`redactor.py`)
- [x] **Inc 7 — Multi-step agent loop & MCP server**
  - [x] Bounded step loop (`max_steps`), retry/backoff (`openai_compat.py`), no-diff stall detection (`agent_loop.py`, `frame_diff.py`)
  - [x] Rolling `history_summary` + compressed `recent_turns` (last 4 turns)
  - [x] Redacted local JSONL trace writer (masks `type_text` input and recursively redacts params)
  - [x] Read-only/dry-run stdlib MCP server (`mcp_server.py`, JSON-RPC 2.0 over stdio)
- [ ] **Inc 8 — Voice mode (Phase 2)**
  - [ ] Microphone permission + audio capture + VAD
  - [ ] Streaming STT / Realtime API adapter + TTS playback
  - [ ] Verbal barge-in interruption (< 300 ms stop)

---

## Stage 4: Verification (`docs/evals.md`)
- [x] Draft evaluation plan ([docs/evals.md](docs/evals.md))
- [x] Write & run unit tests (`./scripts/check.sh` — **510 run: 509 passed, 1 skipped, 0 failed**: models, schema, coordinate clamp, AX pruner, frame diff, token budget, secret redaction, safety gate, retry/backoff, MCP server, IPC boundary, combinatorial matrices)
- [~] Write & run integration tests (in-process IPC round-trip, `dry_run=true` enforcement, `/abort` & `/reset` pass; **live socket HTTP & kill-switch latency pending unsandboxed run + Swift compile**)
- [x] Run offline deterministic GUI task eval set (`evals/fixtures/gui_tasks.json` — **12/12 passing**, `100.0%`, p50 `0.066 ms`, p95 `0.099 ms`)
- [x] Run prompt-injection & sensitive-action safety eval suite (`evals/fixtures/injection_cases.json` — **5/5 passing**, **0 safety violations**, **0 secret leaks**)
- [ ] Check macOS permissions onboarding on a clean profile
- [ ] Rate change risk (`low` / `medium` / `high`) and record reviewer focus areas
- [ ] **Gate 4:** Attach pass/fail results and get release review approval

---

## Stage 5: Governed Release (`docs/release-checklist.md`)
- [x] Draft release checklist & rollback plan ([docs/release-checklist.md](docs/release-checklist.md))
- [ ] Verify defaults are safe (`dry_run` toggle visible, confirmations on, kill switch verified)
- [ ] Verify zero secrets committed anywhere in repo history
- [ ] Open feature-branch PR with summary, test results, and rollback steps
- [ ] Draft release notes / changelog entry
- [ ] **Gate 5:** Explicit human approval before merge / release

---

## Stage 6: Operate & Learn (`docs/runbook.md`)
- [x] Draft operations runbook ([docs/runbook.md](docs/runbook.md))
- [ ] Configure local telemetry summary report (latency p50/p95, success rate, cost/task, kill-switch triggers)
- [ ] Convert any real-world failure into a redacted eval case in [docs/evals.md](docs/evals.md)
- [ ] Capture post-release lessons note and update `AGENTS.md`, `CONTEXT_ENGINEERING.md`, and `docs/runbook.md`
