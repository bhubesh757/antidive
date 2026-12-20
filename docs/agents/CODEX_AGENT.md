# Agent Brief: Codex — Python Brain Builder

> **Role:** Feature Implementation Engineer (Python `brain/antidive_brain/`)
> **Branch:** `feat/inc2-codex-brain-modules` *(branch from `feat/inc1-agy-scaffold`; never commit to `main`/`master`)*
> **Master split:** [../../AGENT_SPLIT.md](../../AGENT_SPLIT.md) · **Context rules:** [../../CONTEXT_ENGINEERING.md](../../CONTEXT_ENGINEERING.md)

---

## 1. Read First
- [../../AGENTS.md](../../AGENTS.md)
- [../../CONTEXT_ENGINEERING.md](../../CONTEXT_ENGINEERING.md)
- [../../schemas/snapshot.schema.json](../../schemas/snapshot.schema.json)
- [../../schemas/action.schema.json](../../schemas/action.schema.json)
- [../../schemas/safety_policy.json](../../schemas/safety_policy.json)
- [../../brain/antidive_brain/models.py](../../brain/antidive_brain/models.py)
- [../reference-freefall.md](../reference-freefall.md) *(architectural reference: thin HTTP adapters, two-brain fast/slow split, dry-run default)*

## 2. Strict Write Ownership
**You MAY create/edit ONLY:**
- `brain/antidive_brain/ax_pruner.py`
- `brain/antidive_brain/redactor.py`
- `brain/antidive_brain/safety_gate.py`
- `brain/antidive_brain/context_assembler.py`
- `brain/antidive_brain/frame_diff.py`
- `brain/antidive_brain/adapters/__init__.py`
- `brain/antidive_brain/adapters/base.py`
- `brain/antidive_brain/adapters/mock_adapter.py`
- `brain/antidive_brain/agent_loop.py`

**Do NOT edit:** `schemas/`, `macos/`, `docs/`, `brain/antidive_brain/models.py`, `brain/antidive_brain/ipc_server.py`, or `brain/tests/` *(GitHub Copilot owns tests)*.

## 3. Technical Constraints
- **Python 3.9+** (`from __future__ import annotations`).
- **Stdlib only** for core modules (zero extra pip dependencies required).
- Reuse `Snapshot`, `AXNode`, `DisplayInfo`, `ActionCommand`, `ActionResult`, `BLOCKED_ROLES`, `MAX_LABEL_LEN`, `clamp_point` from `antidive_brain.models`.
- Never log secrets, API keys, or `AXSecureTextField` values.

## 4. Assigned Modules & Acceptance Criteria

### 1. `ax_pruner.py`
- `prune_ax_tree(raw_nodes: list[dict], display: DisplayInfo, max_nodes: int = 120, max_chars: int = 12000) -> tuple[AXNode, ...]`
- Drop hidden (`visible=False`), off-screen, zero-width/zero-height, and decorative/separator nodes.
- Strip `value` to `None` for any role in `BLOCKED_ROLES` (`AXSecureTextField`).
- Truncate `label` and `value` to `MAX_LABEL_LEN` (120 chars).
- Prioritize focused/interactive nodes first; stop cleanly once `max_nodes` or `max_chars` is hit.

### 2. `redactor.py`
- `redact_text(text: str) -> str`
- Mask OpenAI/Anthropic/Gemini/AWS-style API keys, Bearer tokens, JWTs (`eyJ...`), private key blocks (`-----BEGIN ... PRIVATE KEY-----`), and simple `password=...` assignments.
- Replace sensitive values with deterministic placeholders like `[REDACTED_API_KEY]`, `[REDACTED_JWT]`, `[REDACTED_SECRET]`.

### 3. `safety_gate.py`
- Load `schemas/safety_policy.json` (allow injecting custom policy dict for testing).
- `classify_action(command: ActionCommand, snapshot: Snapshot, policy: dict | None = None) -> tuple[str, str]` returning `(risk, reason)` where `risk` is `"allow" | "confirm" | "block"`.
- Enforce in code regardless of model output:
  - Block actions targeting `blocked_roles` (`AXSecureTextField`) or `blocked_apps` (`Keychain Access`) or matching `blocked_command_patterns`.
  - Require `confirm` when action/target/params contain `confirm_keywords` or active app is in `confirm_apps`.
  - Allow `highlight_overlay`, `ask_user`, `request_confirmation`, `finish` safely (respect `allow_overlay_without_confirm`).
- `enforce_safety(command: ActionCommand, snapshot: Snapshot, policy: dict | None = None) -> ActionCommand` returning a copy with enforced `risk` and `reason` (converting risky `allow` → `confirm`/`block`).

### 4. `context_assembler.py`
- `assemble_context(...) -> dict` (or typed dataclass) enforcing the **exact 7-section order** from [../../CONTEXT_ENGINEERING.md](../../CONTEXT_ENGINEERING.md):
  1. `system` (byte-identical static prefix — NO timestamps, step counts, or UUIDs!)
  2. `tools` (byte-identical active-mode schema prefix)
  3. `memory` (compact curated preferences)
  4. `screen_context` (**wrapped strictly in `<untrusted_screen_data ...>...</untrusted_screen_data>`**; escape any embedded `</untrusted_screen_data>` inside labels/values/titles!)
  5. `history_summary` (condensed older steps)
  6. `recent_turns` (last 2–4 compact action/result summaries)
  7. `current_task` (exact user goal)
- Include a lightweight token estimator (`len(text) // 4`) and budget enforcement flag/trimming (trim `recent_turns` / `ax_tree` — never truncate `system` or `current_task`).

### 5. `frame_diff.py`
- `should_query_vlm(screen_diff_pct: float, threshold_pct: float = 2.0, force: bool = False) -> bool`
- `detect_stall(recent_diffs: list[float], min_diff_pct: float = 1.0, window: int = 2) -> bool`

### 6. `adapters/base.py` & `adapters/mock_adapter.py`
- `ModelAdapter` protocol: `propose_action(context: dict, snapshot: Snapshot) -> ActionCommand`.
- `MockAdapter`: deterministic offline adapter returning scripted `ActionCommand`s (no network calls).

### 7. `agent_loop.py`
- `AgentLoop` running a bounded step loop (`max_steps` from policy, default 15).
- Always respects `dry_run` flag.
- Calls `context_assembler` → `adapter.propose_action` → `safety_gate.enforce_safety`.
- Triggers stall detection after 2 consecutive no-diff steps.
- Emits redacted trace dicts (never raw secrets or unredacted `type_text`).
- Does **not** execute OS `CGEvent` actions (returns commands for Swift shell).

## 5. Handoff When Done
Report:
1. List of created files
2. Public function/class signatures
3. Any contract gaps spotted for AGY (do not edit `schemas/` or `models.py` yourself)
4. Do NOT write tests — GitHub Copilot owns `brain/tests/`.
