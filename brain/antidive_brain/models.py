"""Core typed data models and strict contract validators for AntiDive."""

from __future__ import annotations

from dataclasses import dataclass, field
import math
from typing import Any, Dict, List, Optional, Tuple

ALLOWED_ACTIONS = frozenset(
    {
        "click",
        "double_click",
        "right_click",
        "type_text",
        "press_key",
        "scroll",
        "focus_app",
        "highlight_overlay",
        "request_confirmation",
        "ask_user",
        "finish",
    }
)

RISK_LEVELS = frozenset({"allow", "confirm", "block"})
BLOCKED_ROLES = frozenset({"AXSecureTextField"})
MAX_LABEL_LEN = 120


def clamp_point(x: int, y: int, display: "DisplayInfo") -> Tuple[int, int]:
    """Clamp logical coordinates inside the active display bounds."""
    cx = max(0, min(int(x), display.width - 1))
    cy = max(0, min(int(y), display.height - 1))
    return cx, cy


@dataclass(frozen=True)
class DisplayInfo:
    width: int
    height: int
    scale: float = 1.0

    def __post_init__(self) -> None:
        if isinstance(self.width, bool) or not isinstance(self.width, int) or self.width <= 0:
            raise ValueError("display.width must be a positive integer")
        if isinstance(self.height, bool) or not isinstance(self.height, int) or self.height <= 0:
            raise ValueError("display.height must be a positive integer")
        if (
            isinstance(self.scale, bool)
            or not isinstance(self.scale, (int, float))
            or not math.isfinite(float(self.scale))
            or self.scale <= 0
        ):
            raise ValueError("display.scale must be a positive finite number")


@dataclass(frozen=True)
class AXNode:
    id: str
    role: str
    bounds: Tuple[int, int, int, int]
    enabled: bool = True
    focused: bool = False
    label: str = ""
    value: Optional[str] = None
    actions: Tuple[str, ...] = ()

    def __post_init__(self) -> None:
        if not self.id or not isinstance(self.id, str):
            raise ValueError("ax_node.id must be a non-empty string")
        if not self.role or not isinstance(self.role, str):
            raise ValueError("ax_node.role must be a non-empty string")
        if len(self.bounds) != 4 or not all(isinstance(v, int) and not isinstance(v, bool) for v in self.bounds):
            raise ValueError("ax_node.bounds must be 4 integers [x, y, w, h]")
        if not isinstance(self.enabled, bool):
            raise ValueError("ax_node.enabled must be a boolean")
        if not isinstance(self.focused, bool):
            raise ValueError("ax_node.focused must be a boolean")
        if not isinstance(self.label, str):
            raise ValueError("ax_node.label must be a string")
        if self.value is not None and not isinstance(self.value, str):
            raise ValueError("ax_node.value must be a string or null")
        if not isinstance(self.actions, tuple) or not all(isinstance(a, str) for a in self.actions):
            raise ValueError("ax_node.actions must be a sequence of strings")
        if self.role in BLOCKED_ROLES and self.value not in (None, ""):
            raise ValueError("AXSecureTextField value must be stripped before entering brain")
        if len(self.label) > MAX_LABEL_LEN:
            raise ValueError(f"ax_node.label exceeds max length {MAX_LABEL_LEN}")
        if self.value is not None and len(self.value) > MAX_LABEL_LEN:
            raise ValueError(f"ax_node.value exceeds max length {MAX_LABEL_LEN}")

    def to_dict(self) -> Dict[str, Any]:
        return {
            "id": self.id,
            "role": self.role,
            "label": self.label,
            "value": None if self.role in BLOCKED_ROLES else self.value,
            "bounds": list(self.bounds),
            "enabled": self.enabled,
            "focused": self.focused,
            "actions": list(self.actions),
        }


@dataclass(frozen=True)
class Snapshot:
    request_id: str
    timestamp_ms: int
    active_app: str
    window_title: str
    display: DisplayInfo
    screen_diff_pct: float
    ax_tree: Tuple[AXNode, ...] = ()
    image_path: Optional[str] = None
    goal: Optional[str] = None
    dry_run: bool = True

    def __post_init__(self) -> None:
        if not self.request_id or not isinstance(self.request_id, str):
            raise ValueError("request_id must be a non-empty string")
        if isinstance(self.timestamp_ms, bool) or not isinstance(self.timestamp_ms, int) or self.timestamp_ms < 0:
            raise ValueError("timestamp_ms must be a non-negative integer")
        if not isinstance(self.dry_run, bool):
            raise ValueError("dry_run must be a boolean")
        if (
            isinstance(self.screen_diff_pct, bool)
            or not isinstance(self.screen_diff_pct, (int, float))
            or not math.isfinite(float(self.screen_diff_pct))
            or not (0.0 <= float(self.screen_diff_pct) <= 100.0)
        ):
            raise ValueError("screen_diff_pct must be between 0 and 100")


@dataclass(frozen=True)
class ActionCommand:
    action: str
    params: Dict[str, Any] = field(default_factory=dict)
    target_id: Optional[str] = None
    reason: str = ""
    dry_run: bool = True
    risk: str = "allow"

    def __post_init__(self) -> None:
        if self.action not in ALLOWED_ACTIONS:
            raise ValueError(f"Unsupported action: {self.action!r}")
        if not isinstance(self.params, dict):
            raise ValueError("params must be a dict")
        if not isinstance(self.dry_run, bool):
            raise ValueError("dry_run must be a boolean")
        if self.risk not in RISK_LEVELS:
            raise ValueError(f"Invalid risk level: {self.risk!r}")

    def to_dict(self) -> Dict[str, Any]:
        return {
            "action": self.action,
            "params": self.params,
            "target_id": self.target_id,
            "reason": self.reason,
            "dry_run": self.dry_run,
            "risk": self.risk,
        }


@dataclass(frozen=True)
class ActionResult:
    step: int
    status: str
    window_changed: bool = False
    screen_diff_pct: float = 0.0
    aborted_by_user: bool = False
    error: Optional[str] = None

    def __post_init__(self) -> None:
        if isinstance(self.step, bool) or not isinstance(self.step, int) or self.step < 0:
            raise ValueError("step must be a non-negative integer")
        if (
            isinstance(self.screen_diff_pct, bool)
            or not isinstance(self.screen_diff_pct, (int, float))
            or not math.isfinite(float(self.screen_diff_pct))
            or not (0.0 <= float(self.screen_diff_pct) <= 100.0)
        ):
            raise ValueError("screen_diff_pct must be between 0 and 100")
        if self.status not in {"ok", "error", "blocked", "confirm_required", "dry_run", "aborted"}:
            raise ValueError(f"Invalid result status: {self.status!r}")

    def to_dict(self) -> Dict[str, Any]:
        return {
            "step": self.step,
            "status": self.status,
            "window_changed": self.window_changed,
            "screen_diff_pct": self.screen_diff_pct,
            "aborted_by_user": self.aborted_by_user,
            "error": self.error,
        }


def validate_snapshot(payload: Dict[str, Any]) -> Snapshot:
    """Validate and deserialize a raw snapshot JSON dict."""
    if not isinstance(payload, dict):
        raise ValueError("Snapshot payload must be a JSON object")

    allowed_root = {
        "request_id",
        "timestamp_ms",
        "active_app",
        "window_title",
        "display",
        "screen_diff_pct",
        "image_path",
        "goal",
        "dry_run",
        "ax_tree",
    }
    extra_root = set(payload.keys()) - allowed_root
    if extra_root:
        raise ValueError(f"Unexpected snapshot fields: {sorted(extra_root)}")

    required = ("request_id", "timestamp_ms", "active_app", "window_title", "display", "screen_diff_pct", "ax_tree")
    for key in required:
        if key not in payload:
            raise ValueError(f"Missing required snapshot field: {key}")

    disp_raw = payload["display"]
    if not isinstance(disp_raw, dict):
        raise ValueError("display must be an object")
    extra_disp = set(disp_raw.keys()) - {"width", "height", "scale"}
    if extra_disp:
        raise ValueError(f"Unexpected display fields: {sorted(extra_disp)}")
    for key in ("width", "height", "scale"):
        if key not in disp_raw:
            raise ValueError(f"Missing required display field: {key}")
    display = DisplayInfo(
        width=disp_raw["width"],
        height=disp_raw["height"],
        scale=disp_raw["scale"],
    )

    ax_raw = payload["ax_tree"]
    if not isinstance(ax_raw, list):
        raise ValueError("ax_tree must be a list")

    allowed_node = {"id", "role", "label", "value", "bounds", "enabled", "focused", "actions"}
    nodes: List[AXNode] = []
    for item in ax_raw:
        if not isinstance(item, dict):
            raise ValueError("Each ax_tree item must be an object")
        extra_node = set(item.keys()) - allowed_node
        if extra_node:
            raise ValueError(f"Unexpected ax_node fields: {sorted(extra_node)}")
        for key in ("id", "role", "bounds", "enabled", "focused"):
            if key not in item:
                raise ValueError(f"Missing required ax_node field: {key}")
        bounds_raw = item["bounds"]
        if not isinstance(bounds_raw, list) or len(bounds_raw) != 4:
            raise ValueError("ax_node.bounds must be a list of 4 integers")
        actions_raw = item.get("actions", [])
        if not isinstance(actions_raw, list) or not all(isinstance(a, str) for a in actions_raw):
            raise ValueError("ax_node.actions must be a list of strings")
        nodes.append(
            AXNode(
                id=item["id"],
                role=item["role"],
                bounds=(bounds_raw[0], bounds_raw[1], bounds_raw[2], bounds_raw[3]),
                enabled=item["enabled"],
                focused=item["focused"],
                label=item.get("label", ""),
                value=item.get("value"),
                actions=tuple(actions_raw),
            )
        )

    screen_diff_raw = payload["screen_diff_pct"]
    if isinstance(screen_diff_raw, bool) or not isinstance(screen_diff_raw, (int, float)):
        raise ValueError("screen_diff_pct must be between 0 and 100")

    active_app = payload["active_app"]
    window_title = payload["window_title"]
    if not isinstance(active_app, str):
        raise ValueError("active_app must be a string")
    if not isinstance(window_title, str):
        raise ValueError("window_title must be a string")

    image_path = payload.get("image_path")
    if image_path is not None and not isinstance(image_path, str):
        raise ValueError("image_path must be a string or null")
    goal = payload.get("goal")
    if goal is not None and not isinstance(goal, str):
        raise ValueError("goal must be a string or null")

    dry_run_raw = payload.get("dry_run", True)
    if not isinstance(dry_run_raw, bool):
        raise ValueError("dry_run must be a boolean")

    return Snapshot(
        request_id=payload["request_id"],
        timestamp_ms=payload["timestamp_ms"],
        active_app=active_app,
        window_title=window_title,
        display=display,
        screen_diff_pct=float(screen_diff_raw),
        ax_tree=tuple(nodes),
        image_path=image_path,
        goal=goal,
        dry_run=dry_run_raw,
    )


def validate_action(payload: Dict[str, Any]) -> ActionCommand:
    """Validate and deserialize a raw action command JSON dict."""
    if not isinstance(payload, dict):
        raise ValueError("Action payload must be a JSON object")
    extra = set(payload.keys()) - {"action", "params", "target_id", "reason", "dry_run", "risk"}
    if extra:
        raise ValueError(f"Unexpected action fields: {sorted(extra)}")
    for key in ("action", "params", "dry_run", "risk"):
        if key not in payload:
            raise ValueError(f"Missing required action field: {key}")
    target_id = payload.get("target_id")
    if target_id is not None and not isinstance(target_id, str):
        raise ValueError("target_id must be a string or null")
    reason = payload.get("reason", "")
    if not isinstance(reason, str):
        raise ValueError("reason must be a string")
    return ActionCommand(
        action=payload["action"],
        params=payload["params"],
        target_id=target_id,
        reason=reason,
        dry_run=payload["dry_run"],
        risk=payload["risk"],
    )
