---
paths:
  - '**/*.rs'
  - '**/Cargo.toml'
description: When working on Rust files, apply hook configuration and formatter/linter
  recommendations.
---

# Rust Hooks

## Hook commands

`hooks-workflow` reads only the `json hook-commands` block below. Each entry has an
`event` (`PreToolUse`, `PostToolUse` or `Stop`), a tool `matcher` (empty for `Stop`) and
a shell `command`. Claude passes the tool input as JSON on stdin, so per-file commands
read `tool_input.file_path` with `jq`. Commands use project-local tools.

```json hook-commands
[
  {
    "event": "Stop",
    "matcher": "",
    "command": "cargo fmt"
  },
  {
    "event": "Stop",
    "matcher": "",
    "command": "cargo clippy --quiet"
  }
]
```
