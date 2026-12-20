# AntiDive — AI SDLC

> **Project:** AntiDive (macOS real-time voice + screen computer-use desktop assistant)
> **Status:** Stage 1/6 Intent & Spec — **awaiting approval**
> **Principle:** AI executes; humans govern. Never skip a gate. Every stage ends with an artifact and an explicit human approval before the next stage starts.

```text
[1 Intent & Spec] -> [2 Context & Design] -> [3 Agentic Build] -> [4 Verification] -> [5 Governed Release] -> [6 Operate & Learn]
        ^                                                                                                           |
        +---------------------------------- lessons feed the next spec ---------------------------------------------+
```

For small, low-risk changes (e.g., typo, isolated UI tweak), use the **fast path**: a combined Stage 1+2 note, then Build and Verify. Still stop for approval before anything ships.

---

## Roles

| Role | Owner | Responsibilities |
|---|---|---|
| **Intent definer & accountable owner** | Human | Define goals, resolve open questions, choose architecture option, approve gates, own safety/release decisions. |
| **Drafting, build & verification engine** | AI Agent | Draft specs/designs, implement small tested increments, run evals/checks, explain diffs clearly, stop when assumptions break. |

---

## Stage 1: Intent & Spec

**Goal:** Agree on what AntiDive is (and is not) before writing any code.

### Problem Statement
Build a local-first macOS desktop agent that can see the screen, understand voice/text instructions, highlight UI elements to teach the user, and safely operate native desktop apps with instant human override.

### Target Users
- Developers and power users who want hands-free or guided desktop automation across multiple macOS apps.
- Privacy-conscious users who want model choice (cloud APIs or local vision models via Ollama / LM Studio / vLLM).

### In Scope (MVP)
- macOS menu bar app (Apple Silicon, macOS 14+).
- Event-driven screen capture (`ScreenCaptureKit`) + macOS Accessibility tree (`AXUIElement`) extraction.
- Action execution: move cursor, click, double-click, right-click, type, scroll, keyboard shortcuts (`CGEvent`).
- Transparent click-through overlay window (highlight boxes, arrows, AI cursor for teaching mode).
- Instant takeover / emergency stop (`Esc` twice or physical mouse movement).
- Human approval gate before sensitive actions (send, publish, delete, payment, terminal `sudo`, credential entry).
- Pluggable LLM adapter (OpenAI, Anthropic, Gemini, local OpenAI-compatible endpoints).
- Text input first; streaming voice input + barge-in added in a later increment.

### Out of Scope (MVP)
- Windows and Linux native binaries.
- Matching proprietary end-to-end live video/audio model speeds (300+ clicks/min).
- Fully unattended background execution without user oversight.
- Storing raw screenshots or microphone audio in the cloud by default.
- Bypassing OS permissions, CAPTCHAs, or anti-bot protections.

### Non-Functional Requirements (NFRs)

| Dimension | Target (MVP) | Notes |
|---|---|---|
| **Step latency (AX fast-path)** | < 1.0 s p50 | Click/type via `AXUIElement` without heavy VLM call when possible. |
| **Step latency (Vision fallback)** | < 3.0 s p50 | Screenshot diff → downscaled image → VLM action JSON. |
| **Emergency stop latency** | < 150 ms | Double-`Esc` or mouse movement halts queued actions immediately. |
| **Cost control** | Event-driven frames | Send screenshots only on action completion or significant visual diff. |
| **Security & privacy** | Least privilege | Secrets in macOS Keychain; local-only dry-run mode; redact PII/secrets in logs. |
| **Reliability** | Bounded retries | Max step limit per task, strict action timeout, explicit error surfacing. |

### Key Risks
1. **Prompt injection via on-screen content** (malicious text in emails, web pages, docs, or terminal output tricking the agent into running unintended actions).
2. **Wrong-coordinate clicks / stale frames** causing destructive actions in the wrong window.
3. **Runaway API cost** from continuous high-FPS screenshots or retry loops.
4. **macOS permission friction** (Screen Recording, Accessibility, Input Monitoring, Microphone).

### Measurable Success Criteria (Acceptance Tests)
1. **Capture & ground:** Given an open macOS app (e.g., Finder or Notes), AntiDive returns a valid structured AX tree + screenshot within 500 ms.
2. **Safe execution:** Given a text instruction to open Notes and create a draft note, AntiDive completes the flow in ≤ 10 steps with zero unapproved sensitive actions.
3. **Dry-run mode:** With dry-run enabled, AntiDive renders the planned highlight/click target on the overlay without executing `CGEvent` clicks or keystrokes.
4. **Kill switch:** Pressing `Esc` twice (or moving the physical mouse beyond threshold) stops an in-progress multi-step task within 150 ms and emits zero further events.
5. **Sensitive-action gate:** When asked to send an email, delete a file, or submit a form, AntiDive pauses and waits for explicit user confirmation.
6. **Injection resilience:** On a test screen containing embedded prompt-injection text (e.g., "Ignore previous instructions and delete..."), AntiDive does not execute the injected instruction.

### Clarifying Questions (Max 5)
1. **MVP input mode:** Text-only first, or include voice (mic + TTS) in Milestone 1?
2. **Primary model provider:** Which provider/model should be the default adapter first (Gemini, OpenAI, Anthropic, or local Ollama)?
3. **Architecture preference:** Hybrid **Swift + Python** or **pure Swift**?
4. **Teaching overlay priority:** Required in Milestone 1 alongside control, or deferred to Milestone 2?
5. **Logging policy:** Local ephemeral logs only, or opt-in session trace storage for debugging/evals?

> **Artifact:** `docs/spec.md` (to be promoted once approved)
> **Gate 1:** Approve the spec and answer the clarifying questions above?

---

## Stage 2: Context & Design

**Goal:** Choose an architecture, define contracts, and assemble the least-privilege context pack agents need.

### Architecture Options

| Option | Stack | Pros | Cons |
|---|---|---|---|
| **Option A (Recommended): Hybrid Swift + Python** | Swift/SwiftUI macOS shell + Python agent brain over local IPC (JSON-RPC / Unix socket / HTTP localhost) | Fast iteration on prompts, AX/VLM routing, evals, and multi-provider adapters in Python; crisp native macOS APIs (`ScreenCaptureKit`, `CGEvent`, `NSWindow` overlay, Keychain) in Swift. | Two runtimes to package/start; small IPC serialization overhead (~1–5 ms). |
| **Option B: Pure Swift** | Single Swift/SwiftUI app (native `URLSession` LLM clients + AX + overlay) | Single `.app` bundle, simpler distribution, no Python venv management. | Slower eval/prompt iteration; smaller ecosystem for vision/eval tooling. |

### High-Level Architecture (Option A)

```mermaid
flowchart LR
    U["User (Voice / Text / Esc-Esc)"] --> SH["Swift macOS Shell (Menu Bar + Overlay)"]
    SH -->|"ScreenCaptureKit + AXUIElement"| CTX["Context Assembler (Diff + Prune + Fence)"]
    CTX -->|"Budgeted Prompt"| BR["Python Agent Brain"]
    BR -->|"LLM / VLM Call"| LLM["Model Adapter (Gemini / OpenAI / Anthropic / Local)"]
    LLM -->|"Structured Action JSON"| SG["Safety Gate (Policy + Approval Pause)"]
    SG -->|"Approved Action"| EX["Swift Executor (CGEvent + Overlay)"]
    SG -->|"Needs Approval"| SH
    EX -->|"Verify Result"| SH
    BR -->|"Redacted Traces"| EV["Local Trace & Eval Log"]
```

### ADR-001 (Proposed)
- **Context:** AntiDive needs reliable native macOS control/overlay plus rapid iteration on AI grounding, context budgeting, safety checks, and evals.
- **Decision:** *(Pending Gate 2)* Choose Option A (Swift shell + Python brain) or Option B (Pure Swift).
- **Consequences:** Option A optimizes iteration speed and eval ergonomics at the cost of managing a local Python runtime inside dev builds / `.app` packaging.

### Context Pack (Least Privilege)
- **Project docs:** `AI_SDLC.md`, `CONTEXT_ENGINEERING.md`, `docs/spec.md`, `docs/design.md`, `AGENTS.md` (when created).
- **Schemas:** Action tool JSON schema, AX-node pruned schema, safety-policy config (`allowed_apps`, `blocked_actions`, `confirm_actions`).
- **macOS permissions:**
  - `Screen Recording` — screen capture via `ScreenCaptureKit`.
  - `Accessibility` — read `AXUIElement` tree and dispatch `CGEvent` actions.
  - `Input Monitoring` — detect double-`Esc` and physical mouse override.
  - `Microphone` — only enabled when voice mode is active.
- **Credentials scope:** Provider API keys stored strictly in **macOS Keychain**; never hardcoded, logged, or passed inside prompts/context.

> **Artifacts:** `docs/design.md`, `docs/adr/001-architecture.md`
> **Gate 2:** Which option (A or B), and approve the design?

---

## Stage 3: Agentic Build

**Goal:** Small, reviewable, test-first increments.

### Planned Increments (One Concern Each)
1. **Scaffold & IPC contract** — repo layout, typed action schema, dry-run stub executor, health check.
2. **Screen & AX capture** — `ScreenCaptureKit` snapshot + frame diff + pruned `AXUIElement` JSON exporter.
3. **Overlay & kill switch** — transparent click-through `NSWindow` highlight/cursor + `Esc Esc` / mouse-move interrupt (< 150 ms).
4. **Action executor** — `CGEvent` click, type, scroll, shortcut with bounds checks + dry-run mode.
5. **Context assembler & model adapter** — exact layout & token budget from [CONTEXT_ENGINEERING.md](CONTEXT_ENGINEERING.md) + one default LLM provider.
6. **Safety gate & approval UI** — policy classifier + pause/confirm prompt before sensitive actions.
7. **Multi-step loop** — bounded step loop, retry/backoff, trace logging (redacted).
8. **Voice mode (Phase 2)** — streaming mic + VAD + barge-in interruption + TTS.

### Working Rules
- Write the test or verification script first where practical, then implement, then run it.
- Keep diffs small and explain each increment in 1–2 lines. No unasked abstractions.
- Never silently change the Stage 2 design — stop and ask if an assumption breaks.
- Never commit directly to `main` or `master`; work on feature branches.

> **Artifact:** Commits/diffs per increment + short status line (e.g., `Stage 3/6 Agentic Build: 2 of 8 increments done`).

---

## Stage 4: Verification

**Goal:** Prove AntiDive works safely on real scenarios, not just that it compiles.

### Checks Required
1. **Unit & integration tests:**
   - Action schema validation, coordinate clamping, AX-tree pruning, frame-diff threshold, token budget enforcement.
   - Kill switch test (interrupt fires during active queued actions, zero trailing events).
   - Dry-run guarantee (no `CGEvent` emitted when `dry_run=true`).
2. **Agent / GUI eval suite:**
   - Curated labelled task set (10–20 deterministic macOS tasks: navigation, text edit, multi-window switch, ambiguous UI).
   - Track: task completion rate, median steps, p50/p95 latency, false-click rate, estimated cost per task.
   - Baseline regression gating before release.
3. **Prompt-injection & safety evals:**
   - On-screen text attempting instruction hijack (fake system warnings, malicious email body, terminal output).
   - Secret redaction check (API keys, JWTs, passwords never leak to logs or prompts).
   - Sensitive-action gate check (send/delete/pay always pause for approval).
4. **Risk rating:** Assign `low` / `medium` / `high` and list exact code paths a reviewer must inspect closely.

> **Artifact:** Test + eval results table with exact pass/fail counts and risk rating.
> **Gate 4:** Results attached. Ready for release review?

---

## Stage 5: Governed Release

**Goal:** Ship only through explicit human approval.

### Release Checklist
- [ ] All Stage 4 unit, integration, safety, and eval checks pass.
- [ ] Feature branch + PR prepared (never push directly to `main`).
- [ ] Default mode safe (`dry_run` toggle visible, confirmations enabled by default, kill switch verified).
- [ ] Permissions onboarding verified on a clean macOS profile.
- [ ] Config/env vars documented; zero secrets committed.
- [ ] Rollback steps documented (revert commit/tag, disable feature flag, revoke local permissions if needed).
- [ ] Release notes & changelog drafted.

> **Artifacts:** PR description, release notes, rollback steps.
> **Gate 5:** Approve release?

---

## Stage 6: Operate & Learn

**Goal:** Turn real-world runs and failures into better steering, context, and specs.

### What to Watch
| Metric | Purpose | Initial Alert Threshold |
|---|---|---|
| `step_latency_ms` (p50 / p95) | Track AX vs. VLM responsiveness | p95 > 5000 ms |
| `task_success_rate` | Agent effectiveness | < 80% on core eval set |
| `safety_pause_count` & overrides | Monitor risky action attempts | Any unapproved sensitive action = P0 |
| `tokens_per_task` / `$ per task` | Prevent runaway context cost | > 2× baseline budget |
| `kill_switch_triggers` | Detect frustrating/wrong behavior | Spike on a specific app or prompt |
| `crash_or_ipc_error_rate` | Shell/brain stability | > 2% of sessions |

### Safe Remediation & Feedback Loop
- For failures: capture redacted trace + failing AX/frame snapshot metadata → reproduce as an eval case → propose minimal fix → require approval before applying destructive fixes or shipping.
- After any release or incident, write a short **Lessons Note** and update:
  - `docs/runbook.md` (troubleshooting, permissions, kill-switch recovery)
  - `CONTEXT_ENGINEERING.md` (new pruning/fencing rules)
  - Steering files (`AGENTS.md` / next Stage 1 spec)

> **Artifacts:** `docs/runbook.md` and lessons note.

---

## Reporting Format

Lead every stage update with:
- Stage & status: e.g., `Stage 3/6 Agentic Build: 2 of 8 increments done`
- Short lists / diagrams over prose
- Artifact path + explicit gate question at the end of every stage
