"""Tests for AntiDive stdlib MCP server (JSON-RPC 2.0 over stdio)."""

from __future__ import annotations

import io
import json
import unittest

from antidive_brain.mcp_server import handle_mcp_request, serve_stdio


class MCPServerTest(unittest.TestCase):
    def test_initialize_and_tools_list(self) -> None:
        init_resp = handle_mcp_request({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}})
        self.assertEqual(init_resp["result"]["serverInfo"]["name"], "antidive-mcp")
        self.assertIsNone(handle_mcp_request({"jsonrpc": "2.0", "method": "notifications/initialized"}))

        list_resp = handle_mcp_request({"jsonrpc": "2.0", "id": 2, "method": "tools/list"})
        tool_names = {t["name"] for t in list_resp["result"]["tools"]}
        self.assertEqual(
            tool_names,
            {
                "antidive_health",
                "antidive_get_policy",
                "antidive_redact_text",
                "antidive_check_safety",
                "antidive_preview_step",
            },
        )

    def test_tools_call_safety_and_forced_dry_run(self) -> None:
        health = handle_mcp_request(
            {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "antidive_health", "arguments": {}}}
        )
        self.assertFalse(health["result"]["isError"])
        self.assertTrue(json.loads(health["result"]["content"][0]["text"])["default_dry_run"])

        policy = handle_mcp_request(
            {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "antidive_get_policy", "arguments": {}}}
        )
        self.assertIn("AXSecureTextField", json.loads(policy["result"]["content"][0]["text"])["blocked_roles"])

        redacted = handle_mcp_request(
            {
                "jsonrpc": "2.0",
                "id": 5,
                "method": "tools/call",
                "params": {"name": "antidive_redact_text", "arguments": {"text": "key=sk-proj-1234567890abcdef"}},
            }
        )
        self.assertNotIn("sk-proj-1234567890abcdef", redacted["result"]["content"][0]["text"])

        snap = {
            "request_id": "mcp_1",
            "timestamp_ms": 1,
            "active_app": "Mail",
            "window_title": "Draft",
            "display": {"width": 1440, "height": 900, "scale": 2.0},
            "screen_diff_pct": 12.0,
            "dry_run": False,
            "ax_tree": [
                {"id": "ax_1", "role": "button", "label": "Send", "bounds": [10, 10, 50, 24], "enabled": True, "focused": False}
            ],
        }
        safety = handle_mcp_request(
            {
                "jsonrpc": "2.0",
                "id": 6,
                "method": "tools/call",
                "params": {
                    "name": "antidive_check_safety",
                    "arguments": {
                        "snapshot": snap,
                        "action": {"action": "click", "params": {"x": 20, "y": 20}, "target_id": "ax_1", "dry_run": False, "risk": "allow"},
                    },
                },
            }
        )
        self.assertEqual(json.loads(safety["result"]["content"][0]["text"])["risk"], "confirm")

        preview = handle_mcp_request(
            {"jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": {"name": "antidive_preview_step", "arguments": {"snapshot": snap}}}
        )
        preview_payload = json.loads(preview["result"]["content"][0]["text"])
        self.assertTrue(preview_payload["dry_run"])

    def test_error_handling_and_stdio_loop(self) -> None:
        bad_method = handle_mcp_request({"jsonrpc": "2.0", "id": 8, "method": "nope"})
        self.assertEqual(bad_method["error"]["code"], -32601)

        unknown_tool = handle_mcp_request(
            {"jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": {"name": "exec_shell", "arguments": {}}}
        )
        self.assertTrue(unknown_tool["result"]["isError"])

        stdin = io.StringIO("{not json\n" + json.dumps({"jsonrpc": "2.0", "id": 10, "method": "tools/list"}) + "\n")
        stdout = io.StringIO()
        serve_stdio(stdin=stdin, stdout=stdout)
        lines = [json.loads(line) for line in stdout.getvalue().splitlines()]
        self.assertEqual(len(lines), 2)
        self.assertEqual(lines[0]["error"]["code"], -32700)
        self.assertEqual(lines[1]["id"], 10)


if __name__ == "__main__":
    unittest.main()
