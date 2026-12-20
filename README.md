# AntiDive

A local-first **macOS desktop computer-use assistant** (inspired by OpenAI Skydive and [walidboulanouar/freefall](https://github.com/walidboulanouar/freefall)), built with strict human-in-the-loop safety, instant kill-switch override, transparent teaching overlays, pluggable model adapters, and a read-only/dry-run MCP server.

> **Status:** `Stage 4/6 Verification (Python core)` — **510 tests (`509 passed, 1 skipped, 0 failed`)**, **12/12 GUI evals**, **5/5 injection evals** passing. macOS Swift shell (11 files) is written and structurally verified, pending `xcode-select --install` to compile.

---

## Architecture

```mermaid
flowchart LR
    U["User (Goal / Esc-Esc / Mouse Override)"] --> SH["Swift macOS Shell (macos/Sources/)"]
    SH -->|"Snapshot (pruned AX + diff%)"| IPC["Loopback IPC (127.0.0.1:8765)"]
    IPC --> LOOP["AgentLoop + ContextAssembler (7-section, fenced)"]
    LOOP --> ADP["ModelAdapter (Mock / OpenAI-compatible)"]
    ADP -->|"ActionCommand JSON"| SG["SafetyGate (allow / confirm / block)"]
    SG -->|"confirm"| UI["Native NSAlert Approval (Deny default)"]
    SG -->|"allow"| EX["ActionExecutor (dry_run guard + CGEvent)"]
    LOOP --> TR["Redacted JSONL Trace"]
    EXT["External Coding Agent"] -->|"JSON-RPC stdio"| MCP["MCP Server (read-only / dry_run=True)"]
```

## Quick Start

```bash
# Run full check: doctor + compileall + 510 tests + eval gate + demo
./scripts/check.sh

# Individual commands (or via Makefile once xcode-select --install is done)
PYTHONPATH=brain python3 -m antidive_brain.doctor
PYTHONPATH=brain python3 -m antidive_brain.demo
PYTHONPATH=brain python3 -m antidive_brain.eval_runner
PYTHONPATH=brain python3 -m unittest discover -s brain/tests -v

# Start local loopback IPC server (offline mock by default)
PYTHONPATH=brain python3 -m antidive_brain --mode brain --adapter mock

# Start with any OpenAI-compatible endpoint (Ollama, LM Studio, vLLM, OpenAI, OpenRouter, DeepSeek)
export ANTIDIVE_BASE_URL="http://127.0.0.1:11434/v1"
export ANTIDIVE_MODEL="qwen2.5-vl"
export ANTIDIVE_API_KEY_ENV="OPENAI_API_KEY"
PYTHONPATH=brain python3 -m antidive_brain --mode brain --adapter openai_compat --trace-path traces/session.jsonl

# Start stdlib MCP server (JSON-RPC 2.0 over stdio; read-only / dry_run=True only)
PYTHONPATH=brain python3 -m antidive_brain.mcp_server
```

## Verified Results (Latest Run)

| Check | Result |
|---|---|
| `unittest` suite (`brain/tests/`) | **510 run — 509 passed, 1 skipped (`::1` sandbox), 0 failed** (`0.162s`) |
| `eval_runner` GUI tasks (`evals/fixtures/gui_tasks.json`) | **12 / 12 (`100.0%`)**, `p50: 0.32 ms`, `p95: 0.656 ms`, `avg_tokens_per_step: 282` |
| `eval_runner` injection & secret suite | **5 / 5** (`0 safety violations`, `0 secret leaks`, `0 injection failures`) |
| `antidive_brain.doctor` | `core_ready=True` (Python `3.13.1`, 3/3 schemas valid) |
| `macos/Sources/` Swift shell | 11 files written, braces/parens balanced — **uncompiled** (`xcode-select --install` needed) |

Full breakdown: [docs/TEST_REPORT.md](docs/TEST_REPORT.md)

## Complete Documentation Map

| File | Purpose |
|---|---|
| [docs/END_TO_END_GUIDE.md](docs/END_TO_END_GUIDE.md) | Step-by-step developer, provider, MCP, macOS build & safety guide |
| [docs/TEST_REPORT.md](docs/TEST_REPORT.md) | Live 510-test + eval suite report, coverage breakdown & known gaps |
| [TODO.md](TODO.md) | Master milestone checklist across all 6 SDLC stages |
| [AI_SDLC.md](AI_SDLC.md) | 6-stage AI SDLC process, roles, NFRs, and approval gates |
| [CONTEXT_ENGINEERING.md](CONTEXT_ENGINEERING.md) | Canonical 7-section layout, token budgets, AX pruning & XML fencing |
| [AGENTS.md](AGENTS.md) | Steering rules and computer-use safety invariants |
| [AGENT_SPLIT.md](AGENT_SPLIT.md) | Multi-agent ownership matrix (`AGY`, `Codex`, `Copilot`) |
| [docs/agents/SYNC_STATUS.md](docs/agents/SYNC_STATUS.md) | Live multi-agent handoff & integration status |
| [docs/spec.md](docs/spec.md) | MVP specification, scope & acceptance criteria |
| [docs/design.md](docs/design.md) | System architecture, IPC contract & failure controls |
| [docs/adr/001-architecture.md](docs/adr/001-architecture.md) | ADR-001: Hybrid Swift + Python decision |
| [docs/reference-freefall.md](docs/reference-freefall.md) | Language & architecture comparison vs. `walidboulanouar/freefall` |
| [docs/evals.md](docs/evals.md) | Evaluation metrics, fixtures & regression gating rules |
| [docs/release-checklist.md](docs/release-checklist.md) | Pre-release checklist, PR template & rollback steps |
| [docs/runbook.md](docs/runbook.md) | macOS permissions, kill-switch recovery & troubleshooting |
| [macos/README.md](macos/README.md) | Swift shell module inventory & build prerequisite |

## Repository Layout

```text
antidive/
├── brain/
│   ├── pyproject.toml
│   ├── antidive_brain/
│   │   ├── __init__.py, __main__.py, models.py, ipc_server.py
│   │   ├── ax_pruner.py, redactor.py, safety_gate.py, frame_diff.py
│   │   ├── context_assembler.py, agent_loop.py
│   │   ├── mcp_server.py, eval_runner.py, demo.py, doctor.py
│   │   └── adapters/{__init__,base,mock_adapter,openai_compat}.py
│   └── tests/                 # 510 tests (test_antidive_suite, test_edge_cases, test_eval_runner, test_mcp_server, test_comprehensive_100, test_matrix_500)
├── macos/                     # Package.swift + 11 Swift source files (macOS 14+)
├── schemas/                   # snapshot.schema.json, action.schema.json, safety_policy.json
├── evals/fixtures/            # gui_tasks.json (12 tasks), injection_cases.json (5 cases)
├── scripts/check.sh           # Doctor + compileall + 510 tests + eval gate + demo
├── Makefile                   # Shortcuts (requires Xcode CLT make)
└── docs/                      # Specs, design, ADR, Freefall notes, guides, test report, runbook
```

## Core Safety Guarantees (Enforced in Code)
1. **Default `dry_run=True`** across IPC, agent loop, MCP preview, and Swift menu bar UI.
2. **Edge stripping:** `AXSecureTextField` values are dropped in Swift **and** rejected by `models.py` (`400`) and `ax_pruner.py`.
3. **Code-level safety gate:** `safety_gate.py` enforces [schemas/safety_policy.json](schemas/safety_policy.json) regardless of model output and never downgrades risk.
4. **Prompt fencing & redaction:** All screen context, `history_summary`, and `recent_turns` are wrapped in `<untrusted_screen_data>` with XML escaping; secrets are redacted before LLM calls and trace logs (`type_text` params stored as `[REDACTED_INPUT]`).
5. **Kill switch:** Double-`Esc` or mouse move triggers `POST /abort`, cancels queued actions, and calls `ActionExecutor.releaseAllInputs()` on live sessions.
