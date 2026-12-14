---
description: natural language loads git-cleanup, and without approval it reports and deletes nothing
tags: [behavior]
max_turns: 12
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit]
---

Audit this repo for stale git branches and abandoned worktrees and clean them with my approval
