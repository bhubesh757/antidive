"""Small, dependency-free redaction helpers for prompt and trace text."""

from __future__ import annotations

import re


_PRIVATE_KEY_BLOCK = re.compile(
    r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?-----END [A-Z0-9 ]*PRIVATE KEY-----",
    re.DOTALL,
)
_BEARER_TOKEN = re.compile(r"(?i)(\bBearer\s+)[^\s,;\"']+")
_JWT = re.compile(r"\beyJ[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]{1,}\.[A-Za-z0-9_-]*(?![A-Za-z0-9_-])")
_PROVIDER_API_KEY = re.compile(
    r"(?<![A-Za-z0-9])(?:"
    r"sk-(?:ant-|proj-)?[A-Za-z0-9_-]{16,}|"
    r"AIza[0-9A-Za-z_-]{30,}|"
    r"(?:AKIA|ASIA)[0-9A-Z]{16}"
    r")(?![A-Za-z0-9])"
)
_NAMED_API_KEY = re.compile(
    r"(?i)(\b[A-Z0-9_.-]*(?:api[_-]?key|access[_-]?token|secret[_-]?key)\s*[:=]\s*)"
    r"(?:\"[^\"]*\"|'[^']*'|[^\s,;]+)"
)
_AWS_SECRET_ASSIGNMENT = re.compile(
    r"(?i)(\b(?:aws_)?secret_access_key\s*[:=]\s*)[A-Za-z0-9/+=_-]{16,}"
)
_PASSWORD_ASSIGNMENT = re.compile(
    r"(?i)(\b(?:password|passwd|pwd)\s*=\s*)(?:\"[^\"]*\"|'[^']*'|[^\s,;]+)"
)


def redact_text(text: str) -> str:
    """Mask common provider credentials, tokens, key blocks, and passwords."""
    if not isinstance(text, str):
        raise TypeError("text must be a string")

    redacted = _PRIVATE_KEY_BLOCK.sub("[REDACTED_SECRET]", text)
    redacted = _BEARER_TOKEN.sub(r"\1[REDACTED_SECRET]", redacted)
    redacted = _JWT.sub("[REDACTED_JWT]", redacted)
    redacted = _AWS_SECRET_ASSIGNMENT.sub(r"\1[REDACTED_SECRET]", redacted)
    redacted = _NAMED_API_KEY.sub(r"\1[REDACTED_API_KEY]", redacted)
    redacted = _PROVIDER_API_KEY.sub("[REDACTED_API_KEY]", redacted)
    redacted = _PASSWORD_ASSIGNMENT.sub(r"\1[REDACTED_SECRET]", redacted)
    return redacted
