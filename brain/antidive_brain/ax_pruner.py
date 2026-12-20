"""Prune raw macOS Accessibility nodes into a bounded, model-safe tree."""

from __future__ import annotations

import json
import math
from typing import Any, Dict, List, Optional, Tuple

from .models import AXNode, BLOCKED_ROLES, DisplayInfo, MAX_LABEL_LEN


_DECORATIVE_ROLES = frozenset(
    {
        "axseparator",
        "separator",
        "axsplitter",
        "axgrowarea",
        "axruler",
        "axrulermarker",
        "axhorizontalrule",
        "axverticalrule",
        "horizontal_rule",
        "vertical_rule",
        "decoration",
        "decorative",
    }
)
_INTERACTIVE_ROLES = frozenset(
    {
        "axbutton",
        "axcheckbox",
        "axcombobox",
        "axlink",
        "axmenuitem",
        "axpopUpButton".casefold(),
        "axradioButton".casefold(),
        "axslider",
        "axstepper",
        "axtextField".casefold(),
        "axtextArea".casefold(),
        "axincrementor",
        "axdisclosuretriangle",
        "axswitch",
        "button",
        "checkbox",
        "link",
        "menuitem",
        "radio",
        "textfield",
        "textarea",
    }
)
_BLOCKED_ROLE_NAMES = frozenset(role.casefold() for role in BLOCKED_ROLES)


def _finite_number(value: Any) -> bool:
    if not isinstance(value, (int, float)) or isinstance(value, bool):
        return False
    try:
        return math.isfinite(float(value))
    except OverflowError:
        return False


def _visible_bounds(raw_bounds: Any, display: DisplayInfo) -> Optional[Tuple[int, int, int, int]]:
    if not isinstance(raw_bounds, (list, tuple)) or len(raw_bounds) != 4:
        return None
    if not all(_finite_number(part) for part in raw_bounds):
        return None

    x, y, width, height = (int(round(float(part))) for part in raw_bounds)
    if width <= 0 or height <= 0:
        return None

    right = x + width
    bottom = y + height
    left_clip = max(0, x)
    top_clip = max(0, y)
    right_clip = min(display.width, right)
    bottom_clip = min(display.height, bottom)
    if right_clip <= left_clip or bottom_clip <= top_clip:
        return None
    return left_clip, top_clip, right_clip - left_clip, bottom_clip - top_clip


def _read_node(raw: Any, display: DisplayInfo) -> Optional[AXNode]:
    if not isinstance(raw, dict):
        return None
    if raw.get("visible", True) is False or raw.get("hidden", False) is True:
        return None

    node_id = raw.get("id")
    role = raw.get("role")
    if not isinstance(node_id, str) or not node_id.strip():
        return None
    if not isinstance(role, str) or not role.strip():
        return None

    bounds = _visible_bounds(raw.get("bounds"), display)
    if bounds is None:
        return None

    normalized_role = role.casefold()
    if normalized_role in _DECORATIVE_ROLES or "separator" in normalized_role:
        return None

    label_value = raw.get("label", "")
    label = label_value if isinstance(label_value, str) else ""
    label = label[:MAX_LABEL_LEN]

    # Do not even access the AX value for blocked secure-field roles.
    if normalized_role in _BLOCKED_ROLE_NAMES:
        value = None
    else:
        raw_value = raw.get("value")
        value = raw_value[:MAX_LABEL_LEN] if isinstance(raw_value, str) else None

    raw_actions = raw.get("actions", ())
    if isinstance(raw_actions, (list, tuple)):
        actions = tuple(dict.fromkeys(action for action in raw_actions if isinstance(action, str)))
    else:
        actions = ()

    enabled_value = raw.get("enabled", True)
    focused_value = raw.get("focused", False)
    enabled = enabled_value if isinstance(enabled_value, bool) else True
    focused = focused_value if isinstance(focused_value, bool) else False

    try:
        return AXNode(
            id=node_id,
            role=role,
            bounds=bounds,
            enabled=enabled,
            focused=focused,
            label=label,
            value=value,
            actions=actions,
        )
    except (TypeError, ValueError):
        return None


def _is_interactive(node: AXNode) -> bool:
    return bool(node.actions) or node.role.casefold() in _INTERACTIVE_ROLES


def _is_blocked_role(node: AXNode) -> bool:
    return node.role.casefold() in _BLOCKED_ROLE_NAMES


def prune_ax_tree(
    raw_nodes: List[Dict[str, Any]],
    display: DisplayInfo,
    max_nodes: int = 120,
    max_chars: int = 12000,
) -> Tuple[AXNode, ...]:
    """Filter, prioritize, and bound raw AX nodes for model context.

    Nodes outside the display, hidden nodes, zero-size nodes, and decorative
    separators are removed. Remaining nodes are stably ordered with focused
    nodes first, then interactive nodes, then other visible nodes.
    """
    if isinstance(max_nodes, bool) or not isinstance(max_nodes, int) or max_nodes < 0:
        raise ValueError("max_nodes must be a non-negative integer")
    if isinstance(max_chars, bool) or not isinstance(max_chars, int) or max_chars < 0:
        raise ValueError("max_chars must be a non-negative integer")
    if max_nodes == 0 or max_chars < 2:
        return ()
    if not isinstance(raw_nodes, list):
        raise TypeError("raw_nodes must be a list")

    candidates: List[Tuple[int, int, AXNode]] = []
    for index, raw in enumerate(raw_nodes):
        node = _read_node(raw, display)
        if node is None:
            continue
        if node.focused:
            priority = 0
        elif _is_blocked_role(node):
            # Retain secure controls even when their accessible label is empty;
            # the safety gate needs their bounds and id to reject targeting.
            priority = 1
        elif _is_interactive(node):
            priority = 2
        else:
            priority = 3
        candidates.append((priority, index, node))

    candidates.sort(key=lambda item: (item[0], item[1]))
    selected: List[AXNode] = []
    chars_used = 2  # JSON array brackets
    for _, _, node in candidates:
        if len(selected) >= max_nodes:
            break
        encoded = json.dumps(node.to_dict(), ensure_ascii=False, separators=(",", ":"))
        extra_chars = len(encoded) + (1 if selected else 0)
        if chars_used + extra_chars > max_chars:
            break
        selected.append(node)
        chars_used += extra_chars

    return tuple(selected)
