---
name: parallel-plan
description: 'Creates parallel-plan.md from existing shared.md through plan-workflow. Use when planning from shared context, organizing dependency batches, or validating parallel implementation tasks.'
argument-hint: '[--team] [--no-worktree] [--visual] [--store=local|linear] [feature-name] [--dry-run]'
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
  - 'Bash(${CLAUDE_PLUGIN_ROOT}/skills/plan-workflow/scripts/check-prerequisites.sh:*)'
  - 'Bash(${CLAUDE_PLUGIN_ROOT}/skills/plan-workflow/scripts/check-state.sh:*)'
  - 'Bash(${CLAUDE_PLUGIN_ROOT}/skills/plan-workflow/scripts/persist-or-fail.sh:*)'
  - 'Bash(${CLAUDE_PLUGIN_ROOT}/skills/plan-workflow/scripts/validate-analysis-artifacts.sh:*)'
  - 'Bash(${CLAUDE_PLUGIN_ROOT}/skills/plan-workflow/scripts/validate-workflow-plan.sh:*)'
  - 'Bash(bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/resolve-artifact-store.sh":*)'
---

## Plan-only mode

This skill always runs canonical `plan-workflow` with
`--plan-only --no-checkpoint` (use existing `shared.md`, no interactive
checkpoint), regardless of `$ARGUMENTS`.

**Flag policy (unambiguous):**

- Supported: the feature name, `--team`, `--dry-run`, `--no-worktree`, `--visual`, `--store=local|linear`.
- Silent no-op (legacy): `--worktree`.
- Redundant — silently ignored because already forced: `--plan-only`, `--no-checkpoint`.
- Every other flag (including `--research-only`, `--optimized`, and any unknown `-`/`--` token) → abort with the usage error below. Do not read the canonical skill or write anything.

## Scope

Create planning artifacts only. Leave implementation tasks, application code,
and the `implement-plan` skill for the user's separate implementation step.

**Outputs**:

- `${feature_dir}/analysis-context.md`
- `${feature_dir}/analysis-code.md`
- `${feature_dir}/analysis-tasks.md`
- `${parallel_plan_file}`

Canonical `plan-workflow` resolves these paths with the artifact-store `analysis-<name>` and `parallel-plan` kinds. Local mode keeps today's `docs/plans/<feature>/` paths; linear mode resolves under `.ycc/artifacts/<feature>/` and saves only the plan to Linear. Analysis remains local-only.

Stop after creating the planning artifacts and displaying the summary.

---

# Parallel Plan (alias)

## Workflow Integration

```text
shared-context (step 1) -> parallel-plan (this skill) -> implement-plan (step 3)
```

This skill requires `${feature_dir}/shared.md` and ends after producing
analysis artifacts and `parallel-plan.md`. The user manually runs
`/ycc:implement-plan` when ready in local mode; in linear mode, `/ycc:implement-plan --store=linear <feature>` loads the plan from the artifact-store cache.

**If shared.md doesn't exist**: canonical `plan-workflow/scripts/check-prerequisites.sh`
fails fast in plan-only mode. Stop and tell the user to run
`/ycc:shared-context [feature-name]` first. Do NOT fall back to research.

## Arguments

**Target**: `$ARGUMENTS`

- **--team**: Optional. (Claude Code only) Deploy analysis and validation stages as teammates. Default is standalone parallel sub-agents via the `Agent` tool. Cursor and Codex bundles lack team tools — do not pass `--team` there.
- **--worktree**: Optional. (legacy — now default; safe to omit) Worktree annotations are emitted by default. Accepted as a silent no-op.
- **--no-worktree**: Optional. Opt out of worktree annotations. The plan will not contain a `## Worktree Setup` section.
- **--visual**: Optional. Render the finished plan as an Agent-Native visual artifact (MDX) via `ycc:visual-plan`; local files by default; for a hosted shareable link, run `/ycc:visual-plan --share <plan-path>` afterwards.
- **--dry-run**: Show what would be created without making changes. Writes nothing.
- **feature-name**: Required. Feature slug passed to canonical `plan-workflow` for artifact-store resolution.
- **--store=local|linear**: Optional artifact-store override, forwarded to canonical `plan-workflow`. Linear is the default.

If any unsupported flag is present (see Flag policy above), abort with a usage error and STOP:

```
Usage: /ycc:parallel-plan [--team] [--no-worktree] [--visual] [--store=local|linear] [feature-name] [--dry-run]
This alias always runs plan-workflow --plan-only --no-checkpoint.
Unsupported flag: <flag>
```

If no feature name provided, abort with the same usage plus examples:

```
/ycc:parallel-plan user-authentication
/ycc:parallel-plan payment-integration --dry-run
/ycc:parallel-plan --team payment-integration
/ycc:parallel-plan --no-worktree user-authentication
/ycc:parallel-plan --visual user-authentication
```

## Execution

Build the **effective `$ARGUMENTS`** for canonical `plan-workflow`:

```
<feature-name> --plan-only --no-checkpoint [--team] [--dry-run] [--no-worktree] [--visual] [--store=local|linear]
```

(optional flags only if the user passed them; `--worktree` maps to nothing —
it is a legacy no-op; user-supplied redundant `--plan-only` / `--no-checkpoint`
are dropped, not duplicated.)

1. Read `${CLAUDE_PLUGIN_ROOT}/skills/plan-workflow/SKILL.md`.
2. Execute as orchestrator with the effective `$ARGUMENTS` above substituted for `$ARGUMENTS`, so the canonical parser itself sets `PLAN_ONLY=true` and `NO_CHECKPOINT=true` (those variables are explanatory only — never invocation syntax).
3. On completion print the plan summary and STOP. Never implement.

## Summary

```markdown
# Parallel Plan Created

## Location

${parallel_plan_file}

## Analysis Files Generated

- ${feature_dir}/analysis-context.md
- ${feature_dir}/analysis-code.md
- ${feature_dir}/analysis-tasks.md

## Next Steps (FOR USER - NOT FOR THIS SKILL)

**THIS SKILL IS NOW COMPLETE. DO NOT PROCEED.**

Local mode only: /ycc:implement-plan [feature-name]

In linear mode replace that command with:
/ycc:implement-plan --store=linear [feature-name]
```

**STOP**: Do not execute implement-plan. Do not write any more files. Do not modify any code. This skill is complete.
