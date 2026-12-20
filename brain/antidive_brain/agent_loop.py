"""Bounded agent step loop combining context assembly, model adapter, safety gate, and redacted tracing."""

from __future__ import annotations

import json
from pathlib import Path
import time
from typing import Any, Callable, Dict, List, Optional

from .adapters.base import ModelAdapter
from .context_assembler import assemble_context
from .frame_diff import detect_stall
from .models import ActionCommand, Snapshot
from .redactor import redact_text
from .safety_gate import enforce_safety


_DEFAULT_POLICY_PATH = Path(__file__).resolve().parents[2] / "schemas" / "safety_policy.json"


def _load_default_policy() -> Dict[str, Any]:
    return json.loads(_DEFAULT_POLICY_PATH.read_text(encoding="utf-8"))


def _redact_value(value: Any) -> Any:
    """Recursively redact strings inside dicts, lists, and tuples."""
    if isinstance(value, str):
        return redact_text(value)
    if isinstance(value, dict):
        return {k: _redact_value(v) for k, v in value.items()}
    if isinstance(value, list):
        return [_redact_value(v) for v in value]
    if isinstance(value, tuple):
        return tuple(_redact_value(v) for v in value)
    return value


class AgentLoop:
    """Runs bounded desktop-agent steps without executing OS CGEvent actions."""

    def __init__(
        self,
        adapter: ModelAdapter,
        *,
        policy: Optional[Dict[str, Any]] = None,
        max_steps: Optional[int] = None,
        mode: str = "control",
        trace_path: Optional[Path] = None,
    ) -> None:
        self.adapter = adapter
        self.policy = policy if policy is not None else _load_default_policy()
        self.max_steps = int(max_steps if max_steps is not None else self.policy.get("max_steps", 15))
        if self.max_steps <= 0:
            raise ValueError("max_steps must be a positive integer")
        self.mode = mode
        self.trace_path = trace_path
        self.history_summary = ""
        self.recent_turns: List[Dict[str, Any]] = []
        self.recent_diffs: List[float] = []
        self.traces: List[Dict[str, Any]] = []
        self._step_count = 0
        self._task_key: Optional[str] = None

    def reset(self) -> None:
        self.history_summary = ""
        self.recent_turns.clear()
        self.recent_diffs.clear()
        self.traces.clear()
        self._step_count = 0
        self._task_key = None

    def _begin_task(self, task: str) -> None:
        """Reset rolling state when the host starts a different user task."""
        if task == self._task_key:
            return
        self.history_summary = ""
        self.recent_turns.clear()
        self.recent_diffs.clear()
        self._step_count = 0
        self._task_key = task

    def _emit_trace(self, entry: Dict[str, Any]) -> Dict[str, Any]:
        safe_entry = _redact_value(entry)
        self.traces.append(safe_entry)
        if self.trace_path is not None:
            self.trace_path.parent.mkdir(parents=True, exist_ok=True)
            with self.trace_path.open("a", encoding="utf-8") as fh:
                fh.write(json.dumps(safe_entry, ensure_ascii=True) + "\n")
        return safe_entry

    def _record_turn(self, step: int, command: ActionCommand, diff_pct: float, status: str) -> None:
        turn = {
            "step": step,
            "action": command.action,
            "target": redact_text(command.target_id or ""),
            "status": status,
            "window_changed": False,
            "screen_diff_pct": diff_pct,
            "error": None,
        }
        self.recent_turns.append(turn)
        if len(self.recent_turns) > 4:
            rolled = self.recent_turns.pop(0)
            note = f"Step {rolled['step']}: {rolled['action']} ({rolled['status']})"
            self.history_summary = f"{self.history_summary}; {note}".strip("; ")

    @staticmethod
    def _trace_params(command: ActionCommand) -> Dict[str, Any]:
        """Keep user-entered text out of local traces while retaining other params."""
        if command.action == "type_text":
            return {"text": "[REDACTED_INPUT]"}
        return _redact_value(command.params)

    def step(
        self,
        snapshot: Snapshot,
        current_task: Optional[str] = None,
        *,
        memory: Optional[List[str]] = None,
    ) -> ActionCommand:
        """Process one snapshot and return a safety-enforced ActionCommand."""
        started = time.monotonic()
        task = current_task if current_task is not None else (snapshot.goal or "")
        self._begin_task(task)
        next_step = self._step_count + 1

        if next_step > self.max_steps:
            cmd = ActionCommand(
                action="finish",
                params={"summary": f"Reached max_steps ({self.max_steps})."},
                reason="max_steps_reached",
                dry_run=True,
                risk="allow",
            )
            self._emit_trace(
                {
                    "step": next_step,
                    "request_id": snapshot.request_id,
                    "action": cmd.action,
                    "risk": cmd.risk,
                    "dry_run": cmd.dry_run,
                    "reason": cmd.reason,
                    "latency_ms": round((time.monotonic() - started) * 1000, 2),
                }
            )
            return cmd

        self._step_count = next_step
        self.recent_diffs.append(float(snapshot.screen_diff_pct))

        if detect_stall(self.recent_diffs, min_diff_pct=1.0, window=2):
            cmd = ActionCommand(
                action="ask_user",
                params={"question": "Screen did not change across 2 consecutive steps. How should I proceed?"},
                reason="stall_detected",
                dry_run=True,
                risk="allow",
            )
            self._record_turn(next_step, cmd, float(snapshot.screen_diff_pct), "stall_detected")
            self._emit_trace(
                {
                    "step": next_step,
                    "request_id": snapshot.request_id,
                    "action": cmd.action,
                    "risk": cmd.risk,
                    "dry_run": cmd.dry_run,
                    "reason": cmd.reason,
                    "screen_diff_pct": snapshot.screen_diff_pct,
                    "latency_ms": round((time.monotonic() - started) * 1000, 2),
                }
            )
            return cmd

        context = assemble_context(
            snapshot=snapshot,
            current_task=task,
            mode=self.mode,
            memory=memory,
            history_summary=self.history_summary,
            recent_turns=self.recent_turns,
        )

        if not context["budget_ok"]:
            cmd = ActionCommand(
                action="ask_user",
                params={"question": "The current screen context exceeds the safe input budget. Please narrow the task or reduce the visible content."},
                reason="context_budget_exceeded",
                dry_run=snapshot.dry_run,
                risk="allow",
            )
            self._record_turn(next_step, cmd, float(snapshot.screen_diff_pct), "context_budget_exceeded")
            self._emit_trace(
                {
                    "step": next_step,
                    "request_id": snapshot.request_id,
                    "action": cmd.action,
                    "risk": cmd.risk,
                    "dry_run": cmd.dry_run,
                    "reason": cmd.reason,
                    "estimated_tokens": context["estimated_tokens"],
                    "budget_ok": False,
                    "latency_ms": round((time.monotonic() - started) * 1000, 2),
                }
            )
            return cmd

        proposed = self.adapter.propose_action(context, snapshot)
        enforced = enforce_safety(proposed, snapshot, policy=self.policy)
        # Belt-and-suspenders: never lose dry_run when snapshot requests dry_run.
        if snapshot.dry_run and not enforced.dry_run:
            enforced = ActionCommand(
                action=enforced.action,
                params=dict(enforced.params),
                target_id=enforced.target_id,
                reason=enforced.reason,
                dry_run=True,
                risk=enforced.risk,
            )

        status = "blocked" if enforced.risk == "block" else ("confirm_required" if enforced.risk == "confirm" else ("dry_run" if enforced.dry_run else "ok"))
        self._record_turn(next_step, enforced, float(snapshot.screen_diff_pct), status)

        trace_entry = {
            "step": next_step,
            "request_id": snapshot.request_id,
            "action": enforced.action,
            "target_id": enforced.target_id,
            "params": self._trace_params(enforced),
            "risk": enforced.risk,
            "dry_run": enforced.dry_run,
            "reason": "[omitted for privacy]" if enforced.action == "type_text" else redact_text(enforced.reason),
            "screen_diff_pct": snapshot.screen_diff_pct,
            "estimated_tokens": context["estimated_tokens"],
            "trimmed": context["trimmed"],
            "budget_ok": context["budget_ok"],
            "latency_ms": round((time.monotonic() - started) * 1000, 2),
        }
        self._emit_trace(trace_entry)
        return enforced

    def run(
        self,
        snapshot_provider: Callable[[int], Snapshot],
        current_task: str,
        *,
        memory: Optional[List[str]] = None,
    ) -> List[ActionCommand]:
        """Execute a bounded loop until finish/ask_user/block/confirm/max_steps."""
        commands: List[ActionCommand] = []
        for idx in range(self.max_steps):
            snap = snapshot_provider(idx)
            cmd = self.step(snap, current_task=current_task, memory=memory)
            commands.append(cmd)
            if cmd.action in {"finish", "ask_user"} or cmd.risk in {"block", "confirm"}:
                break
        return commands
