# Worktree Strategy — Canonical Reference

## Contents

- 0. Default Behavior
- 1. Single feature worktree
- 2. Plan annotation format
- 3. Lifecycle (high level)
- 4. Per-Target Dispatch Matrix
- 5. End-of-Run Cleanup
- 7. Plan-artifact handoff
- 8. Native harness integration

Used by `/skill:plan`, `/skill:prp-plan`, `/skill:parallel-plan`, `/skill:plan-workflow`,
`/skill:prp-implement`, `/skill:orchestrate`, and `/skill:implement-plan` for default
worktree isolation. Also used by `/skill:code-review` and `/skill:review-fix` — with
one twist: `code-review` in PR mode checks out an **existing** PR head branch
(see `--base-ref` below) instead of creating a new `feat/<feature>` branch from
`HEAD`.

This file documents the **single feature worktree** contract: naming scheme,
plan annotation format, per-target dispatch matrix, and cleanup. There is
**one** worktree per feature / issue / task-level run — not one child worktree
per parallel task, and not per-severity fan-out. Individual skills own flag
plumbing and per-phase behavior; the shared **invariant** lives here.

See `agent-team-dispatch.md` in this directory for the team lifecycle
and how a single worktree pairs with parallel teammate dispatch.

---

## 0. Default Behavior

Worktree isolation is **on by default** for all nine worktree-aware skills:

| Skill                       | Default                        | Opt out with    |
| --------------------------- | ------------------------------ | --------------- |
| `/skill:code-review` (PR mode) | worktree on                    | `--no-worktree` |
| `/skill:review-fix`            | worktree on                    | `--no-worktree` |
| `/skill:plan`                  | annotations emitted            | `--no-worktree` |
| `/skill:prp-plan`              | annotations emitted            | `--no-worktree` |
| `/skill:parallel-plan`         | annotations emitted            | `--no-worktree` |
| `/skill:plan-workflow`         | annotations emitted            | `--no-worktree` |
| `/skill:prp-implement`         | worktree on (auto-detect)      | `--no-worktree` |
| `/skill:implement-plan`        | worktree on (auto-detect)      | `--no-worktree` |
| `/skill:orchestrate`           | worktree on for parallel tasks | `--no-worktree` |

The legacy `--worktree` flag remains accepted on every skill as a silent no-op
(it now matches the default). Existing pipelines and documentation that pass
`--worktree` continue to work without modification.

**Auto-detect (executors)** — `prp-implement`, `implement-plan`, and
`orchestrate` first look for a `## Worktree Setup` section in the plan and
honor its annotations when present. When the plan has no annotations, the
fallback is now **on** (was off). `--no-worktree` overrides both the plan
annotations and the default.

**Artifact location for `code-review`** — In PR mode, local store mode writes
the review artifact _into the active worktree_ at
`<worktree>/docs/prps/reviews/pr-<N>-review.md`, then commits and pushes it to
the PR's head branch. Linear store mode writes the gitignored cache
`<worktree>/.ycc/artifacts/<slug>/reviews/pr-<N>-review.md`, saves it as a
Linear Document, and never commits it. See the `/skill:code-review` skill
(`SKILL.md`) for the full lifecycle (draft→ready promotion, artifact
commit+push, post-review worktree removal, opt-outs `--keep-draft` and
`--keep-worktree`).

`/skill:review-fix` follows: it discovers the artifact in the active worktree's
review location (`docs/prps/reviews/` or `.ycc/artifacts/*/reviews/`) first,
then falls back to the main repo for in-flight artifacts written under the
previous contract.

---

## 1. Single feature worktree

Every worktree-enabled run uses **exactly one** git worktree for isolated work
(unless the user opts out with `--no-worktree`).

### Feature worktree

| Property   | Value                                                                 |
| ---------- | --------------------------------------------------------------------- |
| Path       | `<repo-root>/<worktree-root>/<repo>-<feature>/`                       |
| Branch     | `feat/<feature>` (default) or `<base-ref>` (see below)                |
| Created    | Once, before the first batch or task (via `setup-worktree.sh parent`) |
| Lifetime   | Survives to end of run; used for the final PR                         |
| Removed by | User (never auto-removed by the skill)                                |

All tasks — parallel and sequential — share this **one** worktree. Parallel
sub-agents or teammates do **not** get separate worktree paths; they use the
same path with coordination rules in their prompt (`Working directory: <path>`)
so concurrent writers do not corrupt the tree (e.g. file-level batching, no
two agents on the same file, or serial execution for conflicting edits — see
per-skill rules).


### Worktree root per runtime (YAN-1111, YAN-1170)

Each runtime keeps its skill-managed worktrees inside the repository, under a
root named for that runtime. Each worktree keeps the name
`<repo>-<branch-or-feature>/`.

| Bundle      | Worktree root                         | How the default is set                    |
| ----------- | ------------------------------------- | ----------------------------------------- |
| Claude Code | `<repo-root>/.claude/worktrees/`      | source default (`worktree-paths.sh`)      |
| opencode    | `<repo-root>/.opencode/worktrees/`    | generator rewrite (`.opencode`)           |
| Codex       | `<repo-root>/.codex/worktrees/`       | generator rewrite (`.codex`)              |
| Cursor      | `<repo-root>/.cursor/worktrees/`      | generator rewrite (`.cursor`)             |
| OMP         | `<repo-root>/.omp/worktrees/`         | generator rewrite (`.omp`)                |
| Antigravity | `<repo-root>/.antigravity/worktrees/` | generator rewrite (`.antigravity`)        |
| Muse        | `<repo-root>/.muse/worktrees/`        | generator rewrite (`.muse`)               |
| `agents`    | runtime-selected, `.agents/` fallback | `worktree-paths.sh` detection (see below) |

`YCC_WORKTREE_ROOT` remains the explicit override for every runtime; relative
override values are resolved against the active repo root. **Migration
(YAN-1111):** worktrees created under the retired roots (`~/.claude-worktrees/`,
`<repo-root>/.config/opencode/worktrees/`) are neither migrated nor removed —
only new worktrees use the per-runtime roots. If a feature branch is still
checked out under an earlier root (for example `.agents/worktrees` before
Cursor detection, YAN-1148), `setup-worktree.sh parent` stops and names that
checkout instead of creating a second one; reuse it with `YCC_WORKTREE_ROOT`
or remove it after saving its work.

#### Native harness worktree placement (verified)

Each runtime's own worktree feature places worktrees as follows; ycc-managed
worktrees follow the table above via the scripts, not via these defaults,
except where noted:

- **Claude Code**: without a `WorktreeCreate` hook, `claude --worktree <name>`
  and subagent `isolation: worktree` create a worktree on a new
  `worktree-<name>` branch at
  `<repo-root>/.claude/worktrees/<name>/`
  and copy the gitignored files listed in `.worktreeinclude`. That default
  already matches ycc's `.claude/worktrees` root; no setting other than a `WorktreeCreate` hook changes the location
  (`worktree.baseRef` picks only the base commit). The native `ycc-hooks@ycc`
  plugin (`install.sh sync --target claude --intent hooks`) installs such a
  hook (`ycc/settings/hooks/worktree-create.sh`), which keeps the same default
  and also honors `YCC_WORKTREE_ROOT`; with the hook, Claude Code skips
  `.worktreeinclude`. (Verified against code.claude.com/docs/en/worktrees and
  the `-w/--worktree` flag in Claude Code 2.1.346 `--help`.)
- **opencode**: the built-in worktree tools (`opencode.worktree_create` /
  `worktree_list`) manage their own worktrees; their placement is not
  configurable through ycc. ycc's `.opencode/worktrees` root applies to
  skill-managed worktrees only. (Verified against the installed opencode v2
  tool surface; no repo-local placement option found.)
- **Codex**: Codex-managed worktrees (the Codex app, and codex-cli
  `--worktree`, "a new managed Git worktree" in codex-cli 0.177.1) live under
  `$CODEX_HOME/worktrees` in detached HEAD, outside the repository. The
  Codex app can move them with **Settings > Worktrees > Worktree root**, one
  machine-wide path with no config key or environment variable, so it cannot
  follow a per-repo root; ycc leaves it unchanged. The app keeps the 15 most
  recent managed worktrees by default and deletes older ones. ycc's
  `.codex/worktrees` root applies to skill-managed worktrees only. (Verified
  against learn.chatgpt.com/docs/environments/git-worktrees, the page
  developers.openai.com/codex/app/worktrees redirects to.)
- **Cursor**: Cursor's docs (cursor.com/docs now redirects to docs.grok.com)
  place Agents Window worktrees under a machine-wide worktree root outside the
  repository; the page does not name it. Earlier Cursor CLI docs gave
  `~/.cursor/worktrees/` for `-w/--worktree`; the redirected Terminal UI page
  now documents `grok -w` worktrees under `~/.grok/worktrees/<repo>/<name>`.
  They document setup
  (`.cursor/worktrees.json`) and cleanup settings
  (`cursor.worktreeMaxCount`, default 25 per machine;
  `cursor.worktreeCleanupIntervalHours`), but no placement setting. Cleanup
  re-discovers the whole root and can delete any worktree in it, including
  ones made with `git worktree add`, regardless of uncommitted work. ycc's
  `.cursor/worktrees` root applies to skill-managed worktrees only. It sits
  outside that root when the repo root is the main checkout; run inside a
  Cursor-managed worktree, it nests in that worktree and so inside Cursor's
  cleanup scope. (Verified against the docs.grok.com Agents Window and
  Terminal UI worktree pages.)
- **OMP**: task isolation (`isolated: true`, off by default via
  `task.isolation.enabled`) and `omp worktree add|list|clear` use the
  agent-managed base `~/.omp/wt` (`worktree.base`, override `OMP_WORKTREE_DIR`).
  `omp worktree list|clear` touch only that base, never repo-local ycc
  worktrees. The bash tool rewrites a literal `git worktree add` in command
  text to clone-first `omp worktree add`; for an in-repo destination the clone
  falls back to a plain checkout and still yields a correct linked worktree.
  `setup-worktree.sh` runs `git worktree add` inside the script, so it is not
  rewritten. Isolated tasks skip linked worktrees under a gitignored in-repo
  root (omp 18.12.3, #16068). ycc's `.omp/worktrees` root applies to
  skill-managed worktrees only; ycc fan-out never sets `isolated`. (Verified
  against omp 18.12.3.)
- **`agents` bundle**: no fixed runtime. `worktree-paths.sh` picks the root
  from verified single-runtime markers: `OPENCODE=1` (opencode), `OMPCODE=1`
  (OMP), `CLAUDECODE=1` (Claude Code), non-empty `CODEX_THREAD_ID` (Codex),
  non-empty `CURSOR_AGENT` (Cursor; documented on the agent terminal page as
  the variable that detects an agent shell).
  OMP bash sets both `OMPCODE=1` and `CLAUDECODE=1`, so `OMPCODE=1` wins and
  consumes the `CLAUDECODE` marker; a Claude Code launched from an OMP shell
  inherits `OMPCODE=1` and also resolves to `.omp` (use `YCC_WORKTREE_ROOT`).
  Zero or multiple markers — including other nested agents — fall back to
  `<repo-root>/.agents/worktrees/`. Deliberately **not** used (not evidence of
  the active runtime): installed binaries, `CLAUDE_CODE_*` credentials,
  `~/.cursor/` presence, `AI_AGENT` (multi-agent generic), and generic
  sandbox markers like `CODEX_SANDBOX`/`CODEX_SANDBOX_NETWORK_DISABLED`
  (sandbox state, not runtime identity).

#### Checking out an existing branch (`--base-ref`)

By default the feature worktree is placed on a new `feat/<feature>` branch
created from `HEAD`. Skills that need to isolate an **existing** branch (e.g.,
`/skill:code-review` checking out a PR head) pass `--base-ref`:

```bash
# Default — new branch from HEAD
setup-worktree.sh parent <repo> <feature-slug>

# Check out an existing branch directly
setup-worktree.sh parent <repo> <feature-slug> --base-ref <branch>
```

When `--base-ref` is supplied:

- No new branch is created. The worktree is placed directly on `<branch>`.
- If `<branch>` does not resolve locally, the script runs
  `git fetch origin <branch>:<branch>` once and retries.
- The idempotency check expects the worktree to be on `<branch>`, not on
  `feat/<feature-slug>`.
- The worktree cannot coexist with the same branch already checked out in the
  main repo. Switch away from `<branch>` in the main repo first, or pick a
  different base ref.

---

## 2. Plan annotation format

Planners that support worktree output emit a top-level `## Worktree Setup`
section. Implementors use it to resolve the single path and feature slug.

### Top-level `## Worktree Setup` section

Placed at the top of the plan, after frontmatter and before the first batch or step.

**Current contract (single worktree only):**

```markdown
## Worktree Setup

- **Parent**: <repo-root>/<worktree-root>/<repo>-<feature>/ (branch: feat/<feature>)
```

`<worktree-root>` is the creating runtime's root from the per-runtime table
above. The `**Parent**:` line is the only annotation: it names the one feature
worktree path, and parallel work happens **inside** this path.

### Review / PR review artifacts

For `code-review` + `review-fix`, the `## Worktree Setup` block should list
only the feature worktree (same `**Parent**:` form). The PR head branch is
expressed via `--base-ref` when creating that worktree — not by spawning extra
per-severity worktrees.

The path is absolute on the machine that ran the review. In linear mode
`review-fix` may read the review elsewhere, so it resolves the path with
`resolve-review-worktree.sh`, which recreates a missing worktree from the PR
head.

### Sequential vs parallel tasks

With the single worktree model, all tasks run against the same path.

---

## 3. Lifecycle (high level)

1. **Once:** `setup-worktree.sh parent <repo> <feature-slug>` (optional `--base-ref` for existing branches).
2. **Per batch / task:** run work in the feature worktree; dispatch parallel agents
   with `Working directory: <feature-worktree-path>` (or equivalent target-specific isolation) — **all share the same path**.
3. **Validate** between batches as the skill requires.
4. On **merge conflicts** or validation failure, handle in the feature worktree
   per skill policy (pause, user resolve, etc.).

---

## 4. Per-Target Dispatch Matrix

| Capability profile          | Primary mechanism                                                                    | Fallback                |
| --------------------------- | ------------------------------------------------------------------------------------ | ----------------------- |
| Tool-side agent isolation   | Pre-create one feature worktree, then dispatch agents with `Working directory:` only | Bash `git worktree add` |
| Bash-only agent runtimes    | Bash `git worktree add` via prompt                                                   | same                    |
| Docs-only / manual runtimes | Docs-only (emit commands; no auto-create)                                            | User runs manually      |

Parallel teammates all target the **same** feature worktree path in prompts.
See `target-capability-matrix.md` in this directory for the full
per-target table.

---

## 5. End-of-Run Cleanup

The feature worktree remains at `<repo-root>/<worktree-root>/<repo>-<feature>/` after the
run completes. Skills do not auto-remove it.

`list-worktrees.sh` can report the path, branch, and manual cleanup:

```bash
git worktree remove <repo-root>/<worktree-root>/<repo>-<feature>/
# If you created feat/<feature> and it is fully merged:
git branch -d feat/<feature>
```

---

## 7. Plan-artifact handoff

Plan files (and their companion artifacts) are **pre-commit** at the moment the
implementor is invoked. They live in the main checkout because the planner ran
before the worktree existed. The implementor **moves** them into the feature
worktree exactly once, immediately after `setup-worktree.sh parent`.

**Never** `cp`, `rsync`, or "sync" plan files. Copying leaves an untracked file
behind in the main checkout, and from the user's perspective the canonical
location of the plan becomes ambiguous.

Artifacts covered by the always-move rule:

- `docs/prps/plans/<name>.plan.md` (from `/skill:prp-plan`)
- `docs/plans/<feature>/parallel-plan.md` (from `/skill:parallel-plan` / `/skill:plan-workflow`)
- `docs/plans/<feature>/shared.md` (from `/skill:plan-workflow`)
- Any companion research artifact emitted in the same `docs/plans/<feature>/`
  directory before commit

The canonical implementation is
[`_shared/scripts/move-plan-to-worktree.sh`](../_shared/scripts/move-plan-to-worktree.sh).
Skills that consume plan artifacts in worktree mode **must** call it. They
**must not** perform ad-hoc `cp` / `mv` / `rsync` logic of their own. The script
is idempotent (re-running is safe), echoes the new in-worktree plan path on
stdout, and never copies — only moves.

After the move, the implementor archives the plan inside the worktree at the
end of the run (`<plan-dir>/completed/<plan>`), keeping main untouched.

---

## 8. Native harness integration

For the single-worktree contract described here, executors pre-create the
feature worktree once with `setup-worktree.sh` and dispatch agents against that
existing path via `Working directory:`. Do not use native per-agent isolation
for task fan-out: it can create distinct harness worktrees for every agent.
See the native-placement evidence in section 1 for runtime-specific behavior.
