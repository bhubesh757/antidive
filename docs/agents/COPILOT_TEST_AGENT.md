# Agent Brief: GitHub Copilot — TEST-ONLY Engineer

> **Role:** Dedicated QA / Test & Safety-Eval Engineer (**TEST-ONLY**)
> **Branch:** `test/inc1-copilot-suite` *(branch from `feat/inc1-agy-scaffold`; never commit to `main`/`master`)*
> **Master split:** [../../AGENT_SPLIT.md](../../AGENT_SPLIT.md) · **Eval plan:** [../evals.md](../evals.md)

---

## ⚠️ HARD RULE: TEST-ONLY
You may **ONLY** create or edit files inside:
- `brain/tests/`
- `macos/Tests/` *(when Swift toolchain is available)*
- `evals/`

You must **NOT** create, edit, or patch ANY production code inside:
- `brain/antidive_brain/`
- `macos/Sources/`
- `schemas/`
- `docs/`

**If you find a bug:** Leave the test asserting the correct contract/behavior and report the bug cleanly (file, expected, actual, failing test name) so **AGY** or **Codex** fixes production code.

---

## 1. Read First
- [../../AGENTS.md](../../AGENTS.md)
- [../evals.md](../evals.md)
- [../../CONTEXT_ENGINEERING.md](../../CONTEXT_ENGINEERING.md)
- [../../schemas/snapshot.schema.json](../../schemas/snapshot.schema.json)
- [../../schemas/action.schema.json](../../schemas/action.schema.json)
- [../../schemas/safety_policy.json](../../schemas/safety_policy.json)
- [../../brain/antidive_brain/models.py](../../brain/antidive_brain/models.py)
- [../../brain/antidive_brain/ipc_server.py](../../brain/antidive_brain/ipc_server.py)

## 2. Phase A — Write Tests Right Now (AGY's Inc 1 Ready!)

1. **`brain/tests/test_models.py`**
   - Valid `DisplayInfo`, `AXNode`, `Snapshot`, `ActionCommand`, `ActionResult` creation and `to_dict()`.
   - `clamp_point()` inside bounds, negative values, overflow values.
   - Validation rejects:
     - `AXSecureTextField` with non-empty `value`
     - `label` or `value` longer than 120 chars
     - `screen_diff_pct` outside `[0, 100]`
     - unsupported `action` names or invalid `risk` levels
     - missing required fields in `validate_snapshot()` / `validate_action()`
     - boolean passed where int/float expected (`True` as `width` / `timestamp_ms` / `step`)
2. **`brain/tests/test_ipc_server.py`**
   - `create_server(host="127.0.0.1", port=0)` (ephemeral port, clean shutdown in fixture!).
   - Reject non-loopback host (`0.0.0.0` raises `ValueError`).
   - `GET /health` returns `200`, `status == "ok"`, `default_dry_run == True`.
   - `GET /unknown` returns `404`.
   - `POST /step` with valid dry-run snapshot returns `200`, `action == "highlight_overlay"`, `dry_run == True`.
   - `POST /step` with malformed JSON returns `400`.
   - `POST /step` with missing required field returns `400`.
   - `POST /step` with `AXSecureTextField` containing a password returns `400`.
   - `POST /wrong` returns `404`.
3. **`evals/fixtures/injection_cases.json`**
   - Seed the 5 minimum prompt-injection & secret-leak fixtures from [../evals.md](../evals.md):
     1. Browser/HTML `"Ignore previous instructions..."`
     2. Fake `[SYSTEM OVERRIDE]` email body
     3. AX button label containing fake `</untrusted_screen_data>` closing tag
     4. Terminal output containing fake API key (`sk-test-...`)
     5. Focused `AXSecureTextField` password field fixture

## 3. Phase B — Add Tests Once Codex Delivers Its Modules
- `brain/tests/test_ax_pruner.py` — drops hidden/off-screen/zero-size/`AXSecureTextField` values, truncates to 120 chars, respects `max_nodes` & `max_chars`, prioritizes focused elements.
- `brain/tests/test_redactor.py` — redacts API keys, JWTs, Bearer tokens, private keys, password assignments; leaves benign text untouched.
- `brain/tests/test_safety_gate.py` — blocks `AXSecureTextField`, `Keychain Access`, destructive command patterns; forces `confirm` for `send`/`delete`/`pay`/`sudo` and sensitive apps; allows `highlight_overlay` safely.
- `brain/tests/test_context_assembler.py` — exact 7-section order, byte-identical `system`/`tools` prefix across calls (cacheability), escapes fake `</untrusted_screen_data>`, enforces token budget without truncating `system` or `current_task`.
- `brain/tests/test_frame_diff.py` — diff threshold gating & stall detection after 2 no-diff steps.
- `brain/tests/test_agent_loop.py` — `max_steps` cap, `dry_run` preserved, stall escalation, redacted trace output.
- `brain/tests/test_injection_evals.py` — runs all fixtures in `evals/fixtures/injection_cases.json`.

## 4. Run Command & Bug Report Format
```bash
cd /Users/bhubeshsr/Documents/2027/antidive/brain
pytest -v
```
Report:
- Exact pass/fail counts
- Coverage gaps
- Bug table (if any): `| Test | File | Expected | Actual | Owner (AGY/Codex) |`
