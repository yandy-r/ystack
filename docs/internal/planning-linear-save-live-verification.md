# Planning skills Linear-mode Save live verification (YAN-1619)

Live check of the Linear Save steps that YAN-1154 (#481) wrote into the planning skills, and of the
implementation side from YAN-1155 (#486). Before this check, only scripts and validators covered them.
Every run took place on 2026-12-16 in throwaway repos, against the real Linear workspace.

Result: Save, reuse and implementation from Linear work in Claude Code and OMP. The check found two
defects that this change fixes. Claude Code also needs a manual override to finish `plan-workflow`
(YAN-3580).

## Environment

| Item        | Value                                                                                                   |
| ----------- | ------------------------------------------------------------------------------------------------------- |
| Claude Code | 2.1.346, Sonnet 5.5, `ycc` 6.6.0 from `main` at `0e237e9f`; Linear through its MCP server               |
| OMP         | 19.6.0, Sonnet 5.5, `ycc@ycc` 6.6.0 installed at project scope; Linear through a project `mcp.json`     |
| Repos       | Small Python CLI with a tracked `store: linear` pointer and a local bare `origin`; one per runtime      |
| Feature     | CSV export, planned as three tasks, with slugs `csv-export-1619c` (Claude) and `csv-export-1619o` (OMP) |

The Conflict re-test and all implementation runs used this branch's `ycc` instead of `main`.

## Planning

Commands: `/ycc:plan-workflow --no-worktree --no-checkpoint <slug>`, then `/ycc:prp-plan --no-worktree`
for the same slug.

| Check                                               | Claude Code                                       | OMP                            |
| --------------------------------------------------- | ------------------------------------------------- | ------------------------------ |
| One feature Project, with the repo label            | Yes                                               | Yes                            |
| One Document per artifact, titled `<slug> · <kind>` | Yes, 7                                            | Yes, 7                         |
| Plan tasks are sub-issues of one parent             | Yes                                               | Yes                            |
| `blocks` relations checked in Linear match the plan | Yes                                               | Yes                            |
| Second `plan-workflow` run makes no duplicates      | Yes                                               | Yes                            |
| Second run restamps `syncedAt` and `contentHash`    | Yes, except `shared`, whose body did not change   | Yes                            |
| `contentHash` matches a separate recomputation      | Yes, every Document                               | Yes, every Document            |
| Nothing written under `docs/`                       | Yes                                               | Yes                            |
| `plan-workflow` finishes without help               | **No**, see YAN-3580                              | Yes                            |
| `prp-plan` after `plan-workflow`                    | Reused the first plan's task issues, see YAN-3581 | Made its own parent and issues |

The seven Documents are four research lenses, `shared`, `parallel-plan` and `prp-plan`. An unchanged OMP
`prp-plan` re-run compared the cache with Linear and saved nothing. The unchanged `prp-plan` re-run was
not repeated in Claude Code.

## Conflict

A note was added to each `prp-plan` Document in Linear, and the skill was run again.

| Run         | Claude Code                                                          | OMP                                                |
| ----------- | -------------------------------------------------------------------- | -------------------------------------------------- |
| `main`      | **No prompt**. Merged the note and pushed                            | **No prompt**. Merged the note and pushed          |
| This branch | Prompted. "Show diff" asked again, then "Keep local" replaced Linear | Prompted. "Take Linear" kept the note, then pushed |

## Implementation from a fresh clone

| Check                                              | Result                                                                                               |
| -------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| `implement-plan --store=linear <slug>`             | Pass in both. Found and pulled the plan                                                              |
| `prp-implement --store=linear <Document URL>`      | Pass in OMP. Not run in Claude Code                                                                  |
| Task issues move to started, then completed        | Pass for `implement-plan`. `prp-implement` in OMP skipped started for two of three tasks (YAN-3582)  |
| A failed task                                      | Pass in OMP. One comment, the task and parent stay started, status update `atRisk`, Project open     |
| Re-run                                             | Pass in both. Completed tasks are skipped. OMP finished the task that had failed                     |
| Project status update                              | Pass in both. The re-runs posted no duplicate                                                        |
| Project completion                                 | Pass in both. Completed only once every issue in the Project was done                                |
| `prp-pr` emits `Closes <KEY>` for the parent issue | Pass in Claude Code. The body was composed but no PR was opened, because `origin` was a local folder |

The failure was forced with a check that needed a file only a person may create.

## Fixed here

1. **Plans pulled from Linear lost their task dependencies.** Linear stores `- item` as `* item` and
   `[1.1]` as `\[1.1\]`. `parse-dependencies.sh` matched only the original form, so every task in a pulled
   plan came back with no dependencies and could run beside its blocker. It also dropped the worktree
   path. The scripts now read plans through `artifact_text`, which undoes both rewrites.
2. **Conflict never prompted when the cache was clean.** Both runtimes followed the Load rule "Linear wins
   because the cache is clean" for a Document they were about to replace. The contract now limits that
   rule to Documents the run only reads.

## Follow-ups

- YAN-3580: Claude Code refuses the `analysis-*.md` files that `plan-workflow` subagents must write.
- YAN-3581: a second plan in the same Project can take over the first plan's parent and task issues.
- YAN-3582: `--no-worktree` plans can still get a Worktree Setup section, and `prp-implement` can skip the
  started state.

## Cleanup

All test objects were deleted from Linear: 2 Projects, 14 Documents, 12 issues (YAN-3568 to YAN-3579) and
2 project labels. The OMP plugin install and marketplace entry were removed.
