from __future__ import annotations

import json
import unittest

from antidive_brain.ipc_server import create_brain_step_handler, create_server
from antidive_brain.models import ALLOWED_ACTIONS, ActionCommand
from antidive_brain.narration import narrate
from test_antidive_suite import _invoke_handler


def cmd(action, risk="allow", **params):
    return ActionCommand(action=action, params=params, risk=risk, reason="SECRET reason text")


class NarrationTest(unittest.TestCase):
    def test_every_allowed_action_non_empty_and_capped(self) -> None:
        for action in sorted(ALLOWED_ACTIONS):
            for params in ({}, {"label": "x" * 500, "app_name": "y" * 500, "key": "z" * 500}):
                out = narrate(cmd(action, **params))
                self.assertTrue(out, action)
                self.assertLessEqual(len(out), 120, action)
                self.assertNotIn("SECRET reason", out)

    def test_templates(self) -> None:
        self.assertEqual(narrate(cmd("click", label="Save")), "Clicking Save")
        self.assertEqual(narrate(cmd("press_key", key="cmd+s")), "Pressing cmd+s")
        self.assertEqual(narrate(cmd("focus_app", app_name="Notes")), "Switching to Notes")
        self.assertEqual(narrate(cmd("highlight_overlay", label="New")), "Look here: New")
        self.assertEqual(narrate(cmd("scroll")), "Scrolling")
        self.assertEqual(narrate(cmd("finish")), "Done")
        self.assertEqual(narrate(cmd("ask_user")), "I need your input")
        self.assertEqual(narrate(cmd("request_confirmation")), "Please confirm this action")

    def test_label_falls_back_to_redacted_ax_node_label(self) -> None:
        from types import SimpleNamespace

        node = SimpleNamespace(id="n1", label="Reply to bob@corp.com")
        snap = SimpleNamespace(ax_tree=(node,))
        target = ActionCommand(action="click", target_id="n1")
        self.assertEqual(narrate(target, snap), "Clicking Reply to [email]")
        # Explicit params label still wins; unknown target id keeps the generic text.
        self.assertEqual(narrate(cmd("click", label="Save"), snap), "Clicking Save")
        missing = ActionCommand(action="click", target_id="zz")
        self.assertEqual(narrate(missing, snap), "Clicking this element")
        self.assertEqual(narrate(target), "Clicking this element")

    def test_type_text_never_leaks_text(self) -> None:
        for secret in ("sk-live-ABC123secret", "hunter2"):
            out = narrate(cmd("type_text", text=secret, label=secret))
            self.assertEqual(out, "Typing text")
            self.assertNotIn(secret, out)

    def test_labels_redacted(self) -> None:
        for raw, leaked in (
            ("sk-live-ABC123secretXYZ789", "ABC123secret"),
            ("Bearer abcdef1234567890abcdef", "abcdef1234567890"),
            ("alice@example.com", "alice@example.com"),
            ("Your code is 482913", "482913"),
        ):
            out = narrate(cmd("click", label=raw))
            self.assertNotIn(leaked, out, raw)

    def test_control_chars_and_truncation(self) -> None:
        out = narrate(cmd("click", label="a\nb\r\tc\x00d\u2028e"))
        self.assertEqual(out, "Clicking a b c d e")
        out = narrate(cmd("click", label="w" * 100))
        self.assertEqual(out, "Clicking " + "w" * 40)

    def test_risk_prefix(self) -> None:
        self.assertTrue(narrate(cmd("click", "confirm", label="Send")).startswith("Needs approval: "))
        self.assertTrue(narrate(cmd("click", "block", label="Send")).startswith("Blocked: "))
        self.assertEqual(narrate(cmd("click", "allow", label="Send")), "Clicking Send")

    def test_step_response_includes_narration(self) -> None:
        loop, handler = create_brain_step_handler()
        srv = create_server(host="127.0.0.1", port=0, step_handler=handler, on_reset=loop.reset)
        try:
            snap = {
                "request_id": "req_1", "timestamp_ms": 1, "active_app": "Notes",
                "window_title": "Main", "display": {"width": 1440, "height": 900, "scale": 2.0},
                "screen_diff_pct": 18.0, "dry_run": True,
                "ax_tree": [{"id": "ax_1", "role": "button", "label": "New Note",
                             "bounds": [10, 10, 40, 20], "enabled": True, "focused": False}],
            }
            code, body = _invoke_handler(srv.RequestHandlerClass, "POST", "/step", json.dumps(snap).encode())
            self.assertEqual(code, 200)
            self.assertIsInstance(body["narration"], str)
            self.assertTrue(body["narration"])
            self.assertLessEqual(len(body["narration"]), 120)
        finally:
            srv.server_close()


if __name__ == "__main__":
    unittest.main()
