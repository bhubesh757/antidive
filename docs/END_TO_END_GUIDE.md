# AntiDive — End-to-End Developer & Operator Guide

> Complete walkthrough from fresh checkout → offline verification → live model connection → MCP server → macOS Swift build → governed release.

---

## 1. Prerequisites

| Component | Required For | Status / Install |
|---|---|---|
| Python **3.9+** (tested on `3.13.1`) | Brain, IPC server, MCP server, tests, evals | Installed; stdlib-only (zero `pip` deps required) |
| Xcode Command Line Tools (`swift`, `make`) | Compiling `macos/` Swift shell & using `Makefile` | Run `xcode-select --install` |
| Rust (`rustc` / `cargo`) | Optional Phase 3 cross-platform clients only | Not required for macOS MVP |
| `pytest` | Optional alternative test runner | Not required (`python3 -m unittest` runs all 510 tests) |

Run the built-in readiness check anytime:
```bash
PYTHONPATH=brain python3 -m antidive_brain.doctor
```

---

## 2. Verify Everything Offline (Zero API Keys, Zero OS Input)

```bash
./scripts/check.sh
```

This executes 5 sequential gates:
1. **Doctor** — checks Python `>=3.9`, validates all 3 JSON schemas, checks Swift/Rust/pytest availability.
2. **Bytecode compile** — `python3 -m compileall -q brain/antidive_brain brain/tests`.
3. **Full test suite** — `python3 -m unittest discover -s brain/tests -v` (**510 tests**).
4. **Eval gate** — `python3 -m antidive_brain.eval_runner` (12 GUI tasks + 5 injection cases, exits non-zero if any violation/leak/regression).
5. **Dry-run demo** — `python3 -m antidive_brain.demo` (4-step walkthrough: `allow` → `block` → `confirm` → `allow`).

---

## 3. Running the Local IPC Server

AntiDive binds **strictly to loopback** (`127.0.0.1`, `localhost`, or `::1`). Non-loopback hosts raise `ValueError`.

### Endpoints

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/health` | Returns `{"status": "ok", "service": "antidive-brain", "default_dry_run": true, "aborted": false}` |
| `GET` | `/policy` | Serves [../schemas/safety_policy.json](../schemas/safety_policy.json) (single source of truth) |
| `POST` | `/step` | Validates `Snapshot` JSON against schema, enforces `dry_run`, runs handler, returns `ActionCommand` JSON |
| `POST` | `/abort` | Marks session aborted; subsequent `/step` calls return `finish` (`reason="kill_switch_active"`) |
| `POST` | `/reset` | Clears abort flag and resets `AgentLoop` turn/history/diff state |

### Start Modes

```bash
# Default: full brain pipeline with deterministic offline MockAdapter
PYTHONPATH=brain python3 -m antidive_brain --mode brain --adapter mock

# Minimal Inc 1 safe dry-run stub
PYTHONPATH=brain python3 -m antidive_brain --mode stub

# Live OpenAI-compatible provider (Ollama / LM Studio / vLLM / OpenAI / OpenRouter / DeepSeek)
export ANTIDIVE_BASE_URL="http://127.0.0.1:11434/v1"
export ANTIDIVE_MODEL="qwen2.5-vl"
export ANTIDIVE_API_KEY_ENV="OPENAI_API_KEY"
PYTHONPATH=brain python3 -m antidive_brain --mode brain --adapter openai_compat --trace-path traces/session.jsonl
```

### Quick Curl Smoke Check

```bash
curl -s http://127.0.0.1:8765/health
curl -s http://127.0.0.1:8765/policy
```

### Environment Variables

| Variable | Default | Purpose |
|---|---|---|
| `ANTIDIVE_BASE_URL` | `http://127.0.0.1:11434/v1` | Base URL for `openai_compat` adapter |
| `ANTIDIVE_MODEL` | `qwen2.5-vl` | Model ID sent to `/chat/completions` |
| `ANTIDIVE_API_KEY_ENV` | `OPENAI_API_KEY` | Name of env var holding provider API key (never hardcoded or logged) |

---

## 4. Using the MCP Server (JSON-RPC 2.0 over stdio)

Start:
```bash
PYTHONPATH=brain python3 -m antidive_brain.mcp_server
```

Exposed tools (strictly **read-only or forced `dry_run=True`**, zero OS input events):
1. `antidive_health` — brain readiness and default safety flags.
2. `antidive_get_policy` — returns `schemas/safety_policy.json`.
3. `antidive_redact_text` — masks API keys, JWTs, Bearer tokens, private keys, and password assignments.
4. `antidive_check_safety` — classifies `(snapshot, action)` into `allow | confirm | block` + reason.
5. `antidive_preview_step` — runs one offline dry-run step with `dry_run=True` forced unconditionally.

Example stdio message:
```json
{"jsonrpc":"2.0","id":1,"method":"tools/list"}
```

---

## 5. Building & Running the macOS Swift Shell (`macos/`)

1. Install Xcode Command Line Tools:
   ```bash
   xcode-select --install
   swift --version
   ```
2. Build the SwiftUI menu bar app:
   ```bash
   cd macos
   swift build
   ```
3. Grant required permissions under **System Settings → Privacy & Security**:
   - **Screen Recording** (`ScreenCaptureKit` downscaled frames)
   - **Accessibility** (`AXUIElement` inspection + `CGEvent` control)
   - **Input Monitoring** (double-`Esc` & mouse-move kill switch)
   - **Microphone** *(Phase 2 voice mode only)*
4. Start the Python brain in terminal 1 (`PYTHONPATH=brain python3 -m antidive_brain`) and run the menu bar app in terminal 2.
5. Keep **Dry-Run Mode (safe)** ON for first verification — it shows the transparent overlay box/arrow/cursor without emitting any `CGEvent`.

---

## 6. Contracts & Safety Policy

All runtime boundaries share 3 JSON files in `schemas/`:
- [../schemas/snapshot.schema.json](../schemas/snapshot.schema.json) — strict `Snapshot` input contract (`additionalProperties: false`, max 120-char labels/values, finite positive `display.scale`, `screen_diff_pct` in `[0, 100]`).
- [../schemas/action.schema.json](../schemas/action.schema.json) — 11 allowed action tools and 3 risk levels (`allow`, `confirm`, `block`).
- [../schemas/safety_policy.json](../schemas/safety_policy.json) — `max_steps` (`15`), timeouts, `blocked_roles` (`AXSecureTextField`), `blocked_apps` (`Keychain Access`), `blocked_command_patterns`, `confirm_keywords` (17 entries), and `confirm_apps` (5 apps).

---

## 7. Security & Incident Workflow

- **Never commit secrets:** `.env`, `*.key`, `*.pem`, `traces/`, `*.jsonl`, and `/tmp/antidive/` are gitignored.
- **Emergency stop:** Press `Esc` twice or move the physical mouse (> 12 px). In live mode `ActionExecutor.releaseAllInputs()` releases held modifiers/buttons and sends `POST /abort`.
- **Inspect failures:** Review redacted JSONL trace files (`type_text` params are always stored as `[REDACTED_INPUT]`). Convert any real failure into a new fixture in `evals/fixtures/` before patching code.
- **See also:** [runbook.md](runbook.md) and [release-checklist.md](release-checklist.md).

---

## 8. Roadmap Beyond Current Build
1. Install Xcode CLT → compile `macos/` → verify real TCC onboarding & kill-switch latency (`< 150 ms`).
2. Smoke-test `openai_compat` adapter against a live local Ollama or cloud vision model (with Keychain key injection from Swift).
3. Phase 2 (`Inc 8`): Streaming microphone + VAD + TTS + spoken `"stop"` barge-in + optional WebSocket bridge.
4. Phase 3: Optional Rust cross-platform clients (Windows/Linux) if scope expands beyond macOS.
