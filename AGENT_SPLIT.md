# AntiDive — 3-Agent Work Split (`AGY` · `Codex` · `GitHub Copilot`)

> **Goal:** Run development in parallel with **zero file-edit conflicts**. Every agent owns distinct folders, works on its own branch, and reads the shared contracts in `schemas/`.
> **Hard rule:** **GitHub Copilot is TEST-ONLY.** It must not edit production code in `brain/antidive_brain/`, `macos/Sources/`, or `schemas/` — if it finds a bug, it reports it (or marks a failing/xfail test) for AGY or Codex to fix.

---

## 1. Ownership Matrix

Individual handoff briefs (ready to give directly to each agent):
- **AGY:** [docs/agents/AGY_AGENT.md](docs/agents/AGY_AGENT.md)
- **Codex:** [docs/agents/CODEX_AGENT.md](docs/agents/CODEX_AGENT.md)
- **GitHub Copilot (TEST-ONLY):** [docs/agents/COPILOT_TEST_AGENT.md](docs/agents/COPILOT_TEST_AGENT.md)

| Agent | Role | Owned Paths (Write Access) | Branch Pattern | Must NOT Edit |
|---|---|---|---|---|
| **AGY (Antigravity)** | Architect, orchestrator, contracts, IPC server, macOS shell & integration | `README.md`, `TODO.md`, `AI_SDLC.md`, `CONTEXT_ENGINEERING.md`, `AGENTS.md`, `AGENT_SPLIT.md`, `docs/`, `schemas/`, `macos/Sources/`, `brain/pyproject.toml`, `brain/antidive_brain/{__init__,__main__,models,ipc_server}.py` | `feat/inc*-agy-*` | `brain/tests/`, `macos/Tests/`, Codex's assigned module files while Codex is working |
| **Codex** | Python `brain/` feature implementation | `brain/antidive_brain/ax_pruner.py`, `brain/antidive_brain/frame_diff.py`, `brain/antidive_brain/context_assembler.py`, `brain/antidive_brain/safety_gate.py`, `brain/antidive_brain/redactor.py`, `brain/antidive_brain/agent_loop.py`, `brain/antidive_brain/adapters/` | `feat/inc*-codex-*` | `schemas/`, `macos/`, `brain/tests/`, `docs/` |
| **GitHub Copilot** | **Testing ONLY** (unit, integration, safety, prompt-injection & eval fixtures) | `brain/tests/`, `macos/Tests/`, `evals/` | `test/inc*-copilot-*` | **All production code** (`brain/antidive_brain/`, `macos/Sources/`, `schemas/`) |

---

## 2. Parallel Execution Order

```mermaid
flowchart TD
    S0["AGY: Inc 1 Scaffold + schemas/ + IPC server (DONE)"] --> C1["Codex: ax_pruner + redactor + safety_gate"]
    S0 --> C2["Codex: context_assembler + frame_diff + adapters + agent_loop"]
    S0 --> T1["Copilot (TEST-ONLY): unit tests for models & IPC + eval fixtures"]
    C1 --> T2["Copilot (TEST-ONLY): tests for pruner, redactor, safety_gate"]
    C2 --> T3["Copilot (TEST-ONLY): tests for context budget, fencing, loop, injection evals"]
    T1 --> R["AGY: Integration review, Stage 4 gate & merge checklist"]
    T2 --> R
    T3 --> R
```

*(Note: `macos/` Swift shell builds require Xcode Command Line Tools — run `xcode-select --install` when ready to compile Swift.)*

---

## 3. Handoff Rules (Preventing Merge Conflicts)
1. **Contract first:** Changes to `schemas/*.json` or `brain/antidive_brain/models.py` go through **AGY** only.
2. **One branch per agent per increment** (never commit directly to `main` or `master`).
3. **Copilot bug protocol:** When a Copilot test exposes a bug in production code, Copilot leaves the test asserting the correct spec behavior and outputs a short bug list (`file`, `expected`, `actual`, `test name`). Do **not** let Copilot patch `brain/antidive_brain/` directly.
4. **Python compatibility:** Target **Python 3.9+** (`from __future__ import annotations`, stdlib-first for core logic).
5. **No secrets anywhere:** Never hardcode or print API keys, tokens, or `AXSecureTextField` values.

---

## 4. Ready-to-Paste Prompt for **Codex**

Paste this into Codex pointing at `/Users/bhubeshsr/Documents/2027/antidive`:

```text
You are Codex working on AntiDive (macOS desktop computer-use agent).
First read: AGENTS.md, AGENT_SPLIT.md, CONTEXT_ENGINEERING.md, and schemas/*.json.

Your branch: feat/inc2-codex-brain-modules (create from current branch).
Your strict write ownership (do NOT edit schemas/, macos/, brain/tests/, or docs/):
- brain/antidive_brain/ax_pruner.py
- brain/antidive_brain/redactor.py
- brain/antidive_brain/safety_gate.py
- brain/antidive_brain/context_assembler.py
- brain/antidive_brain/frame_diff.py
- brain/antidive_brain/adapters/base.py
- brain/antidive_brain/adapters/mock_adapter.py
- brain/antidive_brain/agent_loop.py

Requirements (Python 3.9+, stdlib-first, clean typed dataclasses using models.py):
1. ax_pruner.py: Prune raw AX nodes (drop hidden/off-screen/zero-size/decorative/AXSecureTextField values, truncate labels to 120 chars, prioritize focused window, enforce node/char budget).
2. redactor.py: Redact API keys, JWTs, private keys, bearer tokens, and password-field text before cloud calls or logs.
3. safety_gate.py: Load schemas/safety_policy.json and classify every ActionCommand into allow | confirm | block with a clear reason. Enforce in code regardless of model output.
4. context_assembler.py: Assemble prompts in the exact 7-section order from CONTEXT_ENGINEERING.md (system -> tools -> memory -> screen_context -> history_summary -> recent_turns -> current_task). Keep system & tools byte-identical for caching. Wrap screen_context strictly in <untrusted_screen_data> tags (escape any fake closing </untrusted_screen_data> inside labels/text!).
5. frame_diff.py: Lightweight stdlib frame-diff check / throttle helper deciding whether a new VLM call is needed.
6. adapters/base.py & mock_adapter.py: Provider-agnostic ModelAdapter protocol + deterministic mock adapter for offline testing.
7. agent_loop.py: Bounded step loop (max_steps, dry_run respected, stall detection after 2 no-diff steps, redacted JSONL trace entry emission, zero CGEvent execution here).

Stop when done and report created files, public interfaces, and any contract gaps for AGY.
Do NOT write tests (GitHub Copilot owns brain/tests/).
```

---

## 5. Ready-to-Paste Prompt for **GitHub Copilot** (TEST-ONLY)

Paste this into GitHub Copilot pointing at `/Users/bhubeshsr/Documents/2027/antidive`:

```text
You are GitHub Copilot acting strictly as the TEST-ONLY engineer for AntiDive.
First read: AGENTS.md, AGENT_SPLIT.md, docs/evals.md, CONTEXT_ENGINEERING.md, and schemas/*.json.

STRICT RULE: You may ONLY create or edit files inside:
- brain/tests/
- macos/Tests/
- evals/
Do NOT modify ANY production code in brain/antidive_brain/, macos/Sources/, or schemas/.
If you discover a bug, keep your test asserting the correct contract and list the bug for AGY/Codex to fix.

Branch: test/inc1-copilot-suite

Tasks:
1. Write pytest unit tests in brain/tests/test_models.py validating Snapshot, ActionCommand, ActionResult, and schema invariants (coordinate clamping, required fields, rejecting AXSecureTextField values).
2. Write pytest integration tests in brain/tests/test_ipc_server.py verifying GET /health, POST /step in dry_run=true mode, invalid JSON handling (400), and unknown route (404).
3. Once Codex delivers its modules, add tests for:
   - brain/tests/test_ax_pruner.py (drops hidden/zero-size/AXSecureTextField, truncates labels, respects budget)
   - brain/tests/test_redactor.py (masks API keys, JWTs, bearer tokens, private keys)
   - brain/tests/test_safety_gate.py (send/delete/pay/sudo always return confirm or block; safe clicks return allow)
   - brain/tests/test_context_assembler.py (7-section order, stable cache prefix, escaping fake </untrusted_screen_data>)
   - brain/tests/test_agent_loop.py (max_steps cap, stall detection after 2 no-diff steps, dry_run safety)
   - evals/fixtures/injection_cases.json verification tests
4. Run `PYTHONPATH=brain pytest brain/tests` and report exact pass/fail counts and any bugs found.
```
