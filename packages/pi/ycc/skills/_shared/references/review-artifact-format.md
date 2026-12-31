# Review Artifact Format (Shared Reference)

## Contents

- File locations
- Template
- Linear PR references
- Quick-mode variant
- Finding ID rules
- Status field rules
- Required fields per finding

Canonical schema for review artifacts, written to `docs/prps/reviews/` (local
store) or `.ycc/artifacts/<slug>/reviews/` (linear store, the default).
`/skill:code-review` writes it (both modes). `/skill:review-fix`, `/skill:quick-fix`,
and `/skill:quick-review` parse it. Do not deviate — downstream skills parse
these fields mechanically.

## File locations

| Artifact     | Local store                                           | Linear store (cache; one Linear Document each)                    |
| ------------ | ----------------------------------------------------- | ----------------------------------------------------------------- |
| Local review | `docs/prps/reviews/local-{YYYYMMDD-HHMMSS}-review.md` | `.ycc/artifacts/<slug>/reviews/local-{YYYYMMDD-HHMMSS}-review.md` |
| PR review    | `docs/prps/reviews/pr-{NUMBER}-review.md`             | `.ycc/artifacts/<slug>/reviews/pr-{NUMBER}-review.md`             |
| Quick review | `docs/prps/reviews/quick-{YYYYMMDD-HHMMSS}-review.md` | `.ycc/artifacts/<slug>/reviews/quick-{YYYYMMDD-HHMMSS}-review.md` |
| Fix report   | `docs/prps/reviews/fixes/{review-id}-fixes.md`        | `.ycc/artifacts/<slug>/reviews/{review-id}-fixes.md`              |

Resolve every path with `resolve-artifact-store.sh --kind=review-<id>` or
`--kind=review-fixes-<id>`; never build it by hand. Mode, slug, Linear
Document parent, scratch directories, and fix-input lookup: see
`artifact-store.md` > Review and report skills.

## Template

PR reviews in both stores include the full lowercase commit SHA in Reviewed head.
Omit that line for local changes. Older reviews without it remain valid.

```markdown
# [Local Review | PR Review #<NUMBER>] — <TITLE or "Uncommitted Changes">

**Reviewed**: <ISO date>
**Mode**: Local | PR
**Author**: <author | "local">
**Branch**: <head> → <base>
**Reviewed head**: <headRefOid>
**Decision**: APPROVE | REQUEST CHANGES | BLOCK | COMMENT

## Worktree Setup

<!-- Only emitted when WORKTREE_ACTIVE=true. Lists only the feature worktree; fixers run inside this path. -->

- **Parent**: <repo-root>/.claude/worktrees/<repo>-pr-<N>/ (branch: <pr-head-branch>)

## Summary

<1-2 sentence overall assessment>

## Findings

### CRITICAL

- **[F001]** `file.ts:42` — <description>
  - **Status**: Open
  - **Category**: <Security | Correctness | Type Safety | Performance | Pattern Compliance | Completeness | Maintainability>
  - **Suggested fix**: <concrete, actionable fix>

### HIGH

- **[F002]** `file.ts:73` — <description>
  - **Status**: Open
  - **Category**: ...
  - **Suggested fix**: ...

### MEDIUM

- **[F003]** ...
  - **Status**: Open
  - ...

### LOW

- **[F004]** ...
  - **Status**: Open
  - ...

## Validation Results

| Check      | Result                |
| ---------- | --------------------- |
| Type check | Pass / Fail / Skipped |
| Lint       | Pass / Fail / Skipped |
| Tests      | Pass / Fail / Skipped |
| Build      | Pass / Fail / Skipped |

## Files Reviewed

- `file1.ts` (Modified)
- `file2.ts` (Added)
- `file3.ts` (Deleted)
```

`## Worktree Setup` sits between `**Decision**:` and `## Summary`, and only when
the review ran with worktree isolation.

## Linear PR references

Linear turns a bare `#<N>` in a Document into a link to any linked pull request
numbered `<N>`, in any repository. In linear mode, never write a bare `#<N>` in
a review or fix report, including inside `<TITLE>`.

- PR review heading, with the URL from `gh pr view <N> --json url` and
  `<owner>/<repo>` taken from that URL:

  ```markdown
  # PR Review [<owner>/<repo>#<NUMBER>](<PR URL>) — <TITLE>
  ```

- Any other PR or issue number: write `<owner>/<repo>#<N>`, which Linear leaves
  as plain text.
- Literal source text that contains `#<N>`, such as `[--tag #1]`: quote it
  unchanged in inline code, titles included. Linear does not link inside code.
- Fix report heading: `# Fix Report: <source-name>` (for example
  `pr-42-review`) has no `#<N>`, so it is the same in both modes.

Local mode keeps the template heading, `# PR Review #<NUMBER> — <TITLE>`.

## Quick-mode variant

Quick reviews omit `## Validation Results` (no toolchain runs) and
`## Worktree Setup` (no worktree is ever created). All other sections — Header,
Summary, Findings (with full `[F###]`, `Status:`, `Category:`,
`Suggested fix:` fields per finding), Files Reviewed — are identical to the
standard template, so `/skill:review-fix` parses them without special-casing.

## Finding ID rules

- Ordering: IDs are assigned ordered by severity (CRITICAL first), then by
  file path.
- Sequential: IDs start at `F001` and increment by one.
- Stable per file: once assigned in a given review artifact, an ID is never
  renumbered, even after a fix is applied.
- Per-artifact: IDs are scoped to a single review file. A fresh code-review
  pass generates a new file with its own `F001`-restart counter.
- Assigned in REPORT phase: in both sequential and parallel paths, IDs are
  assigned during the REPORT phase (Phase 3 for local, Phase 6 for PR), AFTER
  merge and sort. Reviewer agents in parallel mode do NOT assign IDs.

## Status field rules

Every finding has a `Status` field. Valid values:

| Status | Meaning                                                                                                      |
| ------ | ------------------------------------------------------------------------------------------------------------ |
| Open   | Default on first write. Not yet processed by `/skill:review-fix`, or below the fix skill's severity threshold. |
| Fixed  | Successfully fixed by `/skill:review-fix`. Set by the fix skill — code-review itself never writes this.        |
| Failed | Attempted by `/skill:review-fix` but the fix broke validation. Set by the fix skill.                           |

`/skill:code-review` and `/skill:quick-review` only ever write `Status: Open`. All
other states are set in place by `/skill:review-fix` (or, for inline hand-offs,
reported by `/skill:quick-fix` without editing any artifact).

For Linear PR reviews, Open with `**Fix publication**: local only` records
an edit awaiting confirmation. Fixed requires `**Fix commit**: <full SHA>`
verified against the live PR head. These optional per-finding fields are
separate from the immutable Reviewed head. See review-fix Phases 1, 4 and 6.

## Required fields per finding

Every finding includes these four lines (in this order) so the artifact is
machine-parseable:

```
- **[F###]** `file:line` — <description>
  - **Status**: <Open|Fixed|Failed>
  - **Category**: <category>
  - **Suggested fix**: <concrete fix>
```

Findings missing a `Suggested fix` line are valid but are skipped by
`/skill:review-fix` (flagged for human judgment).
