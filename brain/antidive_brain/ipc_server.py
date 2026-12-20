"""Local loopback JSON-RPC IPC server between macOS Swift shell and Python brain."""

from __future__ import annotations

import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import threading
from typing import Any, Callable, Dict, Optional, Tuple

from .adapters.base import ModelAdapter
from .adapters.mock_adapter import MockAdapter
from .agent_loop import AgentLoop
from .models import ActionCommand, Snapshot, validate_snapshot
from .narration import narrate

StepHandler = Callable[[Snapshot], ActionCommand]
MAX_BODY_BYTES = 2 * 1024 * 1024  # 2 MiB hard cap per snapshot payload
DEFAULT_POLICY_PATH = Path(__file__).resolve().parents[2] / "schemas" / "safety_policy.json"


def load_safety_policy(policy_path: Path = DEFAULT_POLICY_PATH) -> Dict[str, Any]:
    """Load the canonical safety policy JSON shared with the macOS shell."""
    return json.loads(policy_path.read_text(encoding="utf-8"))


def default_stub_handler(snapshot: Snapshot) -> ActionCommand:
    """Safe dry-run stub used in Increment 1 before the full agent loop is wired."""
    first = snapshot.ax_tree[0] if snapshot.ax_tree else None
    if first is not None and snapshot.dry_run:
        return ActionCommand(
            action="highlight_overlay",
            params={"bounds": list(first.bounds), "label": first.label or first.role, "style": "box"},
            target_id=first.id,
            reason="Inc 1 dry-run stub: highlight first visible AX element",
            dry_run=True,
            risk="allow",
        )
    return ActionCommand(
        action="ask_user",
        params={"question": "Stub mode active. No executable action taken."},
        reason="Inc 1 safe stub",
        dry_run=True,
        risk="allow",
    )


def build_adapter(adapter_name: str = "mock") -> ModelAdapter:
    """Build a model adapter from config/env without logging or embedding API keys."""
    if adapter_name == "mock":
        return MockAdapter()
    if adapter_name == "openai_compat":
        # Lazy import keeps default offline/mock mode completely decoupled from provider adapters.
        from .adapters.openai_compat import OpenAICompatibleAdapter

        base_url = os.environ.get("ANTIDIVE_BASE_URL", "http://127.0.0.1:11434/v1")
        model = os.environ.get("ANTIDIVE_MODEL", "qwen2.5-vl")
        api_key_env = os.environ.get("ANTIDIVE_API_KEY_ENV", "OPENAI_API_KEY")
        return OpenAICompatibleAdapter(base_url=base_url, model=model, api_key_env=api_key_env)
    raise ValueError(f"Unsupported adapter: {adapter_name!r}")


def create_brain_step_handler(
    agent_loop: Optional[AgentLoop] = None,
    policy_path: Path = DEFAULT_POLICY_PATH,
    adapter_name: str = "mock",
    trace_path: Optional[Path] = None,
    loop_lock: Optional[threading.Lock] = None,
) -> Tuple[AgentLoop, StepHandler]:
    """Create a thread-safe AgentLoop wired as a StepHandler (defaults to offline MockAdapter)."""
    policy = load_safety_policy(policy_path) if agent_loop is None else agent_loop.policy
    loop = agent_loop or AgentLoop(adapter=build_adapter(adapter_name), policy=policy, trace_path=trace_path)
    lock = loop_lock or threading.Lock()

    def handle_step(snapshot: Snapshot) -> ActionCommand:
        with lock:
            return loop.step(snapshot, current_task=snapshot.goal or "")

    return loop, handle_step


def create_server(
    host: str = "127.0.0.1",
    port: int = 8765,
    step_handler: Optional[StepHandler] = None,
    policy_path: Path = DEFAULT_POLICY_PATH,
    on_reset: Optional[Callable[[], None]] = None,
    adapter_name: str = "stub",
) -> ThreadingHTTPServer:
    """Create a loopback-only HTTP server exposing /health, /policy, /step, /abort, and /reset."""
    if host not in {"127.0.0.1", "localhost", "::1"}:
        raise ValueError("IPC server must bind to loopback only (127.0.0.1 / localhost / ::1)")

    handler_fn = step_handler or default_stub_handler
    abort_lock = threading.Lock()
    state = {"aborted": False}

    class AntiDiveHandler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            # Suppress raw request logging to avoid leaking screen metadata or secrets.
            return

        def _send_json(self, status: int, body: Dict[str, Any]) -> None:
            encoded = json.dumps(body).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)

        def do_GET(self) -> None:  # noqa: N802
            if self.path == "/health":
                with abort_lock:
                    aborted = state["aborted"]
                self._send_json(
                    200,
                    {
                        "status": "ok",
                        "service": "antidive-brain",
                        "default_dry_run": True,
                        "aborted": aborted,
                        "adapter": adapter_name,
                    },
                )
                return
            if self.path == "/policy":
                try:
                    policy = load_safety_policy(policy_path)
                except (OSError, json.JSONDecodeError):
                    self._send_json(500, {"error": "policy_unavailable"})
                    return
                self._send_json(200, policy)
                return
            self._send_json(404, {"error": "not_found"})

        def do_POST(self) -> None:  # noqa: N802
            if self.path == "/abort":
                with abort_lock:
                    state["aborted"] = True
                self._send_json(200, {"status": "aborted"})
                return

            if self.path == "/reset":
                with abort_lock:
                    state["aborted"] = False
                if on_reset is not None:
                    on_reset()
                self._send_json(200, {"status": "ok", "aborted": False})
                return

            if self.path != "/step":
                self._send_json(404, {"error": "not_found"})
                return

            with abort_lock:
                if state["aborted"]:
                    self._send_json(
                        200,
                        ActionCommand(
                            action="finish",
                            params={"summary": "Session aborted by kill switch."},
                            reason="kill_switch_active",
                            dry_run=True,
                            risk="allow",
                        ).to_dict(),
                    )
                    return

            length_header = self.headers.get("Content-Length")
            try:
                content_length = int(length_header) if length_header is not None else -1
            except ValueError:
                self._send_json(400, {"error": "invalid_content_length"})
                return

            if content_length < 0 or content_length > MAX_BODY_BYTES:
                self._send_json(400, {"error": "invalid_payload_size"})
                return

            raw = self.rfile.read(content_length)
            if len(raw) != content_length:
                self._send_json(400, {"error": "truncated_payload"})
                return

            try:
                payload = json.loads(
                    raw.decode("utf-8"),
                    parse_constant=lambda c: (_ for _ in ()).throw(ValueError(f"Invalid JSON constant: {c}")),
                )
            except (UnicodeDecodeError, json.JSONDecodeError, ValueError):
                self._send_json(400, {"error": "invalid_json"})
                return

            try:
                snapshot = validate_snapshot(payload)
            except ValueError as exc:
                self._send_json(400, {"error": str(exc)})
                return

            try:
                command = handler_fn(snapshot)
            except Exception:
                self._send_json(500, {"error": "internal_step_error"})
                return

            # Enforce dry_run in code at the IPC boundary regardless of handler output.
            if snapshot.dry_run and not command.dry_run:
                command = ActionCommand(
                    action=command.action,
                    params=command.params,
                    target_id=command.target_id,
                    reason=command.reason,
                    dry_run=True,
                    risk=command.risk,
                )

            body = command.to_dict()
            body["narration"] = narrate(command, snapshot)
            self._send_json(200, body)

    return ThreadingHTTPServer((host, port), AntiDiveHandler)


def run_server(
    host: str = "127.0.0.1",
    port: int = 8765,
    mode: str = "brain",
    adapter_name: str = "mock",
    trace_path: Optional[Path] = None,
) -> Tuple[str, int]:
    """Start the local IPC server and serve until interrupted."""
    if mode == "brain":
        loop_lock = threading.Lock()
        loop, handler = create_brain_step_handler(
            adapter_name=adapter_name,
            trace_path=trace_path,
            loop_lock=loop_lock,
        )

        def reset_loop() -> None:
            with loop_lock:
                loop.reset()

        server = create_server(
            host=host, port=port, step_handler=handler, on_reset=reset_loop, adapter_name=adapter_name
        )
    else:
        server = create_server(host=host, port=port, step_handler=default_stub_handler)
    bound_host, bound_port = server.server_address[:2]
    print(f"antidive-brain ({mode}/{adapter_name}) listening on http://{bound_host}:{bound_port}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return str(bound_host), int(bound_port)
