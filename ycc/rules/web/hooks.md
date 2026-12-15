---
description: When working on web frontend files, apply hook configuration and formatter/linter
  recommendations.
paths:
  - '**/*.html'
  - '**/*.css'
  - '**/*.scss'
  - '**/*.sass'
  - '**/*.less'
  - '**/*.js'
  - '**/*.mjs'
  - '**/*.cjs'
  - '**/*.ts'
  - '**/*.mts'
  - '**/*.cts'
  - '**/*.jsx'
  - '**/*.tsx'
  - '**/*.vue'
  - '**/*.svelte'
---

# Web Hooks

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
    "command": "jq -r '.tool_input.file_path // empty | select(test(\"\\\\.([cm]?[jt]sx?|html|vue|svelte|s?css|sass|less)$\"))' | while IFS= read -r f; do pnpm prettier --write \"$f\"; done"
  },
  {
    "event": "PostToolUse",
    "matcher": "Write|Edit|MultiEdit",
    "command": "jq -r '.tool_input.file_path // empty | select(test(\"\\\\.([cm]?[jt]sx?|vue|svelte)$\"))' | while IFS= read -r f; do pnpm eslint --fix \"$f\"; done"
  },
  {
    "event": "PostToolUse",
    "matcher": "Write|Edit|MultiEdit",
    "command": "jq -r '.tool_input.file_path // empty | select(test(\"\\\\.(s?css|sass|less)$\"))' | while IFS= read -r f; do pnpm stylelint --fix \"$f\"; done"
  },
  {
    "event": "PreToolUse",
    "matcher": "Write",
    "command": "node -e \"let d='';process.stdin.on('data',c=>d+=c);process.stdin.on('end',()=>{const i=JSON.parse(d);const c=i.tool_input?.content||'';const lines=c.split('\\n').length;if(lines>800){console.error('[Hook] BLOCKED: File exceeds 800 lines ('+lines+' lines)');console.error('[Hook] Split into smaller modules');process.exit(2)}})\""
  },
  {
    "event": "Stop",
    "matcher": "",
    "command": "pnpm build"
  }
]
```

Use `yarn` or `npm exec --` in place of `pnpm` when the repo uses them. Do not wire hooks
to remote one-off package execution.

## Ordering

Recommended order:

1. format
2. lint
3. build verification

Type checking lives in the TypeScript hook rules.
