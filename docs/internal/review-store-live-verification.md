# Review-store live verification (YAN-1836)

Live check of the linear-mode review and fix-report Documents that YAN-1156 (#512) routed
through the artifact store. Before this check, only resolver tests and static validators covered
that work. Every run below took place on 2026-12-15 against real GitHub and Linear.

Result: all four store checks pass in Claude. Codex passes the quick-review check. OMP could not
reach the Linear path. Three defects are filed as follow-ups.

## Environment

| Item           | Value                                                                                    |
| -------------- | ---------------------------------------------------------------------------------------- |
| Checkout       | `main` at `b406683f`, plus PR #718 (this record)                                         |
| Claude         | `ycc@ycc` 6.6.0, loaded in place from the source checkout; headless `claude -p`          |
| Codex          | codex-cli 0.177.1, `ycc@ycc` 6.5.0; Linear through the built-in `codex_apps` connector   |
| OMP            | omp 19.4.1, `ycc@ycc` 6.5.0; `ycc-mcp:linear` configured but not signed in (HTTP 401)    |
| Store          | No tracked `.plans-config`, so linear by default (`ARTIFACT_STORE_SOURCE=default`)       |
| Issue and slug | Branch `yan-1836-live-verify-review-store` gives issue `YAN-1836` and slug `yan-1836`    |
| Subject        | PR #718. Its changes are docs-only, so each review produced at most one or two findings. |

Fresh clones for review-fix, quick-review and the local-store repeat came from GitHub, with the
push URL set to an invalid path so that no run could push.

## Results

### 1. `/ycc:code-review 718` in linear mode: pass

| Check                                                   | Observed                                                                                 |
| ------------------------------------------------------- | ---------------------------------------------------------------------------------------- |
| Writes `.ycc/artifacts/<slug>/reviews/pr-<N>-review.md` | `.ycc/artifacts/yan-1836/reviews/pr-718-review.md` in the PR worktree, gitignored        |
| Saves Document `<slug> · pr-<N>-review` on the PR issue | `yan-1836 · pr-718-review` on YAN-1836, which the head branch gave                       |
| Cache identity frontmatter                              | `linear.document`, `linear.issue: YAN-1836`, `syncedAt`, `contentHash`, `pending: false` |
| Commits nothing to the PR branch                        | `origin/yan-1836-live-verify-review-store` stayed at `efd1e1e5`, and nothing was pushed  |
| Posts the GitHub review                                 | Posted as COMMENT: the decision was APPROVE, but GitHub refuses self-approval            |

The store added `.ycc/artifacts/` to the worktree's `.gitignore` and printed the note telling
you to leave it out of PR commits. The first attempt stopped before doing anything because the
PR branch was checked out in another worktree; see YAN-3552.

### 2. `/ycc:review-fix 718` on a fresh clone: pass, with a gap

| Check                                    | Observed                                                                                                      |
| ---------------------------------------- | ------------------------------------------------------------------------------------------------------------- |
| Loads the Document with no local cache   | The clone had no `.ycc/`. The skill found the issue from the branch, fetched the Document and wrote the cache |
| Updates statuses and re-saves the review | With `--severity MEDIUM`: F001 changed from Open to Fixed, and the Linear Document shows `Status: Fixed`      |
| Saves `<slug> · pr-<N>-fixes` beside it  | `yan-1836 · pr-718-fixes`, on YAN-1836 next to the review                                                     |
| Commits                                  | None. The cache is gitignored and the fix itself was left uncommitted                                         |

At the default threshold (HIGH) the run loaded the review and stopped with no eligible findings,
which is correct for a single MEDIUM finding.

Gap: the Loaded review keeps `## Worktree Setup` with the reviewer's absolute worktree path, and
review-fix ran there rather than in the clone. On another machine that path does not exist, and
`review-fix/SKILL.md:190-196` stops with an error. Filed as YAN-3551.

### 3. `/ycc:quick-review --save` in linear mode: pass

| Run                 | Scratch                                                 | Files added in the repo   | Document                                  |
| ------------------- | ------------------------------------------------------- | ------------------------- | ----------------------------------------- |
| `--save`            | None. The inline path makes no scratch                  | The gitignored cache only | `yan-1836 · quick-20261215-185355-review` |
| `--save --parallel` | `mktemp -d /tmp/ycc-quick-review.*`, removed at the end | The gitignored cache only | `yan-1836 · quick-20261215-185507-review` |

Neither run created `docs/prps/reviews/` or `.review-scratch/` in the repo. The only other change
was the store's `.gitignore` rule.

### 4. Repeat with `--store=local`: matches v6.1.1

| Step                                                  | Path                                                                       | Commit                                          |
| ----------------------------------------------------- | -------------------------------------------------------------------------- | ----------------------------------------------- |
| `/ycc:code-review 718 --store=local`                  | `docs/prps/reviews/pr-718-review.md`                                       | `docs(review): add review artifact for PR #718` |
| `/ycc:review-fix 718 --store=local --severity MEDIUM` | `docs/prps/reviews/fixes/pr-718-fixes.md`, plus the review's status change | `docs(review): add fix report for PR #718`      |

Both skills ran in the PR worktree, each commit held only its artifacts, and each skill tried to
push right after committing. The paths and commit messages match v6.1.1
(`code-review/references/pr-procedure.md:212` and `review-fix/references/fix-report.md:29` at
`v6.1.1`). The disabled push URL blocked each push, so code-review stopped before posting to
GitHub. That is the v6.1.1 order: a failed push leaves the worktree and publishes nothing.
Neither skill made a Linear call.

## Runtimes

| Runtime | Ran                                 | Result                                                                                                    |
| ------- | ----------------------------------- | --------------------------------------------------------------------------------------------------------- |
| Claude  | Checks 1 to 4                       | Pass                                                                                                      |
| Codex   | `$ycc:quick-review --save` (linear) | Pass: Document `yan-1836 · quick-20261215-185929-review`, gitignored cache, no scratch in the repo        |
| OMP     | `/ycc:quick-review --save` (linear) | Not reached: zero findings, so Phase 4 (save) was skipped by design, and the Linear MCP was not signed in |

Codex and OMP ran the installed 6.5.0 bundles, not 6.6.0. PR mode was not run in Codex or OMP,
so that each runtime would not post another review on PR #718.

## Gaps and follow-ups

- YAN-3550: Linear turns the bare `#<N>` in the review heading into a link to any pull request
  with that number. `yan-1836 · pr-718-review` links its heading to `#718` in another repository.
- YAN-3551: review-fix depends on the machine-local worktree path stored in the review Document.
- YAN-3552: the code-review worktree error says "main repository" when another linked worktree
  holds the PR branch.
- OMP linear mode is still unverified. It needs a signed-in `ycc-mcp:linear` and a change that
  draws at least one finding.
- No repo commits `.ycc/artifacts/` to `.gitignore`, so every fresh checkout gains that rule on its
  first linear run. Each skill prints the leave-it-out note, so this is expected behavior, not a defect.
