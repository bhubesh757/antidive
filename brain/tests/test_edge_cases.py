"""Edge-case, retry/backoff, rolling-summary, and IPC boundary tests."""

from __future__ import annotations

import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest import mock
import urllib.error

from antidive_brain import AXNode, DisplayInfo, Snapshot
from antidive_brain.adapters import MockAdapter, OpenAICompatibleAdapter
from antidive_brain.agent_loop import AgentLoop
from antidive_brain.context_assembler import assemble_context
from antidive_brain.ipc_server import (
    MAX_BODY_BYTES,
    build_adapter,
    create_brain_step_handler,
    create_server,
)


def _snap(req_id: str = "r1", diff: float = 15.0, label: str = "OK") -> Snapshot:
    return Snapshot(
        request_id=req_id,
        timestamp_ms=1766218000000,
        active_app="Notes",
        window_title="Main",
        display=DisplayInfo(width=1440, height=900, scale=2.0),
        screen_diff_pct=diff,
        ax_tree=(AXNode(id="ax_1", role="button", label=label, bounds=(10, 10, 40, 24)),),
        goal="Check edge cases",
        dry_run=True,
    )


def _invoke(handler_cls, method: str, path: str, body: bytes = b"", content_length=None):
    h = object.__new__(handler_cls)
    h.path = path
    h.rfile = io.BytesIO(body)
    h.wfile = io.BytesIO()
    h.headers = {"Content-Length": str(len(body) if content_length is None else content_length)}
    captured = {}
    h.send_response = lambda code: captured.setdefault("status", code)
    h.send_header = lambda k, v: None
    h.end_headers = lambda: None
    getattr(h, f"do_{method}")()
    return captured["status"], json.loads(h.wfile.getvalue().decode("utf-8"))


class EdgeCasesTest(unittest.TestCase):
    def test_openai_compat_retries_transient_then_succeeds(self) -> None:
        attempts = {"count": 0}
        sleeps = []

        def flaky_transport(url, headers, body, timeout_s):
            attempts["count"] += 1
            if attempts["count"] == 1:
                raise urllib.error.URLError("temporary reset")
            return {
                "choices": [
                    {"message": {"content": '{"action":"finish","params":{"summary":"ok"},"dry_run":true,"risk":"allow"}'}}
                ]
            }

        adapter = OpenAICompatibleAdapter(
            base_url="http://127.0.0.1:11434/v1",
            model="local-vl",
            api_key="",
            max_retries=2,
            backoff_s=0.1,
            transport=flaky_transport,
            sleep_fn=sleeps.append,
        )
        snap = _snap()
        cmd = adapter.propose_action(assemble_context(snap, "finish"), snap)
        self.assertEqual(cmd.action, "finish")
        self.assertEqual(attempts["count"], 2)
        self.assertEqual(sleeps, [0.1])

    def test_openai_compat_stops_after_max_retries(self) -> None:
        attempts = {"count": 0}

        def always_fail(url, headers, body, timeout_s):
            attempts["count"] += 1
            raise TimeoutError("timed out")

        adapter = OpenAICompatibleAdapter(
            base_url="http://127.0.0.1:11434/v1",
            model="local-vl",
            api_key="",
            max_retries=2,
            backoff_s=0.0,
            transport=always_fail,
            sleep_fn=lambda _: None,
        )
        snap = _snap()
        cmd = adapter.propose_action(assemble_context(snap, "fail"), snap)
        self.assertEqual(cmd.action, "ask_user")
        self.assertEqual(attempts["count"], 3)

    def test_agent_loop_rolls_history_summary_after_four_turns(self) -> None:
        loop = AgentLoop(adapter=MockAdapter(), max_steps=10)
        for i in range(6):
            loop.step(_snap(req_id=f"r_{i}", diff=20.0, label="Btn \u2705"))
        self.assertEqual(len(loop.recent_turns), 4)
        self.assertIn("Step 1:", loop.history_summary)
        self.assertIn("Step 2:", loop.history_summary)

    def test_ipc_boundary_errors_and_trace_path(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            trace_file = Path(tmp) / "ipc.jsonl"
            loop, handler = create_brain_step_handler(adapter_name="mock", trace_path=trace_file)
            srv = create_server(host="127.0.0.1", port=0, step_handler=handler, on_reset=loop.reset)
            try:
                cls = srv.RequestHandlerClass
                self.assertEqual(_invoke(cls, "POST", "/step", b"{}", content_length="abc")[0], 400)
                self.assertEqual(_invoke(cls, "POST", "/step", b"{}", content_length=MAX_BODY_BYTES + 1)[0], 400)
                self.assertEqual(_invoke(cls, "POST", "/step", b"\xff\xfe")[0], 400)
                self.assertEqual(_invoke(cls, "POST", "/step", b'{"request_id": "x"}')[0], 400)
                payload = json.dumps(
                    {
                        "request_id": "t1",
                        "timestamp_ms": 1,
                        "active_app": "Notes",
                        "window_title": "W",
                        "display": {"width": 1440, "height": 900, "scale": 2.0},
                        "screen_diff_pct": 12.0,
                        "dry_run": True,
                        "ax_tree": [
                            {"id": "ax_1", "role": "button", "label": "Save sk-proj-secret1234567890", "bounds": [0, 0, 20, 20], "enabled": True, "focused": False}
                        ],
                    }
                ).encode()
                code, _ = _invoke(cls, "POST", "/step", payload)
                self.assertEqual(code, 200)
                self.assertTrue(trace_file.exists())
                self.assertNotIn("sk-proj-secret1234567890", trace_file.read_text(encoding="utf-8"))
            finally:
                srv.server_close()

    def test_build_adapter_env_config_and_validation(self) -> None:
        self.assertIsInstance(build_adapter("mock"), MockAdapter)
        with mock.patch.dict(
            os.environ,
            {"ANTIDIVE_BASE_URL": "http://127.0.0.1:8000/v1", "ANTIDIVE_MODEL": "demo-vl"},
            clear=False,
        ):
            adapter = build_adapter("openai_compat")
            self.assertIsInstance(adapter, OpenAICompatibleAdapter)
            self.assertEqual(adapter.base_url, "http://127.0.0.1:8000/v1")
            self.assertEqual(adapter.model, "demo-vl")
        with self.assertRaises(ValueError):
            build_adapter("unknown_provider")


if __name__ == "__main__":
    unittest.main()
