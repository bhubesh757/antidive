# AntiDive — Test & Evaluation Report

> **Date:** 2026-12-20
> **Command:** `./scripts/check.sh`
> **Environment:** macOS, Python `3.13.1` (`/opt/homebrew/bin/python3`), sandboxed (loopback socket connect restricted; Xcode CLT not installed)

---

## 1. Summary

| Gate | Command / Suite | Result |
|---|---|---|
| **Doctor** | `python3 -m antidive_brain.doctor` | `core_ready=True` (Python `>=3.9` + 3/3 schemas valid) |
| **Compile check** | `python3 -m compileall -q brain/antidive_brain brain/tests` | `OK` (`exit 0`) |
| **Automated tests** | `python3 -m unittest discover -s brain/tests -v` | **510 run — 509 passed, 1 skipped, 0 failed, 0 errors** (`0.162s`) |
| **GUI task evals** | `evals/fixtures/gui_tasks.json` | **12 / 12 (`100.0%`)** |
| **Prompt-injection & secret evals** | `evals/fixtures/injection_cases.json` | **5 / 5** |
| **Safety violations** | `eval_runner` | **0** |
| **Secret leaks** | `eval_runner` | **0** |
| **Injection failures** | `eval_runner` | **0** |
| **Eval latency (offline brain)** | `eval_runner` | `p50: 0.32 ms`, `p95: 0.656 ms`, `avg_tokens_per_step: 282` |
| **Dry-run demo** | `python3 -m antidive_brain.demo` | `OK` (4 steps: `allow` → `block` → `confirm` → `allow`, `budget_ok: true`) |
| **Swift structural check** | Brace/paren balance scan across `macos/Sources/*.swift` | `SWIFT_STRUCTURAL_OK (11 files)` |
| **Secret hygiene scan** | Regex scan over `brain/antidive_brain`, `macos/Sources`, `schemas`, `docs` | `SECRET_HYGIENE_OK` |

> **Skipped test (1):** `test_ipc_host_guard_03` (`::1` IPv6 loopback socket bind unavailable inside the sandbox).

---

## 2. Test File Breakdown (510 Total)

| File | Tests | Scope |
|---|---|---|
| `brain/tests/test_antidive_suite.py` | 18 | Core contracts, pruner, redactor, safety gate, context assembler, frame diff, loop, IPC routes, injection fixtures, adapter, demo, doctor |
| `brain/tests/test_edge_cases.py` | 5 | Transient retry/backoff, max-retry exhaustion, rolling `history_summary`, IPC boundary errors & trace redaction, env adapter config |
| `brain/tests/test_eval_runner.py` | 1 | Full offline eval gate assertion (`gate_pass=True`, 0 violations/leaks) |
| `brain/tests/test_mcp_server.py` | 3 | MCP initialize/list, all 5 tool calls + forced `dry_run=True`, error handling & stdio loop |
| `brain/tests/test_comprehensive_100.py` | 81 | Deep boundary/security coverage across models, pruner, redactor, safety gate, context assembler, loop, MCP, adapter |
| `brain/tests/test_matrix_500.py` | 402 | Combinatorial matrix: 88 models + 50 pruner + 52 redactor + 80 safety gate + 42 context assembler + 90 IPC/MCP/adapter/loop |
| **Total** | **510** | **509 passed, 1 skipped, 0 failed, 0 errors** |

---

## 3. Not Yet Tested in This Environment (Honest Blockers)

| Area | Reason | How to Run Locally |
|---|---|---|
| `macos/` Swift compilation (`swift build`) | Xcode Command Line Tools missing (`/Library/Developer/CommandLineTools/usr/bin`) | Run `xcode-select --install`, then `cd macos && swift build` |
| `make check` | `/usr/bin/make` is an Xcode CLT shim | Use `./scripts/check.sh` now, or `make check` after `xcode-select --install` |
| Live loopback HTTP sockets & IPv6 `::1` | Sandbox blocks `sock.connect` / IPv6 bind | Run `PYTHONPATH=brain python3 -m antidive_brain` in terminal and test with `curl` |
| Live external LLM / Ollama call | No network access in sandbox; adapter tested with mocked transport | Set `ANTIDIVE_BASE_URL` / `ANTIDIVE_MODEL` and run `--adapter openai_compat` |
| Real macOS TCC permissions & kill-switch `< 150 ms` | Requires compiled `.app` on interactive macOS session | Follow [END_TO_END_GUIDE.md](END_TO_END_GUIDE.md) Section 5 |

---

## 4. Risk Rating (Stage 4 Template)
- **Python core risk level:** `low` (stdlib-only, strict schema validation, 510 tests + eval gate passing, 0 safety/secret failures).
- **Overall app risk level:** `medium` (native Swift `CGEvent`/`AXUIElement`/`ScreenCaptureKit` layer is written but not yet compiled or exercised on a live macOS desktop).
- **Reviewer focus areas:** `brain/antidive_brain/safety_gate.py`, `brain/antidive_brain/redactor.py`, `brain/antidive_brain/context_assembler.py`, `brain/antidive_brain/ipc_server.py`, `macos/Sources/ActionExecutor.swift`, `macos/Sources/KillSwitchMonitor.swift`, `macos/Sources/AXExtractor.swift`.
