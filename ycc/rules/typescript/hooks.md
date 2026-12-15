---
paths:
  - '**/*.ts'
  - '**/*.tsx'
  - '**/*.js'
  - '**/*.jsx'
description: When working on TypeScript/JavaScript files, apply hook configuration
  and formatter/linter recommendations.
---

# TypeScript/JavaScript Hooks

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
    "command": "jq -r '.tool_input.file_path // empty | select(test(\"\\\\.[cm]?[jt]sx?$\"))' | while IFS= read -r f; do npx --no-install prettier --write \"$f\"; done"
  },
  {
    "event": "Stop",
    "matcher": "",
    "command": "npx --no-install tsc --noEmit --pretty false"
  }
]
```

## Warnings

- Warn about `console.log` in edited files, and audit modified files for it before the session ends
