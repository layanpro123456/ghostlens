"""Sanitizers for non-standard JSON tokens emitted by Mirage."""

from __future__ import annotations

import json
import math
import re
from typing import Any

# Matches either a JSON string literal (preserved as-is) or an unquoted
# non-finite numeric token (-nan, nan, NaN, -Infinity, Infinity, -inf, inf).
_NON_FINITE_TOKEN_RE = re.compile(
    r'("(?:\\.|[^"\\])*")|(?<![\w."])[-+]?(?:nan|NaN|Infinity|inf)(?![\w."])'
)


def sanitize_mirage_json_str(raw: str) -> str:
    """Replace unquoted -nan, NaN, and Infinity tokens with JSON null.

    String literals (such as OCR text containing the word 'NaN') are preserved.
    """

    def _replace(match: re.Match[str]) -> str:
        if match.group(1) is not None:
            return match.group(1)
        return "null"

    return _NON_FINITE_TOKEN_RE.sub(_replace, raw)


def sanitize_mirage_data(value: Any) -> Any:
    """Recursively replace non-finite floats (NaN, +/-Inf) with None in Python objects."""
    if isinstance(value, float):
        return None if not math.isfinite(value) else value
    if isinstance(value, list):
        return [sanitize_mirage_data(item) for item in value]
    if isinstance(value, tuple):
        return [sanitize_mirage_data(item) for item in value]
    if isinstance(value, dict):
        return {k: sanitize_mirage_data(v) for k, v in value.items()}
    return value


def loads_mirage_json(raw: str | bytes) -> Any:
    """Sanitize a raw Mirage JSON payload and parse it safely into Python objects."""
    text = raw.decode("utf-8") if isinstance(raw, bytes) else raw
    cleaned = sanitize_mirage_json_str(text)
    parsed = json.loads(cleaned)
    return sanitize_mirage_data(parsed)
