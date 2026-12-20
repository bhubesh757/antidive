"""Protocol interface for AntiDive LLM/VLM adapters."""

from __future__ import annotations

from typing import Any, Dict, Protocol

from ..models import ActionCommand, Snapshot


class ModelAdapter(Protocol):
    """Any cloud or local model backend implements `propose_action`."""

    def propose_action(self, context: Dict[str, Any], snapshot: Snapshot) -> ActionCommand:
        """Given assembled 7-section context and snapshot, return one typed ActionCommand."""
        ...
