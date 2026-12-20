# AntiDive — Release Checklist (`Stage 5/6: Governed Release`)

> **Rule:** Never push directly to `main`, merge, tag, or ship without explicit human approval (**Gate 5**).

---

## Pre-Release Checklist
- [ ] On a feature/release branch with clean, reviewed git diff.
- [ ] Stage 4 unit, integration, GUI eval, and safety/injection evals passed (results attached to PR).
- [ ] **Safe defaults verified:**
  - [ ] `dry_run` toggle is clearly visible in menu bar UI.
  - [ ] Sensitive-action confirmation gate is **enabled by default**.
  - [ ] Double-`Esc` and mouse-move kill switch tested and verified (< 150 ms).
  - [ ] `max_steps` cap and per-call timeouts active.
- [ ] **Security & privacy verified:**
  - [ ] Zero API keys, tokens, `.env` values, or personal screenshots in git history.
  - [ ] `AXSecureTextField` stripping and log secret redaction verified.
  - [ ] API keys stored strictly in macOS Keychain.
- [ ] Clean macOS profile check for TCC permissions onboarding (Screen Recording, Accessibility, Input Monitoring).
- [ ] Config/environment variables documented in [../README.md](../README.md).
- [ ] Release notes / changelog drafted.
- [ ] Rollback plan verified below.

## Rollback Plan
1. Stop any running AntiDive app/brain process (`Cmd+Q` or kill switch `Esc Esc`).
2. Revert to the previous known-good git tag / `.app` build.
3. If a bad policy or adapter config caused issues, disable the affected provider/flag or re-enable `dry_run=true` by default.
4. If needed, revoke macOS permissions under **System Settings → Privacy & Security** (`Screen Recording`, `Accessibility`, `Input Monitoring`, `Microphone`).

## PR Summary Template
- **What changed:** (2–4 bullets)
- **Risk rating:** `low` | `medium` | `high`
- **Verification:** exact commands + pass/fail counts
- **Rollback:** tag/commit to revert to
- **Gate 5:** Explicit reviewer approval required before merge/release.
