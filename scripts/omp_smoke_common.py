"""Decode recorded OMP smoke results."""

import json
from pathlib import Path
from typing import Any


class SmokeError(Exception):
    """A recorded OMP result contradicts expected behavior."""


def load_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise SmokeError(f"{path}: unreadable JSON: {exc}") from exc
