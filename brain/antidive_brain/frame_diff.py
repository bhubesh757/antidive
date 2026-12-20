"""Lightweight frame-diff gating and stall detection helpers."""

from __future__ import annotations

import math
from typing import Sequence


def should_query_vlm(
    screen_diff_pct: float,
    threshold_pct: float = 2.0,
    force: bool = False,
) -> bool:
    """Decide whether the screen changed enough to justify a new VLM/LLM call."""
    if force:
        return True
    try:
        diff = float(screen_diff_pct)
        threshold = float(threshold_pct)
    except (TypeError, ValueError):
        return False
    if not math.isfinite(diff) or not math.isfinite(threshold) or diff < 0.0:
        return False
    return diff >= threshold


def detect_stall(
    recent_diffs: Sequence[float],
    min_diff_pct: float = 1.0,
    window: int = 2,
) -> bool:
    """Return True when the last `window` actions produced negligible screen change."""
    try:
        minimum = float(min_diff_pct)
        limit = int(window)
    except (TypeError, ValueError):
        return False
    if limit <= 0 or len(recent_diffs) < limit or not math.isfinite(minimum):
        return False
    tail = recent_diffs[-limit:]
    values = []
    for item in tail:
        try:
            diff = float(item)
        except (TypeError, ValueError):
            return False
        if not math.isfinite(diff) or diff < 0.0:
            return False
        values.append(diff)
    return all(diff < minimum for diff in values)
