"""Deterministic offline mock adapter for testing and dry-run previews."""

from __future__ import annotations

from typing import Any, Dict, List, Optional, Sequence

from ..models import ActionCommand, Snapshot


class MockAdapter:
    """Offline adapter returning scripted ActionCommands (or a safe highlight preview)."""

    def __init__(self, scripted_actions: Optional[Sequence[ActionCommand]] = None) -> None:
        self._scripted: List[ActionCommand] = list(scripted_actions or ())
        self._cursor = 0
        self.calls: List[Dict[str, Any]] = []

    def propose_action(self, context: Dict[str, Any], snapshot: Snapshot) -> ActionCommand:
        self.calls.append({"request_id": snapshot.request_id, "section_order": context.get("section_order")})

        if self._cursor < len(self._scripted):
            cmd = self._scripted[self._cursor]
            self._cursor += 1
            return cmd

        if snapshot.ax_tree:
            first = snapshot.ax_tree[0]
            return ActionCommand(
                action="highlight_overlay",
                params={"bounds": list(first.bounds), "label": first.label or first.role, "style": "box"},
                target_id=first.id,
                reason="MockAdapter safe preview on highest-priority AX element",
                dry_run=True,
                risk="allow",
            )

        return ActionCommand(
            action="ask_user",
            params={"question": "MockAdapter has no visible AX targets to preview."},
            reason="MockAdapter fallback",
            dry_run=True,
            risk="allow",
        )
