"""Minimal stdlib MCP (JSON-RPC 2.0 over stdio) server for AntiDive — inspired by Freefall.

Exposes strictly safe, read-only / dry-run tools (zero OS CGEvent execution over MCP):
- antidive_health
- antidive_get_policy
- antidive_redact_text
- antidive_check_safety
- antidive_preview_step (always forces dry_run=True)
"""

from __future__ import annotations

import json
from pathlib import Path
import sys
from typing import Any, Dict, List, Optional, TextIO

from . import __version__
from .adapters import MockAdapter
from .agent_loop import AgentLoop
from .models import validate_action, validate_snapshot
from .redactor import redact_text
from .safety_gate import classify_action

_POLICY_PATH = Path(__file__).resolve().parents[2] / "schemas" / "safety_policy.json"


def _load_policy() -> Dict[str, Any]:
    return json.loads(_POLICY_PATH.read_text(encoding="utf-8"))

PROTOCOL_VERSION = "2024-11-05"

MCP_TOOLS: List[Dict[str, Any]] = [
    {
        "name": "antidive_health",
        "description": "Check AntiDive brain readiness and default safety flags (read-only).",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
    },
    {
        "name": "antidive_get_policy",
        "description": "Return the canonical schemas/safety_policy.json config (read-only).",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
    },
    {
        "name": "antidive_redact_text",
        "description": "Redact detected API keys, JWTs, Bearer tokens, private keys, and passwords from text.",
        "inputSchema": {
            "type": "object",
            "required": ["text"],
            "properties": {"text": {"type": "string"}},
            "additionalProperties": False,
        },
    },
    {
        "name": "antidive_check_safety",
        "description": "Classify an ActionCommand against a Snapshot and safety policy into allow | confirm | block.",
        "inputSchema": {
            "type": "object",
            "required": ["action", "snapshot"],
            "properties": {
                "action": {"type": "object"},
                "snapshot": {"type": "object"},
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "antidive_preview_step",
        "description": "Run one offline dry-run planning step (always forces dry_run=True, zero OS input).",
        "inputSchema": {
            "type": "object",
            "required": ["snapshot"],
            "properties": {"snapshot": {"type": "object"}},
            "additionalProperties": False,
        },
    },
]


def _jsonrpc_result(req_id: Any, result: Dict[str, Any]) -> Dict[str, Any]:
    return {"jsonrpc": "2.0", "id": req_id, "result": result}


def _jsonrpc_error(req_id: Any, code: int, message: str) -> Dict[str, Any]:
    return {"jsonrpc": "2.0", "id": req_id, "error": {"code": code, "message": message}}


def _tool_text(payload: Dict[str, Any], *, is_error: bool = False) -> Dict[str, Any]:
    return {
        "content": [{"type": "text", "text": json.dumps(payload, ensure_ascii=True)}],
        "isError": is_error,
    }


def _call_tool(name: str, arguments: Dict[str, Any]) -> Dict[str, Any]:
    if not isinstance(arguments, dict):
        return _tool_text({"error": "arguments must be an object"}, is_error=True)

    if name == "antidive_health":
        return _tool_text({"status": "ok", "service": "antidive-brain", "version": __version__, "default_dry_run": True})

    if name == "antidive_get_policy":
        return _tool_text(_load_policy())

    if name == "antidive_redact_text":
        text = arguments.get("text")
        if not isinstance(text, str):
            return _tool_text({"error": "text must be a string"}, is_error=True)
        return _tool_text({"redacted": redact_text(text)})

    if name == "antidive_check_safety":
        try:
            snap = validate_snapshot(arguments["snapshot"])
            cmd = validate_action(arguments["action"])
        except (KeyError, ValueError) as exc:
            return _tool_text({"error": str(exc)}, is_error=True)
        risk, reason = classify_action(cmd, snap)
        return _tool_text({"risk": risk, "reason": reason})

    if name == "antidive_preview_step":
        try:
            raw_snap = dict(arguments["snapshot"])
            # Force dry_run=True unconditionally for MCP calls.
            raw_snap["dry_run"] = True
            snap = validate_snapshot(raw_snap)
        except (KeyError, TypeError, ValueError) as exc:
            return _tool_text({"error": str(exc)}, is_error=True)
        loop = AgentLoop(adapter=MockAdapter())
        cmd = loop.step(snap)
        return _tool_text(cmd.to_dict())

    return _tool_text({"error": f"unknown_tool: {name}"}, is_error=True)


def handle_mcp_request(request: Dict[str, Any]) -> Optional[Dict[str, Any]]:
    """Handle one JSON-RPC 2.0 MCP message. Returns None for notifications."""
    if not isinstance(request, dict) or request.get("jsonrpc") != "2.0":
        return _jsonrpc_error(None, -32600, "Invalid Request")

    method = request.get("method")
    req_id = request.get("id")
    params = request.get("params") or {}

    if method == "notifications/initialized":
        return None

    if method == "initialize":
        return _jsonrpc_result(
            req_id,
            {
                "protocolVersion": PROTOCOL_VERSION,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "antidive-mcp", "version": __version__},
            },
        )

    if method == "tools/list":
        return _jsonrpc_result(req_id, {"tools": MCP_TOOLS})

    if method == "tools/call":
        if not isinstance(params, dict) or not isinstance(params.get("name"), str):
            return _jsonrpc_error(req_id, -32602, "Invalid params: tool name required")
        return _jsonrpc_result(req_id, _call_tool(params["name"], params.get("arguments") or {}))

    return _jsonrpc_error(req_id, -32601, f"Method not found: {method}")


def serve_stdio(stdin: TextIO = sys.stdin, stdout: TextIO = sys.stdout) -> None:
    """Serve newline-delimited JSON-RPC 2.0 MCP messages on stdio."""
    for line in stdin:
        raw = line.strip()
        if not raw:
            continue
        try:
            payload = json.loads(raw)
        except json.JSONDecodeError:
            resp = _jsonrpc_error(None, -32700, "Parse error")
        else:
            resp = handle_mcp_request(payload)
        if resp is not None:
            stdout.write(json.dumps(resp, ensure_ascii=True) + "\n")
            stdout.flush()


def main() -> None:
    serve_stdio()


if __name__ == "__main__":
    main()
