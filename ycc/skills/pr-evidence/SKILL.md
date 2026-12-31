---
name: pr-evidence
description: 'Adds the Evidence section every PR needs: test, command or log output proving the change, plus UI screenshots or benchmarks when they apply. Use when opening or updating any pull request, before gh pr create, tea pull create or an MCP create-PR call.'
when_to_use: "Run it inside every PR workflow, including repo ship-pr skills, ycc:prp-pr, ycc:git-workflow and scripted task briefs: before gh pr create, tea pull create, an MCP create-pull-request tool or gh pr edit --body, and while filling a PR template's Testing, Design or Reviewer Notes section. Run /ycc:pr-evidence when a brief names it."
allowed-tools:
  - Read
  - Grep
  - Glob
  - Write
  - Agent
  - Bash(git:*)
  - Bash(gh:*)
  - Bash(node:*)
  - Bash(python3:*)
  - Bash(ffmpeg:*)
  - Bash(hyperfine:*)
  - 'Bash(${CLAUDE_PLUGIN_ROOT}/skills/pr-evidence/scripts/classify-change.sh:*)'
---

# PR Evidence

Every pull request an agent opens carries evidence that it does what it says, so
the reviewer can see the result instead of inferring it from the diff. Code
changes get the output that proves the behavior: a test that fails on the base and
passes on the branch, a command or API call run before and after, or the log
lines that show the fix. UI changes add before/after screenshots at several
viewports (plus video for motion). Performance changes add real base-vs-branch
benchmarks with variance and a graph. Only docs, CI and dependency-bump PRs get a
one-line skip reason.

Run it in every PR workflow, after the branch is ready to push and before the
create call: repo-local ship skills (for example `crm-ship-pr`), `ycc:prp-pr`,
`ycc:git-workflow`, and task briefs that spell out their own PR steps. A brief or
template that says how to write the PR body does not replace this skill: put the
Evidence section inside that template. Invoke it explicitly as `/ycc:pr-evidence`.

## Fast path

1. Run the classifier (Phase 0). It takes seconds.
2. `kind=none`: record the skip reason and go to Phase 3, which picks the skip
   line. A CI-only change gets the CI line, which needs a run of the changed
   workflow; until one exists, write the blocker and update it after the PR's
   checks run (Phase 4).
3. `kind=behavior`: run the Phase 1 setup (it sets `EVIDENCE` and `MERGE_BASE`
   and adds the base worktree), capture inline (Phase 2b), and write the section.
   No subagent is needed.
4. `ui` or `perf`: follow Phases 1 to 4. When the PR also changes behavior that
   the screenshots or benchmarks don't show (for example a background job next
   to a UI change), run Phase 2b for that behavior too.

## Hard rules

- **Real or nothing.** Every image comes from running the base and the branch.
  Never mock, edit, or reuse a screenshot, and never estimate a benchmark number.
  When capture is impossible (app needs secrets, a device, or paid services),
  say so in the PR under Evidence with the blocker. Do not skip silently.
- **Same conditions on both sides.** Same machine, data, viewport, flags, build
  mode and port. Only the code differs.
- **Never commit evidence to the feature branch.** Keep it under the evidence
  directory below and upload it as PR attachments.
- **No secrets or personal data in images.** Use seeded or test accounts. Mask
  tokens, emails and live data. Look at every image before upload.
- **Delegate the capture.** It is long and noisy; keep it out of the main context
  (Phase 2).

## Phase 0: Classify

```bash
"${CLAUDE_PLUGIN_ROOT}/skills/pr-evidence/scripts/classify-change.sh" --base origin/<base>
```

It prints `kind=ui|perf|ui+perf|behavior|none` with reasons. Treat it as a hint and confirm
against the diff:

- **UI** means a user could see the difference: markup, styles, components,
  copy, layout, icons, themes, client-side state that changes what renders, or
  terminal output a user reads. A refactor that should render identically still
  counts when it touches UI files, and the evidence is "no visual change".
- **Perf** means the PR claims or risks a speed, memory, size or throughput
  change: `perf:` commits, optimisation work, hot-path rewrites, caching,
  dependency or build-flag changes on a hot path, or touched benchmarks.
- **Behavior** (`behavior`) for every other change to code or config with a
  runtime effect: bug fixes, new endpoints and MCP tools, CLI changes, migrations,
  refactors. Agent instructions count too (skill, agent, command and rule
  Markdown, `AGENTS.md`, `CLAUDE.md`): their proof is an eval or a run that shows
  the new instruction followed. A refactor's evidence is that the same tests pass on both sides.
- **Skip** (`none`) for docs, CI, release, backport and dependency-bump PRs with
  no runtime effect. Also skip when the user said to.

Record the skip reason for the PR body and go to Phase 3.

## Phase 1: Prepare

```bash
SLUG=$(git rev-parse --abbrev-ref HEAD | tr '/' '-')
EVIDENCE="$(git rev-parse --path-format=absolute --git-common-dir)/pr-evidence/$SLUG"
MERGE_BASE=$(git merge-base origin/<base> HEAD)
mkdir -p "$EVIDENCE"
git worktree add --detach "$EVIDENCE/base-src" "$MERGE_BASE"
```

The evidence directory lives inside the git directory, so it is never committed
and every worktree of the repo can reach it. Compare against the merge base, not
the moving tip of the base branch. Remove the base worktree in Phase 4.

## Phase 2: Capture (subagents)

Dispatch one `pr-evidence-collector` agent (`subagent_type: "ycc:pr-evidence-collector"`) per evidence kind (UI and perf in
parallel, in one message), following
`${CLAUDE_PLUGIN_ROOT}/skills/_shared/references/standalone-dispatch.md`. Inline
everything it needs in the prompt, because agent installs do not ship skill files:

- kind (`ui` or `perf`), repo path, base worktree path, merge-base and head SHAs
- evidence directory (`$EVIDENCE/ui` or `$EVIDENCE/perf`)
- what changed and where, in a few lines, with the files that matter
- how to install, build and run the app or benchmarks, if you know
- absolute paths of the helper scripts:
  `${CLAUDE_PLUGIN_ROOT}/skills/pr-evidence/scripts/capture-ui.mjs` and
  `${CLAUDE_PLUGIN_ROOT}/skills/pr-evidence/scripts/bench_report.py`
- the contents of the matching reference:
  `${CLAUDE_PLUGIN_ROOT}/skills/pr-evidence/references/ui-evidence.md` or
  `${CLAUDE_PLUGIN_ROOT}/skills/pr-evidence/references/perf-evidence.md`

**Separate threads.** When the runtime offers task threads instead of subagents
(for example T3 Code or Orca), start one thread per kind with the same brief.
Ask it to hand back only the manifest path and its summary, then read the
manifest from the shared evidence directory. Without subagents or threads, do
the capture inline, following the same reference.

**Hand-back contract.** The collector writes `$EVIDENCE/<kind>/manifest.json`:

```json
{
  "kind": "ui",
  "status": "captured|blocked",
  "blocker": null,
  "summary": "one or two sentences",
  "files": [{ "path": "/abs/file.png", "caption": "Settings, mobile 375x667", "changed": true }],
  "markdown": "/abs/evidence-section.md"
}
```

Check that each listed file exists and open two or three of the images yourself.
If a UI change shows `changed: false` everywhere, the capture probably missed the
changed screen: send the agent back once with the specific route or state.

## Phase 2b: Behavior evidence (inline)

Follow `${CLAUDE_PLUGIN_ROOT}/skills/pr-evidence/references/behavior-evidence.md`.
Pick the one or two proofs that show the PR's claim, run them, and save trimmed
output under `$EVIDENCE/behavior/`. Do this yourself; it is short. When the
behavior run is the only capture, remove the base worktree right after it:
`git worktree remove --force "$EVIDENCE/base-src"`.

## Phase 3: Write the Evidence section

Build the PR body's `## Evidence` section from
`${CLAUDE_PLUGIN_ROOT}/skills/pr-evidence/references/pr-body-and-hosting.md`.
It goes right after the summary, so the reviewer sees it first. Keep unchanged
viewports and raw numbers in `<details>` blocks.

## Phase 4: Attach and clean up

Upload the files as PR attachments, following the hosting order in
`pr-body-and-hosting.md`. With gh 2.99 or later, reference each local file in the
body and pass it to `gh pr create --attach`; gh swaps the paths for uploaded URLs.
When the PR is created another way (GitHub MCP, `tea`), run
`gh pr edit <n> --body-file <body> --attach ...` right after. Then:

```bash
git worktree remove --force "$EVIDENCE/base-src"
```

Keep the rest of `$EVIDENCE` until the PR merges, for re-runs after review.

If the Evidence section says a CI run is to follow, replace that line with the
run link once the PR's run of the changed workflow finishes.

## Updating an open PR

When later pushes change the UI, the measured code, or the behavior the
evidence proves, or add behavior the evidence doesn't cover yet, re-run the
affected kind and post the new evidence with
`gh pr comment <n> --attach ...`, noting the commit it was captured at.
