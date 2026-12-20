# Agent Brief: AGY (Antigravity) — Architect & Orchestrator

> **Role:** Lead Architect, Integrator, Contract Owner & macOS Shell Builder
> **Status:** Active — Increment 1 scaffold complete on branch `feat/inc1-agy-scaffold`
> **Master split:** [../../AGENT_SPLIT.md](../../AGENT_SPLIT.md) · **Workflow:** [../../AI_SDLC.md](../../AI_SDLC.md)

---

## Strict File Ownership
**May create/edit:**
- Root docs: `README.md`, `TODO.md`, `AI_SDLC.md`, `CONTEXT_ENGINEERING.md`, `AGENTS.md`, `AGENT_SPLIT.md`, `docs/`
- Shared contracts: `schemas/*.json`
- Python core scaffold: `brain/pyproject.toml`, `brain/antidive_brain/{__init__,__main__,models,ipc_server}.py`
- macOS Swift shell: `macos/`

**Must NOT edit (while delegated):**
- Codex modules: `brain/antidive_brain/{ax_pruner,redactor,safety_gate,context_assembler,frame_diff,agent_loop}.py`, `brain/antidive_brain/adapters/`
- Copilot tests: `brain/tests/`, `macos/Tests/`, `evals/`

---

## Completed Work (Increment 1)
- [x] Created full AI SDLC, Context Engineering, TODO, Spec, Design, ADR-001, Evals, Release Checklist, Runbook docs
- [x] Initialized git repo on branch `feat/inc1-agy-scaffold` with `.gitignore`
- [x] Defined shared contracts: `schemas/snapshot.schema.json`, `schemas/action.schema.json`, `schemas/safety_policy.json`
- [x] Built & hardened Python 3.9+ stdlib core scaffold: `models.py`, `ipc_server.py`, `__init__.py`, `__main__.py`, `pyproject.toml` (strict schema parity, finite checks, `dry_run` IPC enforcement)
- [x] Scaffolded macOS Swift shell skeleton in `macos/Package.swift` and `macos/Sources/` (uncompiled pending Xcode Command Line Tools)
- [x] Created live multi-agent sync board in [SYNC_STATUS.md](SYNC_STATUS.md)

## Assigned Next Tasks
1. Review & approve any contract change requests from Codex or Copilot.
2. Wire Codex's `agent_loop`, `safety_gate`, `context_assembler`, and `redactor` into `ipc_server.py` once delivered.
3. Compile & verify `macos/Sources/` Swift shell once Xcode Command Line Tools (`xcode-select --install`) are installed.
4. Run final Stage 4 verification gate with Copilot's test results before proposing Stage 5 PR.
