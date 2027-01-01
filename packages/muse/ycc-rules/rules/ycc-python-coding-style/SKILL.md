---
name: ycc-python-coding-style
description: When working on Python files, apply formatting, types and idiomatic error
  handling. Applies to files matching **/*.py, **/*.pyi.
---

# Python Coding Style

## Standards

- Follow **PEP 8** conventions
- Use **type annotations** on all function signatures

## Immutability

Prefer immutable data structures:

```python
from dataclasses import dataclass

@dataclass(frozen=True)
class User:
    name: str
    email: str

from typing import NamedTuple

class Point(NamedTuple):
    x: float
    y: float
```

## Formatting

- Use `ruff format` for code formatting
- Use `ruff check --fix` for linting. It also sorts imports when the `I` rules are enabled

## Reference

See skill: `python-patterns` for comprehensive Python idioms and patterns.
