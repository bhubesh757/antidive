"""Safe, short, redacted spoken narration for an ActionCommand.

Built only from fixed templates plus sanitized label/app/key values. The
command's ``reason`` and typed text are never used (they may echo screen text).
"""

from __future__ import annotations

import re
from typing import Any

from .models import ActionCommand
from .redactor import redact_text

MAX_VALUE_LEN = 40
MAX_NARRATION_LEN = 120

_CONTROL = re.compile(r"[\x00-\x1f\x7f-\x9f\u2028\u2029]+")
_EMAIL = re.compile(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+")
_DIGIT_RUN = re.compile(r"\d[\d\s-]{2,}\d")  # OTPs, card/phone-like numbers
_KEY_NAME = re.compile(r"[^A-Za-z0-9+_ -]")

_TEMPLATES = {
    "click": "Clicking {label}",
    "double_click": "Double clicking {label}",
    "right_click": "Right clicking {label}",
    "type_text": "Typing text",
    "press_key": "Pressing {key}",
    "scroll": "Scrolling",
    "focus_app": "Switching to {app}",
    "highlight_overlay": "Look here: {label}",
    "request_confirmation": "Please confirm this action",
    "ask_user": "I need your input",
    "finish": "Done",
}
_PREFIX = {"confirm": "Needs approval: ", "block": "Blocked: "}


def _clean(value: Any) -> str:
    if not isinstance(value, str):
        return ""
    text = redact_text(value)
    text = _EMAIL.sub("[email]", text)
    text = _DIGIT_RUN.sub("[number]", text)
    text = _CONTROL.sub(" ", text)
    text = " ".join(text.split())
    return text[:MAX_VALUE_LEN].strip()


def _key_name(params: dict) -> str:
    raw = params.get("key", params.get("keys"))
    if isinstance(raw, (list, tuple)):
        raw = "+".join(str(k) for k in raw)
    if not isinstance(raw, str):
        return "a key"
    text = " ".join(_KEY_NAME.sub("", raw).split())[:MAX_VALUE_LEN].strip()
    return text or "a key"


def _target_label(command: ActionCommand, snapshot: Any) -> Any:
    """AX label (never value) of the command's target node, if the snapshot has it."""
    if snapshot is None or command.target_id is None:
        return None
    for node in getattr(snapshot, "ax_tree", ()):
        if node.id == command.target_id:
            return node.label
    return None


def narrate(command: ActionCommand, snapshot: Any = None) -> str:
    template = _TEMPLATES.get(command.action, "Working")
    params = command.params
    label = _clean(params.get("label")) or _clean(_target_label(command, snapshot))
    text = template.format(
        label=label or "this element",
        app=_clean(params.get("app_name")) or "another app",
        key=_key_name(params) if command.action == "press_key" else "",
    )
    return (_PREFIX.get(command.risk, "") + text)[:MAX_NARRATION_LEN]
