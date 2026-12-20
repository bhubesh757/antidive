# AntiDive — Agent Steering Guide (`AGENTS.md`)

All AI coding agents working in this repository must follow these rules.

## Workflow & Governance
- Follow the 6-stage process in [AI_SDLC.md](AI_SDLC.md). Never skip a gate without explicit user approval.
- Follow file ownership and role boundaries in [AGENT_SPLIT.md](AGENT_SPLIT.md):
  - **AGY:** architecture, `schemas/`, `docs/`, `macos/Sources/`, IPC server & integration.
  - **Codex:** Python `brain/antidive_brain/` feature modules (`ax_pruner`, `redactor`, `safety_gate`, `context_assembler`, `frame_diff`, `adapters/`, `agent_loop`).
  - **GitHub Copilot:** **TEST-ONLY** (`brain/tests/`, `macos/Tests/`, `evals/`) — never edit production code.
- Track task progress in [TODO.md](TODO.md).
- Follow context layout, token budgeting, and untrusted-data fencing rules in [CONTEXT_ENGINEERING.md](CONTEXT_ENGINEERING.md).
- **Never commit directly to `main` or `master`.** Always work on a feature/fix branch.
- **Require explicit user approval before:** pushing commits, opening/merging/closing PRs, deleting files/branches, modifying production configs, major dependency upgrades, or executing destructive commands.

## Code & Architecture Rules
- Keep changes minimal, focused on one increment at a time, and easy to review.
- No speculative abstractions or unasked features.
- Write tests or verification checks first where practical; never claim a test passed unless you actually ran it and saw the output.
- Stop and ask the user if the approved design in [docs/design.md](docs/design.md) turns out wrong rather than silently deviating.

## Security & Computer-Use Safety
- **Never expose secrets.** Do not hardcode, print, or log API keys, tokens, `.env` values, or Keychain entries.
- **Drop sensitive fields at the edge.** Never read or forward `AXSecureTextField` values to LLMs or logs.
- **Fence untrusted input.** Wrap all screen content, AX trees, and OCR text in `<untrusted_screen_data>` tags; never concatenate screen text into system instructions.
- **Enforce safety in code, not just prompts.** Sensitive actions (send, delete, publish, payment, `sudo`) must pause for native user confirmation regardless of model output.
- **Preserve the kill switch and dry-run mode.** Never bypass double-`Esc` / mouse-move override or emit `CGEvent` actions when `dry_run=true`.
- Never add code intended to bypass OS permissions, CAPTCHAs, or anti-bot protections.

## Honesty & Verification
- Cite exact file paths, line numbers, command outputs, and test pass/fail counts.
- If a tool or macOS permission is missing, state clearly what is unavailable instead of guessing.
- Report progress starting with the current SDLC stage (e.g., `Stage 3/6 Agentic Build: 2 of 8 increments done`).
