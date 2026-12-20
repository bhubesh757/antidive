"""CLI entry point: python3 -m antidive_brain."""

from __future__ import annotations

import argparse
from pathlib import Path

from .ipc_server import run_server


def main() -> None:
    parser = argparse.ArgumentParser(description="AntiDive Python agent brain IPC server")
    parser.add_argument("--host", default="127.0.0.1", help="Loopback host (default: 127.0.0.1)")
    parser.add_argument("--port", type=int, default=8765, help="Port to bind (default: 8765)")
    parser.add_argument("--mode", choices=("brain", "stub"), default="brain", help="Handler mode (default: brain)")
    parser.add_argument(
        "--adapter",
        choices=("mock", "openai_compat"),
        default="mock",
        help="Model adapter for brain mode (default: mock)",
    )
    parser.add_argument("--trace-path", type=Path, default=None, help="Optional redacted JSONL trace output path")
    args = parser.parse_args()
    run_server(
        host=args.host,
        port=args.port,
        mode=args.mode,
        adapter_name=args.adapter,
        trace_path=args.trace_path,
    )


if __name__ == "__main__":
    main()
