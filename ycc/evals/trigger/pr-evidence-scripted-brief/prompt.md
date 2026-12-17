---
description: Trigger test for the pr-evidence skill inside a scripted task brief
tags: [trigger]
max_turns: 8
allowed_tools: [Read, Glob, Grep, Skill]
---

The fix for the locked quote controls is committed on fix/quote-lock. Finish the workflow:

## Workflow

- Fill the repo's PR template honestly (Summary, Changes, Testing, Reviewer Notes).
- Branch + PR into main with Closes #42 in the body.
- Watch CI with gh pr checks --watch, then squash-merge when green.

## Must Not Do

- no force pushes, never --admin
