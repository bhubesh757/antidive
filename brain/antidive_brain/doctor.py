"""Environment & contract readiness check (`python3 -m antidive_brain.doctor`)."""

from __future__ import annotations

import json
from pathlib import Path
import shutil
import sys
from typing import Dict, List

REPO_ROOT = Path(__file__).resolve().parents[2]
SCHEMA_FILES = (
    "schemas/snapshot.schema.json",
    "schemas/action.schema.json",
    "schemas/safety_policy.json",
)


def run_doctor(repo_root: Path = REPO_ROOT) -> Dict[str, object]:
    checks: List[Dict[str, object]] = []

    py_ok = sys.version_info >= (3, 9)
    checks.append({"name": "python>=3.9", "ok": py_ok, "detail": f"{sys.version_info.major}.{sys.version_info.minor}.{sys.version_info.micro}"})

    for rel in SCHEMA_FILES:
        path = repo_root / rel
        try:
            json.loads(path.read_text(encoding="utf-8"))
            checks.append({"name": rel, "ok": True, "detail": "valid JSON"})
        except Exception as exc:
            checks.append({"name": rel, "ok": False, "detail": str(exc)})

    swift_path = shutil.which("swift")
    clt_ok = Path("/Library/Developer/CommandLineTools/usr/bin/swift").exists() or Path("/Applications/Xcode.app").exists()
    checks.append(
        {
            "name": "macos_swift_toolchain",
            "ok": bool(swift_path and clt_ok),
            "detail": "ready" if (swift_path and clt_ok) else "missing (run: xcode-select --install)",
        }
    )

    cargo_path = shutil.which("cargo")
    checks.append(
        {
            "name": "rust_toolchain_optional",
            "ok": bool(cargo_path),
            "detail": cargo_path or "not installed (optional Phase 3 cross-platform only)",
        }
    )

    pytest_path = shutil.which("pytest")
    checks.append(
        {
            "name": "pytest_optional",
            "ok": bool(pytest_path),
            "detail": pytest_path or "not on PATH (stdlib unittest works)",
        }
    )

    return {
        "core_ready": all(bool(c["ok"]) for c in checks if c["name"] in {"python>=3.9", *SCHEMA_FILES}),
        "checks": checks,
    }


def main() -> None:
    report = run_doctor()
    for item in report["checks"]:  # type: ignore[union-attr]
        badge = "OK  " if item["ok"] else "MISS"
        print(f"[{badge}] {item['name']}: {item['detail']}")
    print(f"\ncore_ready={report['core_ready']}")


if __name__ == "__main__":
    main()
