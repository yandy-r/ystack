# PR Body Evidence Section and Hosting

## Contents

- Evidence section template
- Skip lines
- Hosting order
- Privacy and size

## Evidence section template

Place `## Evidence` right after the PR summary (or in the template's closest
section, such as "Testing" or "Reviewer Notes", when the repo's template has no
room for a new heading). Reference images by their **local absolute path**; the
upload step rewrites them to hosted URLs.

```markdown
## Evidence

**UI** — captured at `<short-sha>` vs merge-base `<short-sha>`, Chromium, light theme.
Changed: settings form spacing and error state. No other screens moved.

| Viewport        | Before · After · Diff                                       |
| --------------- | ----------------------------------------------------------- |
| Mobile 375×667  | ![Settings, mobile](/abs/path/compare/settings--mobile.png) |
| Laptop 1366×768 | ![Settings, laptop](/abs/path/compare/settings--laptop.png) |
| Wide 2560×1440  | ![Settings, wide](/abs/path/compare/settings--wide.png)     |

Menu opening, after:

![](/abs/path/after/menu-open--mobile--after.webm)

<details><summary>Unchanged viewports (0.00% diff)</summary>

![Settings, tablet](/abs/path/compare/settings--tablet.png)

</details>

**Performance** — 20 runs per side after 3 warm-ups, Linux x86_64, 8 cores, release build.

![Benchmark change vs base](/abs/path/perf/chart.png)

| Benchmark   | Base (median ± sd) | Head (median ± sd) | Change | 95% CI          | Runs  | Verdict     |
| ----------- | ------------------ | ------------------ | ------ | --------------- | ----- | ----------- |
| parse-large | 12.1 ms ± 0.2 ms   | 9.9 ms ± 0.3 ms    | +18.2% | +16.9% … +19.4% | 20/20 | 🟢 improved |

<details><summary>How to reproduce</summary>

    hyperfine -N --warmup 3 --runs 20 -n base:parse-large '…' -n head:parse-large '…'

</details>
```

For code changes that are neither UI nor performance, use the template in
`behavior-evidence.md`. A missing proof is never a skip: write the blocker.

Lead with what the reviewer should notice, in one line per kind. Put changed
viewports first and fold the rest. A video reference must be alone in its
paragraph or GitHub renders it as a link.

## Skip lines

When a kind does not apply, write one line instead of the section:

- `Evidence: none needed (docs-only change).`
- `Evidence: CI change — <workflow> ran on this PR: <run link>.` Use it only when
  the changed workflow actually ran on the PR. A workflow that this PR does not
  trigger (for example `workflow_dispatch` only) gets a manual run link or the
  blocker instead. A workflow that runs on the PR has no run before the PR exists:
  write `Evidence: CI change — <workflow> runs on this PR; link to follow.`, then
  replace it with the run link (`gh pr edit <n> --body-file ...`) once the run
  finishes.
- `Evidence: UI not captured — the dashboard needs production credentials; reviewer should check /billing at mobile width.`
- `Evidence: no visual change expected (internal refactor); spot-check composites show 0.00% diff.`

## Hosting order

Never commit evidence to the feature branch: it bloats history and the diff.

1. **gh 2.99 or later on github.com / GHE Cloud** (`gh --version`). Pass every
   referenced file once with `--attach`; gh uploads it and rewrites the matching
   local path in the body. Alt text goes after `#`.

   ```bash
   gh pr create --title "<title>" --base <base> --body-file body.md \
     --attach '/abs/compare/settings--mobile.png#Settings, mobile' \
     --attach /abs/after/menu-open--mobile--after.webm
   ```

   For a PR that already exists, or one created through the GitHub MCP tool, use
   `gh pr edit <n> --body-file body.md --attach …`. For evidence captured after
   review, use `gh pr comment <n> --body-file note.md --attach …`. Uploads need
   push access to the repository.

2. **Older gh:** upgrade gh when you can. Otherwise push the files to an orphan
   branch named `pr-evidence` (one directory per PR) and reference them as
   `https://github.com/<owner>/<repo>/blob/<sha>/<path>?raw=true`. Pin to the
   commit SHA, not the branch, so later pushes cannot change what the PR shows.

   ```bash
   git worktree add --orphan -b pr-evidence "$EVIDENCE/host"   # first time only
   # later runs: git worktree add "$EVIDENCE/host" pr-evidence
   ```

3. **Forgejo or Gitea:** upload each file with the issue-attachments API
   (`POST /api/v1/repos/{owner}/{repo}/issues/{index}/assets`, form field
   `attachment`) after the PR exists, then edit the body with the returned
   `browser_download_url`. If that API is unavailable, use the orphan branch.
4. **No upload path at all:** keep the files in the evidence directory, list
   their paths in the PR body under Evidence, and tell the user.

Do not use public image hosts, gists of a private repository's UI, or release
assets for PR evidence: they outlive the PR and can leak private work.

## Privacy and size

- Check every image for secrets, tokens, personal data and customer content
  before upload. Mask (`maskSelectors`) or use seeded data instead.
- On a public repository, anything attached is public.
- Limits: images and GIFs 10 MB; video 10 MB on free plans, 100 MB on paid.
  `capture-ui.mjs compose` falls back to JPEG above 9.5 MB. Shorten or scale
  videos that exceed the limit.
