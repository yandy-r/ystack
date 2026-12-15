---
paths:
  - '**/*.py'
  - '**/*.pyi'
description: When working on Python files, apply hook configuration and formatter/linter
  recommendations.
---

# Python Hooks

## Hook commands

`hooks-workflow` reads only the `json hook-commands` block below. Each entry has an
`event` (`PreToolUse`, `PostToolUse` or `Stop`), a tool `matcher` (empty for `Stop`) and
a shell `command`. Claude passes the tool input as JSON on stdin, so per-file commands
read `tool_input.file_path` with `jq`. Commands use project-local tools.

```json hook-commands
[
  {
    "event": "PostToolUse",
    "matcher": "Write|Edit|MultiEdit",
    "command": "jq -r '.tool_input.file_path // empty | select(test(\"\\\\.pyi?$\"))' | while IFS= read -r f; do ruff format \"$f\"; done"
  },
  {
    "event": "PostToolUse",
    "matcher": "Write|Edit|MultiEdit",
    "command": "jq -r '.tool_input.file_path // empty | select(test(\"\\\\.pyi?$\"))' | while IFS= read -r f; do ruff check --fix \"$f\"; done"
  }
]
```

## Warnings

- Warn about `print()` statements in edited files (use `logging` module instead)
