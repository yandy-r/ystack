---
name: shared-context
description: 'Creates verified shared.md research context through plan-workflow. Use when gathering codebase context, preparing shared context for parallel-plan, or researching without generating a plan.'
argument-hint: '[--team] [--store=local|linear] [feature-name] [--dry-run]'
allowed-tools:
  - Read
  - Grep
  - Glob
  - Write
  - Agent
  - TaskCreate
  - TaskUpdate
  - TaskList
  - TaskGet
  - SendMessage
  - Bash(ls:*)
  - Bash(cat:*)
  - Bash(test:*)
  - Bash(mkdir:*)
  - 'Bash(${CLAUDE_PLUGIN_ROOT}/skills/plan-workflow/scripts/check-state.sh:*)'
  - 'Bash(${CLAUDE_PLUGIN_ROOT}/skills/plan-workflow/scripts/validate-research-artifacts.sh:*)'
  - 'Bash(${CLAUDE_PLUGIN_ROOT}/skills/plan-workflow/scripts/validate-shared.sh:*)'
  - 'Bash(bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/resolve-artifact-store.sh":*)'
---

## Research-only mode

This skill always runs canonical `plan-workflow` with
`--research-only --no-checkpoint` (stop after `shared.md` + validation, print
summary, no interactive checkpoint), regardless of `$ARGUMENTS`.

**Flag policy (unambiguous):**

- Supported: the feature name, `--team`, `--dry-run`, `--store=local|linear`.
- Redundant — silently ignored because already forced: `--research-only`, `--no-checkpoint`.
- Every other flag (including `--plan-only`, `--no-worktree`, `--worktree`, `--visual`, `--optimized`, and any unknown `-`/`--` token) → abort with the usage error below. Do not read the canonical skill or write anything.

## Scope

Create research context files only. Leave `parallel-plan`, `implement-plan`,
implementation tasks, and application source edits for later workflow steps.

**Outputs**:

- `${research_dir}/research-architecture.md`
- `${research_dir}/research-patterns.md`
- `${research_dir}/research-integration.md`
- `${research_dir}/research-docs.md`
- `${shared_file}`

Canonical `plan-workflow` resolves these paths with the artifact-store `research-<lens>` and `shared` kinds. Local mode keeps today's `docs/plans/<feature>/` paths; linear mode resolves under `.ycc/artifacts/<feature>/`, places research under `research/`, and saves the research and shared documents to Linear.

Stop after creating the shared context files and displaying the summary.

---

# Shared Context (alias)

## Arguments

**Target**: `$ARGUMENTS`

- **--team**: Optional. (Claude Code only) Deploy researchers as teammates. Default is standalone parallel sub-agents via the `Agent` tool. Cursor and Codex bundles lack team tools — do not pass `--team` there.
- **--dry-run**: Show orchestration plan without creating files. Writes nothing.
- **feature-name**: Required. Feature slug passed to canonical `plan-workflow` for artifact-store resolution (kebab-case).
- **--store=local|linear**: Optional artifact-store override, forwarded to canonical `plan-workflow`. Linear is the default.

If any unsupported flag is present (see Flag policy above), abort with a usage error and STOP:

```
Usage: /shared-context [--team] [--store=local|linear] [feature-name] [--dry-run]
This alias always runs plan-workflow --research-only --no-checkpoint.
Unsupported flag: <flag>
```

If no feature name provided, abort with the same usage plus examples:

```
/shared-context user-authentication
/shared-context payment-integration --dry-run
/shared-context --team payment-integration
```

## Execution

Build the **effective `$ARGUMENTS`** for canonical `plan-workflow`:

```
<feature-name> --research-only --no-checkpoint [--team] [--dry-run] [--store=local|linear]
```

(`--team` / `--dry-run` only if the user passed them; user-supplied redundant `--research-only` / `--no-checkpoint` are dropped, not duplicated.)

1. Read `${CLAUDE_PLUGIN_ROOT}/skills/plan-workflow/SKILL.md`.
2. Execute as orchestrator with the effective `$ARGUMENTS` above substituted for `$ARGUMENTS`, so the canonical parser itself sets `RESEARCH_ONLY=true` and `NO_CHECKPOINT=true` (those variables are explanatory only — never invocation syntax).
3. On completion print the research summary and STOP. Never plan or implement.

## Summary

```markdown
# Shared Context Created

## Location

${shared_file}

## Research Files

- ${research_dir}/research-architecture.md
- ${research_dir}/research-patterns.md
- ${research_dir}/research-integration.md
- ${research_dir}/research-docs.md

## Next Step (User Triggered)

/parallel-plan [feature-name]
```

**STOP**: Do not execute parallel-plan. Do not write any more files. Do not modify any code. This skill is complete.
