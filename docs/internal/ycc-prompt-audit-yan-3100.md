# ycc prompt audit, file by file (YAN-3100)

Date: 2026-12-14. Scope: every `.md` file under `ycc/skills/` (51 skills plus
`_shared/`), `ycc/agents/` (54 agents) and `ycc/settings/rules/`, 273 files in all.
Generated bundles were not audited; they are regenerated from `ycc/`.

This follows YAN-3069 (split) and PR #618, which fixed the two concrete leads: the
undocumented `--parallel` guidance in `feature-research` and
`_shared/references/agent-team-dispatch.md`, and three nested-fence templates.
The `Use --parallel instead` wording in `implement-plan` and `orchestrate` is
tracked separately in YAN-3113 and was not changed here.

## Method

Each file was read in full. A finding was recorded only when its evidence could
be checked: the flag, path, agent, script option or section it relies on was looked
up with `ls`, `grep`, the script's own usage text, or by running the script. A
finding needed to show wording that changes what an agent does. Style, tone,
length and the dated prompting patterns from YAN-3059 were out of scope.

Defect classes:

- **Flag**: the text tells the agent to use a flag that the target skill or script
  does not define.
- **Ref**: a missing file, path, step, section, agent or skill name. This includes
  plugin agents named without the `ycc:` prefix that `CLAUDE.md` requires. The
  generators strip the prefix for other runtimes (`generate_cursor_skills.py`).
- **Contra**: two instructions that cannot both be followed, or prose that disagrees
  with the script it describes.
- **Fence**: a nested code fence that closes its outer block early.
- **Stale**: wording that describes an earlier state of the repo.
- **Tools**: an agent body that requires a tool its frontmatter does not grant.

## Findings fixed in this change

### Skills

| Skill                                  | File(s)                                         | Class        | Fix                                                                                                                                                                           |
| -------------------------------------- | ----------------------------------------------- | ------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| backport                               | `SKILL.md`                                      | Flag         | `--ci-yes` was suggested but not defined. It is now defined, as in git-workflow and pr-autofix.                                                                               |
| backport                               | `SKILL.md`                                      | Contra       | The conflict check used `diff --diff-filter=U`, which always fails before `git add`. It now uses `diff --check` plus a marker grep.                                           |
| blueprint                              | `SKILL.md`, `references/bootstrap-mapping.md`   | Flag         | `--profile=empty` was passed to formatters, which has no `empty` profile. The flag is now omitted for empty.                                                                  |
| bundle-author                          | `SKILL.md`, `references/surface-map.md`         | Contra       | `--with-agent` skipped the required `ycc/settings/models.json` entry, so the opencode generator fails. The entry step is added.                                               |
| bundle-author                          | `SKILL.md`                                      | Ref          | "Step 1" does not exist. The pointer now names Phase 3.                                                                                                                       |
| clean                                  | `SKILL.md`, `references/agent-prompts.md`       | Ref          | The agent was named `project-file-cleaner` without the prefix. It is now `ycc:project-file-cleaner`.                                                                          |
| clean                                  | `references/agent-prompts.md`                   | Contra       | The prompts flagged `__pycache__/` and other paths that `safety-config.md` and `validate-safety.sh` protect. The prompts now honor the protected list.                        |
| clean                                  | `references/agent-prompts.md`                   | Tools        | The prompts asked read-only agents for file size and mtime. These are now reported only when supplied.                                                                        |
| code-report                            | `SKILL.md`                                      | Ref          | The usage line was `/code-report`. It is now `/ycc:code-report`.                                                                                                              |
| code-review                            | `SKILL.md`                                      | Flag         | The quick-only flags (`--yes`, `--save`, `--write-and-apply`, `--severity`) were not stripped before mode selection. They are now listed and stripped.                        |
| deep-research                          | `SKILL.md`, `references/analysis-prompts.md`    | Ref          | The agents were named without the prefix. They now use `ycc:research-specialist` and `ycc:code-researcher`.                                                                   |
| feature-research                       | `SKILL.md`, `templates/research-agents.md`      | Ref          | The agents were named without the prefix, and slash commands were unprefixed.                                                                                                 |
| feature-research                       | `templates/research-agents.md`                  | Contra       | Standalone mode was told to use SendMessage and TaskUpdate. That step is now team-mode only.                                                                                  |
| feature-research                       | `SKILL.md`                                      | Contra       | Step 11 both sent shutdown and deferred it to Step 16. Shutdown now happens in Step 16 only.                                                                                  |
| feature-research                       | `templates/spec-structure.md`                   | Fence        | The outer example block closed early. The fences are re-paired.                                                                                                               |
| git-cleanup                            | `references/active-code-rules.md`               | Contra       | R2 counted unpushed commits on `HEAD` rather than on the candidate branch. It now uses `<name>@{u}..<name>`.                                                                  |
| git-cleanup                            | `references/host-detection.md`                  | Ref          | A PR was closed with a review-dismiss tool. It now uses `mcp__github__update_pull_request`.                                                                                   |
| git-cleanup                            | `SKILL.md`, `references/active-code-rules.md`   | Stale        | The managed worktree roots list was missing `.antigravity/` and `.muse/`. Both are added.                                                                                     |
| git-workflow                           | `templates/pr-template.md`                      | Fence        | Example 3 was cut short, and a stray fence swallowed the closing sections. The fences are re-paired.                                                                          |
| git-workflow                           | `references/commit-phases.md`                   | Ref          | The agent was named `docs-git-committer` without the prefix. It is now `ycc:docs-git-committer`.                                                                              |
| git-workflow                           | `references/pr-creation.md`                     | Ref          | Only the upper-case PR template path was checked. The lower-case path and the template directory are now checked too.                                                         |
| git-workflow                           | `templates/commit-types.md`                     | Contra       | The example scopes broke the lower-case scope rule that `validate-commit.sh` enforces. They are now lower case.                                                               |
| go-testing                             | `SKILL.md`                                      | Contra       | `-tags=!generate` does not exclude generated code. The text now filters the coverage profile instead.                                                                         |
| hooks-workflow                         | `SKILL.md`                                      | Flag         | `verify-hooks.sh` was called with `--file`/`--target`. It now takes the file positionally with `--target=`.                                                                   |
| hooks-workflow                         | `SKILL.md`                                      | Contra       | Phase 2 stopped Codex, which is unsupported for every event, despite the advisory-only promise. A Codex exception is added.                                                   |
| hooks-workflow                         | `SKILL.md`, `references/support-notes.md`       | Ref          | The rules language was given as `go`. The directory is `golang`. "Step 2" now reads Phase 4.                                                                                  |
| implement-plan                         | `SKILL.md`, `references/plan-inputs.md`         | Contra       | `WT_FEATURE_SLUG` was used whole or split on every `-`. The `<repo>-` prefix is now stripped, as `standalone-dispatch.md` §8.1 describes.                                     |
| implement-plan                         | `references/agent-task-prompt.md`               | Ref          | The agent was named `implementor` without the prefix. It is now `ycc:implementor`.                                                                                            |
| init                                   | `references/flag-reference.md`                  | Contra       | The reference said `--profile` skips detection. It now says the flag overrides `primary_language`, which matches the skill.                                                   |
| orchestrate                            | `references/dispatch-playbook.md`               | Flag         | The usage block was missing `--store` and the Linear-issue input.                                                                                                             |
| orchestrate, plan-workflow             | `SKILL.md` and dispatch references              | Ref          | Agent names that exist in `ycc/agents/` were unprefixed. Only the prefix changed; routing is unchanged.                                                                       |
| parallel-plan, plan-workflow           | `SKILL.md`, `references/checkpoint-messages.md` | Ref          | Slash commands were unprefixed.                                                                                                                                               |
| plan                                   | `SKILL.md`, `references/planning-tracks.md`     | Flag         | `--parallel` was offered as the replacement for `--team`. The text now points to `--enhanced` or plain single-planner mode.                                                   |
| plan                                   | `references/personas-and-merge.md`              | Contra       | The merge omitted sections that validation Check 4 requires. A one-line note is now kept when a section is omitted.                                                           |
| plan                                   | `references/enhanced-personas.md`               | Ref          | The pointers named `SKILL.md §B.5/§C.3`, which do not exist. They now point to `personas-and-merge.md`.                                                                       |
| plan-workflow                          | `references/research-agents-optimized.md`       | Contra       | Optimized mode read `shared.md` and research files before they exist. It now works from the feature description and the codebase.                                             |
| plan-workflow, parallel-plan, prp-plan | `SKILL.md`                                      | Flag         | `--visual` named a `--share` flag these skills do not parse. The text now says to run `/ycc:visual-plan --share` afterwards.                                                  |
| pr-autofix                             | `SKILL.md`, `references/data-shapes.md`         | Contra       | The text described three GraphQL queries and a `review_comment` source. The script runs two queries and emits `review_thread` and `issue_comment`.                            |
| pr-autofix                             | `SKILL.md`, references                          | Ref          | `ycc/agents/pr-comment-fixer.md` did not resolve. It now names the `ycc:pr-comment-fixer` agent definition, which every generator can resolve.                                |
| prp-pr                                 | `SKILL.md`                                      | Contra       | The existing-PR path skipped Phase 6, which `PR_URL_PRINTED` requires. That path now runs Phase 6.                                                                            |
| python-patterns                        | `references/design-and-tooling.md`              | Stale        | The formatter had turned `__init__` and `__slots__` into bold text. Both are restored.                                                                                        |
| quick-review                           | `SKILL.md`                                      | Contra       | The scratch directory was removed only on Path B. It is now removed whenever it was created. The "(recommended)" marker that was hard-coded on a conditional option is gone.  |
| releaser                               | `SKILL.md`                                      | Flag         | The text implied a combined generate+audit mode that does not exist.                                                                                                          |
| releaser                               | `references/release-ci-loop.md`                 | Contra       | The fix-agent dispatch passed a JSONL record with fields the monitor never writes. It now builds the agent's documented `RELEASE FAILURE` block from the handoff stdout keys. |
| research-to-issues                     | `SKILL.md`, `references/plan-display-format.md` | Contra       | Feature-spec tasks used `feature-issue.md`, but the parser builds `task-issue.md` children.                                                                                   |
| review-fix                             | `SKILL.md`, `references/plan.md`                | Contra       | `--worktree` was called a no-op yet had behavior, and the default case had no rule. The flag now forces worktree setup, and the local-review error is corrected.              |
| rust-patterns                          | `SKILL.md`                                      | Ref          | Newtypes were routed to the wrong reference file.                                                                                                                             |
| visual-recap                           | `SKILL.md`, `references/wireframe.md`           | Flag / Stale | The serve command was missing `--dir`/`--kind recap`. The "word for word" claim against visual-plan's copy was false.                                                         |
| write-docs                             | `SKILL.md`                                      | Ref / Contra | The agents were unprefixed. The index script prints to stdout, so the command now redirects. `--dry-run` wrote files; it no longer does.                                      |

### Shared references

| File                                             | Class  | Fix                                                                                                                                                                 |
| ------------------------------------------------ | ------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `_shared/references/ci-monitoring.md`            | Contra | The destructive re-cut deleted the release and then published, which fails under `--verify-tag`. It now runs the checked recut transaction in `release-ci-loop.md`. |
| `_shared/references/ci-monitoring.md`            | Flag   | `--ci-dry-run` is defined by no skill, so the row is removed. Release mode reports `not-found`, not `pr-not-found`.                                                 |
| `_shared/references/agent-team-dispatch.md`      | Contra | The text said teams are deleted. No deletion call exists, so teammates are shut down instead.                                                                       |
| `_shared/references/review-dispatch.md`          | Ref    | "Standard Findings Format below" pointed to this file. The format lives in `review-checklist.md`.                                                                   |
| `_shared/references/visual-mode.md`              | Flag   | The example combined `--parallel --team`, which prp-plan rejects. The sentence is repaired.                                                                         |
| `_shared/references/target-capability-matrix.md` | Stale  | The OMP package was described as unlisted. It has been listed since YAN-1180.                                                                                       |

`ycc/settings/rules/` had no confirmed findings.

### Agents (body text only; no frontmatter changes)

| Agent                                                                                                   | Class         | Fix                                                                                                                                                                |
| ------------------------------------------------------------------------------------------------------- | ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| api-docs-expert, architect, database-architect, readme-generator, terraform-architect, go-api-architect | Tools         | The bodies required running, writing or testing without the tools to do it. They now recommend commands, draft in the response and use output the caller supplies. |
| docs-git-committer                                                                                      | Contra        | The body said "stage all files", but git-workflow runs one agent per scope. It now stages only the files in its assigned scope.                                    |
| git-cleanup                                                                                             | Tools         | The body preferred `mcp__github__*` tools the agent lacks. It now uses `gh`/`glab`.                                                                                |
| library-docs-writer                                                                                     | Contra        | The body always wrote a file, but mcp-parity dispatches it read-only. It now writes only when given a path.                                                        |
| planner                                                                                                 | Contra        | "Exact format" conflicted with the `## Batches` section the plan skill adds in parallel mode. Additions from the dispatch prompt are now allowed.                  |
| project-file-cleaner                                                                                    | Tools / Stale | Size and mtime are now reported only when supplied. The text no longer assumes a Docker project, and the glob patterns the formatter broke are restored.           |
| research-specialist                                                                                     | Ref           | The body referred to a `{{CONTEXT}}` placeholder that no skill supplies.                                                                                           |
| review-fixer                                                                                            | Tools         | The body required a spawn/execFile API. It now runs commands through the Bash allowlist.                                                                           |

## Proposed, not applied

The changes below are design decisions rather than wording fixes:

1. **orchestrate routing.** `orchestrate/SKILL.md` routes Backend API, Database,
   Infrastructure and Documentation work to read-only architect agents
   (`ycc:nodejs-backend-architect`, `ycc:go-api-architect`,
   `ycc:database-architect`, `ycc:terraform-architect`,
   `ycc:cloudflare-architect`, `ycc:api-docs-expert`), and
   `references/dispatch-playbook.md` asks one of them to "Implement auth system".
   The proposal is to route implementation to the developer agents
   (`ycc:nodejs-backend-developer`, `ycc:sql-database-developer`/`ycc:db-modifier`,
   `ycc:terraform-developer`/`ycc:cloudflare-developer`, `ycc:documentation-writer`)
   and keep the architects for design-only subtasks.
2. **Cross-runtime built-in agent names.** The orchestrate and plan-workflow tables
   use `explore`, `generalPurpose` and `shell`. These are Cursor and opencode
   built-ins that `scripts/package_graph_extract.py` treats as cross-runtime.
   Claude's built-ins are `Explore` and `general-purpose`, and Claude has no
   `shell`. Decide whether the generators should map these names, or whether
   validators should use `ycc:code-finder`.
3. **visual-plan `references/canvas.md` ~194.** "Use an arrow only to point at one
   specific control" conflicts with ~156/~203, which say connectors are for real
   sequences only. The proposal is to anchor a note about one control to its frame
   instead. This is low confidence.
4. **docs-git-committer description.** The frontmatter still says "commit all
   changes". The body is now scope-limited, so the description should be aligned
   in a later frontmatter pass.
