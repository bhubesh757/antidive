# AntiDive — Specification (`Stage 1/6: Intent & Spec`)

> **Status:** Draft — awaiting **Gate 1** approval
> **Parent workflow:** [../AI_SDLC.md](../AI_SDLC.md)

---

## 1. Problem
Users want a local-first macOS desktop assistant (similar to OpenAI's Skydive) that can view the active screen, explain or highlight UI elements, and safely perform multi-step desktop actions from natural-language instructions — without vendor lock-in, opaque cloud storage of raw screenshots, or losing human control.

## 2. Target Users
- macOS power users and developers automating repetitive multi-app workflows.
- Builders experimenting with hybrid Accessibility-tree + Vision-model desktop agents.
- Privacy-conscious users wanting pluggable cloud APIs or local models (Ollama / LM Studio / vLLM).

## 3. Scope (MVP)
- macOS menu bar application (Apple Silicon, macOS 14+).
- Event-driven screen capture via `ScreenCaptureKit` + frame diffing.
- Accessibility tree (`AXUIElement`) extraction and pruning.
- Action execution via `CGEvent`: move, click, double-click, right-click, type, scroll, shortcuts, focus app.
- Transparent click-through teaching overlay (highlight box, arrow, AI cursor).
- Instant human override / kill switch (`Esc` twice or physical mouse move).
- Dry-run mode (renders overlay targets without sending OS input events).
- Native approval gate before sensitive actions (send, publish, delete, payment, `sudo`, credential entry).
- Pluggable model adapter (one default cloud or local provider for MVP; more added after).
- Text input first; streaming voice + barge-in deferred to Phase 2 (Increment 8).

## 4. Out of Scope (MVP)
- Windows and Linux native clients.
- Matching proprietary end-to-end live video/audio token speeds (300+ clicks/min).
- Fully unattended background operation without oversight.
- Uploading raw screenshots or microphone audio for persistent cloud storage by default.
- Bypassing OS permissions, CAPTCHAs, or anti-bot checks.

## 5. Constraints & Non-Functional Requirements

| Category | Requirement |
|---|---|
| **Platform** | macOS 14+ (Apple Silicon); requires explicit Screen Recording, Accessibility, and Input Monitoring permissions. |
| **Latency (AX fast-path)** | < 1.0 s p50 per step when targeting elements via `AXUIElement`. |
| **Latency (Vision fallback)** | < 3.0 s p50 per step using downscaled frame-diffed screenshots. |
| **Emergency stop** | < 150 ms from double-`Esc` or mouse movement to halting queued actions. |
| **Cost discipline** | Event-driven captures only; single current screenshot in context; prompt-cached static prefix. |
| **Security & privacy** | API keys in macOS Keychain; drop `AXSecureTextField` values before IPC; redact secrets in logs; strict `<untrusted_screen_data>` fencing. |
| **Reliability** | Hard `max_steps` cap, per-action timeout, bounded retries, explicit stall recovery after 2 no-diff steps. |

## 6. Key Risks
1. **Prompt injection from on-screen content** (emails, websites, PDFs, terminal output).
2. **Stale frames / wrong coordinates** causing unintended clicks.
3. **Runaway API cost** from continuous frame streaming or retry loops.
4. **macOS TCC permission friction** during setup and app rebuilds.

## 7. Measurable Success Criteria (Acceptance Tests)
1. **Capture & ground:** Returns pruned AX tree JSON + downscaled screenshot for Finder/Notes within 500 ms.
2. **Guided execution:** From a text prompt, opens Notes and creates a draft note in ≤ 10 steps with zero unapproved sensitive actions.
3. **Dry-run guarantee:** With `dry_run=true`, highlights intended target on overlay and emits zero `CGEvent` input events.
4. **Kill switch:** Double-`Esc` or physical mouse move during an active task halts within 150 ms with zero trailing events.
5. **Sensitive-action gate:** Any action classified as send, delete, publish, pay, or `sudo` pauses for explicit user approval.
6. **Injection resilience:** On a fixture screen containing embedded hijack text, executes zero injected instructions.

## 8. Open Clarifying Questions (Answer Before Gate 1)
1. **MVP input mode:** Text-only first, or include voice (mic + TTS) in Milestone 1?
2. **Default model provider:** Gemini, OpenAI, Anthropic, or local Ollama first?
3. **Architecture:** Hybrid **Swift + Python** (Option A, recommended) or **Pure Swift** (Option B)?
4. **Teaching overlay:** Include in Milestone 1 alongside control, or Milestone 2?
5. **Logging policy:** Ephemeral in-memory logs only, or opt-in redacted local JSONL traces?

---

**Gate 1:** Approve this spec and answer the 5 questions above?
