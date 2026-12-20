"""Stdlib OpenAI-compatible chat/vision adapter (OpenAI, OpenRouter, DeepSeek, Ollama, LM Studio, vLLM)."""

from __future__ import annotations

import base64
import json
import os
from pathlib import Path
import time
from typing import Any, Callable, Dict, Optional
import urllib.error
import urllib.request

from ..models import ActionCommand, Snapshot, validate_action
from ..redactor import redact_text

TransportFn = Callable[[str, Dict[str, str], Dict[str, Any], float], Dict[str, Any]]
_MAX_IMAGE_BYTES = 5 * 1024 * 1024


def _default_transport(url: str, headers: Dict[str, str], body: Dict[str, Any], timeout_s: float) -> Dict[str, Any]:
    encoded = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(url, data=encoded, headers=headers, method="POST")
    with urllib.request.urlopen(req, timeout=timeout_s) as resp:
        return json.loads(resp.read().decode("utf-8"))


def _extract_json_object(raw: str) -> Dict[str, Any]:
    text = raw.strip()
    if text.startswith("```"):
        lines = text.splitlines()
        if len(lines) >= 3:
            text = "\n".join(lines[1:-1]).strip()
    start = text.find("{")
    end = text.rfind("}")
    if start == -1 or end == -1 or end < start:
        raise ValueError("Model response did not contain a JSON object")
    parsed = json.loads(text[start : end + 1])
    if not isinstance(parsed, dict):
        raise ValueError("Model JSON response must be an object")
    return parsed


class OpenAICompatibleAdapter:
    """Calls any `/v1/chat/completions` compatible endpoint without third-party SDKs."""

    def __init__(
        self,
        *,
        base_url: str,
        model: str,
        api_key: Optional[str] = None,
        api_key_env: str = "OPENAI_API_KEY",
        timeout_s: float = 20.0,
        max_retries: int = 2,
        backoff_s: float = 0.25,
        transport: Optional[TransportFn] = None,
        sleep_fn: Callable[[float], None] = time.sleep,
        allowed_image_root: Path = Path("/tmp/antidive"),
    ) -> None:
        self.base_url = base_url.rstrip("/")
        self.model = model
        self._api_key = api_key if api_key is not None else os.environ.get(api_key_env, "")
        self.timeout_s = float(timeout_s)
        self.max_retries = max(0, int(max_retries))
        self.backoff_s = max(0.0, float(backoff_s))
        self._transport = transport or _default_transport
        self._sleep = sleep_fn
        self._allowed_image_root = Path(allowed_image_root)

    def _image_data_url(self, image_path: str) -> str:
        """Encode one bounded capture image, refusing paths outside the capture directory."""
        try:
            allowed_root = self._allowed_image_root.resolve(strict=True)
            image_file = Path(image_path).resolve(strict=True)
            image_file.relative_to(allowed_root)
            if not image_file.is_file():
                raise ValueError
            with image_file.open("rb") as image_stream:
                image_bytes = image_stream.read(_MAX_IMAGE_BYTES + 1)
        except (OSError, RuntimeError, ValueError):
            raise ValueError("Snapshot image is unavailable or outside the allowed capture directory.") from None

        if not image_bytes or len(image_bytes) > _MAX_IMAGE_BYTES:
            raise ValueError("Snapshot image is empty or exceeds the 5 MiB limit.")
        if image_bytes.startswith(b"\xff\xd8\xff"):
            media_type = "image/jpeg"
        elif image_bytes.startswith(b"\x89PNG\r\n\x1a\n"):
            media_type = "image/png"
        else:
            raise ValueError("Snapshot image must be a JPEG or PNG.")
        encoded = base64.b64encode(image_bytes).decode("ascii")
        return f"data:{media_type};base64,{encoded}"

    def _build_payload(
        self,
        context: Dict[str, Any],
        snapshot: Optional[Snapshot] = None,
    ) -> Dict[str, Any]:
        sections = context.get("sections", {})
        user_content = "\n\n".join(
            [
                sections.get("memory", ""),
                sections.get("screen_context", ""),
                sections.get("history_summary", ""),
                sections.get("recent_turns", ""),
                sections.get("current_task", ""),
            ]
        ).strip()
        system_content = "\n\n".join(
            part for part in (sections.get("system", ""), sections.get("tools", "")) if part
        )
        if snapshot is not None and snapshot.image_path is not None:
            user_content: Any = [
                {"type": "text", "text": user_content},
                {
                    "type": "image_url",
                    "image_url": {"url": self._image_data_url(snapshot.image_path)},
                },
            ]
        return {
            "model": self.model,
            "temperature": 0,
            "messages": [
                {"role": "system", "content": system_content},
                {"role": "user", "content": user_content},
            ],
        }

    def propose_action(self, context: Dict[str, Any], snapshot: Snapshot) -> ActionCommand:
        url = f"{self.base_url}/chat/completions"
        headers: Dict[str, str] = {"Content-Type": "application/json"}
        if self._api_key:
            headers["Authorization"] = f"Bearer {self._api_key}"

        try:
            payload = self._build_payload(context, snapshot)
        except ValueError as exc:
            return ActionCommand(
                action="ask_user",
                params={"question": redact_text(str(exc))},
                reason="snapshot_image_unavailable",
                dry_run=True,
                risk="allow",
            )
        last_exc: Optional[Exception] = None
        for attempt in range(self.max_retries + 1):
            try:
                response = self._transport(url, headers, payload, self.timeout_s)
                raw_content = response["choices"][0]["message"]["content"]
                parsed = _extract_json_object(str(raw_content))
                # Enforce snapshot dry_run before validating.
                if snapshot.dry_run:
                    parsed["dry_run"] = True
                return validate_action(parsed)
            except (urllib.error.URLError, TimeoutError, OSError) as exc:
                last_exc = exc
                if attempt < self.max_retries:
                    self._sleep(self.backoff_s * (2 ** attempt))
                    continue
                break
            except (KeyError, IndexError, ValueError, json.JSONDecodeError) as exc:
                last_exc = exc
                break

        return ActionCommand(
            action="ask_user",
            params={"question": f"Model adapter error: {redact_text(str(last_exc))}"},
            reason="adapter_error_fallback",
            dry_run=True,
            risk="allow",
        )
