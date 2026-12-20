# ADR-001: Architecture Split (Hybrid Swift + Python vs. Pure Swift)

- **Status:** Accepted *(MVP defaults set to start building)*
- **Date:** 2026-12-20
- **Decision Makers:** Project owner

## Context
AntiDive needs two distinct capabilities:
1. Low-latency native macOS integration (`ScreenCaptureKit`, `AXUIElement`, `CGEvent`, transparent click-through `NSWindow`, Keychain, global hotkeys).
2. Rapid iteration on agent loops, prompt/context assembly, multi-provider LLM adapters, safety classifiers, and automated evals.

## Options Considered
1. **Option A — Hybrid Swift shell + Python agent brain** connected via local IPC (JSON-RPC over Unix socket or `127.0.0.1` HTTP).
2. **Option B — Pure Swift application** with native LLM clients and no external runtime.

## Decision
**Option A (Hybrid Swift + Python)** selected for MVP:
- Text-only input first (voice deferred to Phase 2).
- Safe-by-default `dry_run=true` on startup.
- Redacted local JSONL traces.
- Environment note (2026-12-20): Python 3.9.13, `uv 0.12.5`, and `pytest 7.4.0` are ready locally; Xcode Command Line Tools (`swift` / `xcodebuild`) are not yet installed (`/Library/Developer/CommandLineTools/usr/bin` missing), so Python `brain/` starts first while `macos/` contract is prepared.

## Consequences
### If Option A (Hybrid)
- **Pros:** Best macOS native control + fastest iteration on prompts/evals/adapters; clean process boundary between OS executor and LLM brain; easier sandboxing of untrusted processing.
- **Cons:** Must manage a local Python virtual environment during dev and packaging; small (~1–5 ms) IPC serialization overhead.

### If Option B (Pure Swift)
- **Pros:** Single `.app` bundle, simpler user install, zero Python dependency.
- **Cons:** More boilerplate for multi-provider adapters, context budgeting tools, and regression eval harnesses.
