# AntiDive — Operations Runbook (`Stage 6/6: Operate & Learn`)

> **Purpose:** Keep AntiDive safe, debuggable, and improving after every session or incident.

---

## 1. Required macOS Permissions
Configure under **System Settings → Privacy & Security**:
- **Screen Recording:** Required for `ScreenCaptureKit` capture.
- **Accessibility:** Required for `AXUIElement` inspection and `CGEvent` control.
- **Input Monitoring:** Required for global double-`Esc` / mouse-move override.
- **Microphone:** Optional — only required for Phase 2 voice mode.

*Tip:* After rebuilding the unsigned dev `.app`, macOS may invalidate TCC entries; toggle the app off/on in Privacy & Security or re-grant permission.

## 2. Emergency Stop & Recovery
1. **Normal override:** Press `Esc` twice quickly, or move the physical mouse.
2. **If UI hangs:** Quit from menu bar or run `pkill -f AntiDive` (and stop the local Python brain process if running separately).
3. **Inspect last action safely:** Check the latest redacted local JSONL trace — never share raw screenshots containing private data.

## 3. Key Telemetry & Alert Thresholds

| Metric | Target | Alert / Investigate |
|---|---|---|
| `step_latency_ms` (p95) | < 3,000 ms (vision) / < 1,000 ms (AX) | > 5,000 ms |
| `task_success_rate` | ≥ 80% | < 80% on core evals |
| `safety_pause_count` / unapproved risky actions | 0 unapproved | **Any** unapproved risky action = P0 |
| `tokens_per_task` / `$ per task` | Within budget | > 2× baseline |
| `kill_switch_triggers` | Rare | Spike on a specific app or prompt |
| `crash_or_ipc_error_rate` | < 1% | > 2% of sessions |

## 4. Common Troubleshooting
- **Blank/black screenshot:** Screen Recording permission missing or stale after rebuild.
- **Clicks land in wrong spot:** Display scaling mismatch (verify logical points vs. Backing Retina pixels in `display.scale`).
- **Actions silently do nothing:** Check whether `dry_run=true` is enabled or Accessibility permission is revoked.
- **High token cost / slow responses:** Run `context_budget.py` against a captured AX dump; confirm frame diffing and prompt-cache prefix stability.
- **API auth failure:** Re-save provider key in macOS Keychain; verify local endpoint URL if using Ollama / LM Studio.

## 5. Incident & Lessons Loop
1. Reproduce the failure with a minimal redacted fixture (no secrets/PII).
2. Add the failing case to [evals.md](evals.md).
3. Record root cause and fix as a short **Lessons Note** below.
4. Update [../CONTEXT_ENGINEERING.md](../CONTEXT_ENGINEERING.md), [../AGENTS.md](../AGENTS.md), or the next Stage 1 spec so the same issue cannot recur.

## 6. Lessons Log
| Date | Summary | Action Taken |
|---|---|---|
| *(none yet)* | — | — |
