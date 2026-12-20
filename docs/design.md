# AntiDive — Design (`Stage 2/6: Context & Design`)

> **Status:** Draft — awaiting **Gate 2** approval
> **Related:** [spec.md](spec.md) · [adr/001-architecture.md](adr/001-architecture.md) · [reference-freefall.md](reference-freefall.md) · [../CONTEXT_ENGINEERING.md](../CONTEXT_ENGINEERING.md)

---

## 1. Architecture Options

| Dimension | Option A: Hybrid Swift + Python *(Recommended)* | Option B: Pure Swift |
|---|---|---|
| **Shell / OS Layer** | Swift/SwiftUI (`ScreenCaptureKit`, `AXUIElement`, `CGEvent`, `NSWindow` overlay, Keychain) | Swift/SwiftUI (same native APIs) |
| **Agent Brain** | Python package over local Unix socket / localhost HTTP JSON-RPC | Native Swift actor/service using `URLSession` |
| **Iteration Speed** | Fast prompt/context/eval iteration; easy `pytest` & Python ecosystem | Slower eval tooling; stricter compile loop |
| **Distribution** | Bundle or bootstrap local `.venv` alongside `.app` | Single self-contained `.app` |
| **Overhead** | ~1–5 ms local IPC (negligible vs. LLM latency) | Zero IPC overhead |

## 2. System Diagram (Option A)

```mermaid
flowchart LR
    U["User (Text / Voice / Esc-Esc)"] --> SH["Swift macOS Shell (Menu Bar + Overlay + Keychain)"]
    SH -->|"Snapshot: scaled image + pruned AX JSON"| IPC["Local IPC (JSON-RPC)"]
    IPC --> CTX["Context Assembler (7-section order + budget + fencing)"]
    CTX --> BR["Python Agent Brain (Bounded Loop + Stall Detection)"]
    BR --> LLM["Model Adapter (Gemini / OpenAI / Anthropic / Local)"]
    LLM -->|"Structured Action JSON"| SG["Safety Gate (Policy + Secret Check)"]
    SG -->|"confirm"| SH
    SG -->|"allow"| EX["Swift Executor (CGEvent / Overlay)"]
    SG -->|"block"| BR
    EX -->|"Verify diff + result"| IPC
    BR -->|"Redacted JSONL"| TR["Local Trace & Eval Log"]
```

## 3. Repository Layout (Proposed)

```text
antidive/
├── macos/                  # SwiftUI menu bar app, overlay, capture, AX, CGEvent, Keychain
├── brain/                  # Python agent loop, context assembler, adapters, safety policy, tests
├── schemas/                # Shared JSON schemas (IPC messages, action tools, safety policy)
├── evals/                  # Labelled GUI task fixtures & prompt-injection test screens
└── docs/                   # spec, design, ADRs, evals, release checklist, runbook
```

## 4. Core Contracts (Sketch)

### A. Snapshot Request (Swift → Python)
```json
{
  "request_id": "req_01",
  "timestamp_ms": 1766218000000,
  "active_app": "Notes",
  "window_title": "All iCloud",
  "display": { "width": 1440, "height": 900, "scale": 2.0 },
  "screen_diff_pct": 18.4,
  "image_path": "/tmp/antidive/frame_latest.jpg",
  "ax_tree": [
    { "id": "ax_12", "role": "button", "label": "New Note", "bounds": [260, 42, 32, 28], "enabled": true, "focused": false }
  ]
}
```
*Rule:* `AXSecureTextField` values are stripped in Swift **before** serialization.

### B. Action Command (Python → Swift)
Allowed action tools (filtered to active mode):
- `click`, `double_click`, `right_click` (`target_id` or `[x, y]`)
- `type_text` (`text`, `target_id?`)
- `press_key` (`keys`, e.g., `["cmd", "n"]`)
- `scroll` (`dx`, `dy`, `at?`)
- `focus_app` (`app_name`)
- `highlight_overlay` (`bounds`, `label`, `style`) — teaching mode
- `request_confirmation` (`action_summary`, `risk_reason`)
- `ask_user` (`question`)
- `finish` (`summary`)

### C. Action Result (Swift → Python)
```json
{
  "step": 4,
  "status": "ok",
  "window_changed": false,
  "screen_diff_pct": 18.4,
  "aborted_by_user": false,
  "error": null
}
```

## 5. Failure Handling & Safety Controls
- **Kill switch:** Independent high-priority Swift event tap / hotkey listener cancels in-flight queue and sends `abort` signal immediately.
- **Dry-run mode:** Checked at the very top of Swift `Executor` before constructing any `CGEvent`.
- **Stall detection:** After 2 consecutive actions with `screen_diff_pct < 1.0` and identical error/state, escalate to Profile B recovery context or ask user.
- **Timeout & step cap:** Default `action_timeout = 5s`, `llm_timeout = 20s`, `max_steps = 15`.
- **Untrusted content:** All `ax_tree` and window metadata fenced inside `<untrusted_screen_data>` per [../CONTEXT_ENGINEERING.md](../CONTEXT_ENGINEERING.md).

## 6. Least-Privilege Permissions & Secrets
- **Screen Recording:** Capture active display/window only while a session is running.
- **Accessibility:** Read pruned AX tree and send `CGEvent` actions only during active non-dry-run tasks.
- **Input Monitoring:** Detect double-`Esc` and mouse override only.
- **Microphone:** Requested only when user enables Phase 2 voice mode.
- **Secrets:** Provider API keys stored in **macOS Keychain**; never written to disk config or prompt context.

---

**Gate 2:** Choose **Option A** or **Option B**, and approve this design?
