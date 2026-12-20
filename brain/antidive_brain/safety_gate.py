"""Policy enforcement for actions proposed by the model."""

from __future__ import annotations

from dataclasses import replace
from functools import lru_cache
import json
import math
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Tuple

from .models import ActionCommand, BLOCKED_ROLES, Snapshot


_SAFE_CONTROL_ACTIONS = frozenset({"ask_user", "request_confirmation", "finish"})
_POINTER_ACTIONS = frozenset({"click", "double_click", "right_click", "scroll"})
_RISK_ORDER = {"allow": 0, "confirm": 1, "block": 2}


@lru_cache(maxsize=1)
def _load_default_policy() -> Dict[str, Any]:
    policy_path = Path(__file__).resolve().parents[2] / "schemas" / "safety_policy.json"
    try:
        with policy_path.open("r", encoding="utf-8") as policy_file:
            policy = json.load(policy_file)
    except (OSError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"Unable to load AntiDive safety policy at {policy_path}") from exc
    if not isinstance(policy, dict):
        raise RuntimeError("AntiDive safety policy must be a JSON object")
    return policy


def _resolved_policy(policy: Optional[Dict[str, Any]]) -> Dict[str, Any]:
    result: Dict[str, Any] = {
        key: list(value) if isinstance(value, list) else value
        for key, value in _load_default_policy().items()
    }
    if policy is not None:
        if not isinstance(policy, dict):
            raise ValueError("policy must be a dictionary")
        for key, value in policy.items():
            result[key] = list(value) if isinstance(value, list) else value

    for key in ("blocked_roles", "blocked_apps", "blocked_command_patterns", "confirm_keywords", "confirm_apps"):
        value = result.get(key, [])
        if not isinstance(value, list) or not all(isinstance(item, str) for item in value):
            raise ValueError(f"safety policy field {key!r} must be a list of strings")
    if not isinstance(result.get("allow_overlay_without_confirm", True), bool):
        raise ValueError("safety policy field 'allow_overlay_without_confirm' must be a boolean")

    # Secure text controls remain blocked even if a caller supplies a partial
    # test policy or attempts to override the file's blocked_roles list.
    result["blocked_roles"] = list(
        dict.fromkeys(list(BLOCKED_ROLES) + result.get("blocked_roles", []))
    )
    return result


def _normal(value: str) -> str:
    return value.strip().casefold()


def _contains_any(text: str, terms: Iterable[str]) -> bool:
    folded = text.casefold()
    return any(term and term.casefold() in folded for term in terms)


def _requested_target_id(command: ActionCommand) -> Optional[str]:
    target_id = command.target_id
    if not isinstance(target_id, str) or not target_id.strip():
        target_id = command.params.get("target_id")
    return target_id.strip() if isinstance(target_id, str) and target_id.strip() else None


def _finite_coordinate(value: Any) -> bool:
    if not isinstance(value, (int, float)) or isinstance(value, bool):
        return False
    try:
        return math.isfinite(float(value))
    except OverflowError:
        return False


def _flatten_strings(value: Any) -> List[str]:
    if isinstance(value, str):
        return [value]
    if isinstance(value, dict):
        flattened: List[str] = []
        for key, nested in value.items():
            if isinstance(key, str):
                flattened.append(key)
            flattened.extend(_flatten_strings(nested))
        return flattened
    if isinstance(value, (list, tuple, set)):
        flattened = []
        for nested in value:
            flattened.extend(_flatten_strings(nested))
        return flattened
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return [str(value)]
    return []


def _target_nodes(command: ActionCommand, snapshot: Snapshot):
    target_id = _requested_target_id(command)
    if target_id is not None:
        node = next((node for node in snapshot.ax_tree if node.id == target_id), None)
        if node is not None:
            return [node]
        # A stale id must not hide a coordinate target supplied by a pointer
        # action; use the coordinate for the safety check below.

    # Scroll's dx/dy describe movement. Its optional at:[x,y] is the point
    # being scrolled. Pointer actions can also carry a point/coordinates pair.
    point = None
    if command.action in _POINTER_ACTIONS:
        for key in ("at", "point", "coordinates"):
            candidate = command.params.get(key)
            if isinstance(candidate, (list, tuple)) and len(candidate) == 2:
                point = candidate
                break
        if point is None and "x" in command.params and "y" in command.params:
            point = (command.params["x"], command.params["y"])
    if (
        not isinstance(point, (list, tuple))
        or len(point) != 2
        or not all(_finite_coordinate(value) for value in point)
    ):
        return []

    x, y = float(point[0]), float(point[1])
    hits = [
        node
        for node in snapshot.ax_tree
        if node.bounds[0] <= x < node.bounds[0] + node.bounds[2]
        and node.bounds[1] <= y < node.bounds[1] + node.bounds[3]
    ]
    return sorted(hits, key=lambda node: (node.bounds[2] * node.bounds[3], not node.focused))


def _scroll_validation_error(command: ActionCommand, snapshot: Snapshot) -> Optional[str]:
    if command.action != "scroll":
        return None
    if not _finite_coordinate(command.params.get("dx")) or not _finite_coordinate(
        command.params.get("dy")
    ):
        return "Scroll dx and dy must be finite numeric values."

    if "at" not in command.params:
        return None
    point = command.params["at"]
    if (
        not isinstance(point, (list, tuple))
        or len(point) != 2
        or not all(_finite_coordinate(value) for value in point)
    ):
        return "Scroll at must contain exactly two finite coordinates."
    x, y = (float(value) for value in point)
    if not (0 <= x < snapshot.display.width and 0 <= y < snapshot.display.height):
        return "Scroll at coordinates must be within the active display bounds."
    return None


def classify_action(
    command: ActionCommand,
    snapshot: Snapshot,
    policy: Optional[Dict[str, Any]] = None,
) -> Tuple[str, str]:
    """Return ``(allow|confirm|block, reason)`` for a proposed action."""
    active_policy = _resolved_policy(policy)
    scroll_error = _scroll_validation_error(command, snapshot)
    if scroll_error is not None:
        return "block", scroll_error
    targets = _target_nodes(command, snapshot)
    requested_target_id = _requested_target_id(command)

    if command.action in _POINTER_ACTIONS and requested_target_id is not None:
        if not any(node.id == requested_target_id for node in snapshot.ax_tree):
            return "block", "Pointer action is blocked because its target ID is unresolved."

    blocked_roles = {_normal(role) for role in active_policy["blocked_roles"]}
    explicit_target_role = command.params.get("target_role", command.params.get("role"))
    if any(_normal(node.role) in blocked_roles for node in targets):
        return "block", "Action targets a blocked accessibility role."
    if isinstance(explicit_target_role, str) and _normal(explicit_target_role) in blocked_roles:
        return "block", "Action targets a blocked accessibility role."
    if command.action == "type_text":
        if requested_target_id is not None and not targets:
            return "block", "Typing is blocked because its target ID is unresolved."
        if any(node.focused and _normal(node.role) in blocked_roles for node in snapshot.ax_tree):
            return "block", "Typing is blocked while a secure text field is focused."

    blocked_apps = {_normal(app) for app in active_policy["blocked_apps"]}
    if _normal(snapshot.active_app) in blocked_apps:
        return "block", "Actions in this application are blocked by policy."
    requested_app = command.params.get("app_name")
    if command.action == "focus_app" and isinstance(requested_app, str):
        if _normal(requested_app) in blocked_apps:
            return "block", "The requested application is blocked by policy."

    searchable = [
        command.action if isinstance(command.action, str) else "",
        command.reason if isinstance(command.reason, str) else "",
        command.target_id if isinstance(command.target_id, str) else "",
    ]
    searchable.extend(_flatten_strings(command.params))
    for target in targets:
        searchable.extend((target.role, target.label, target.value or ""))
    search_text = "\n".join(searchable)

    if _contains_any(search_text, active_policy["blocked_command_patterns"]):
        return "block", "Action content matches a blocked command pattern."

    if command.action in _SAFE_CONTROL_ACTIONS:
        return "allow", "Safe control action; no desktop input is executed."
    if command.action == "highlight_overlay":
        if active_policy.get("allow_overlay_without_confirm", True):
            return "allow", "Overlay action is allowed by policy."
        return "confirm", "Overlay actions require confirmation under the active policy."

    if _contains_any(search_text, active_policy["confirm_keywords"]):
        return "confirm", "Action content contains a confirmation-required keyword."

    confirm_apps = {_normal(app) for app in active_policy["confirm_apps"]}
    if _normal(snapshot.active_app) in confirm_apps:
        return "confirm", "Actions in this application require confirmation."

    return "allow", "No blocked or confirmation-required condition matched."


def enforce_safety(
    command: ActionCommand,
    snapshot: Snapshot,
    policy: Optional[Dict[str, Any]] = None,
) -> ActionCommand:
    """Return a command copy whose risk cannot be lower than the policy result."""
    risk, reason = classify_action(command, snapshot, policy)
    effective_risk = risk if _RISK_ORDER[risk] >= _RISK_ORDER[command.risk] else command.risk
    effective_reason = reason if effective_risk == risk else (command.reason or reason)
    return replace(
        command,
        params=dict(command.params),
        risk=effective_risk,
        reason=effective_reason,
    )
