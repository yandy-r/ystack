# Planning Docs Mode

## Contents

- 1. Dry run
- 2. Confirm this repository
- 3. Import
- 4. Prune
- 5. Summary

`/clean --planning-docs` imports finished planning docs into Linear, then removes
them from the repository. It is a one-shot migration for repos that kept plans in
`docs/plans`, `docs/prps`, `docs/research`, and `docs/internal` before the artifact store.

It replaces Phases 0-5 of `SKILL.md`: deploy no agents and write nothing under the target.
The default is a dry run. Nothing reaches Linear or Git until the user confirms **this**
repository in **this** run. One repository per run; an earlier yes for another
repository does not carry over.

Script: `~/.gemini/config/plugins/ycc/skills/clean/scripts/planning_docs.py`. It never calls Linear.

## 1. Dry run

`<target>` must be a repository root. For a package's own docs, pass the root and
`--root packages/x/docs/plans`.

1. Create a scratch directory outside the repository and record its literal path as
   `WORKDIR`: `mktemp -d "${TMPDIR:-/tmp}/ycc-planning-docs.XXXXXX"`.
2. Scan once, so the report the user confirms is the one that is imported:

   ```bash
   "${HOME}/.gemini/config/plugins/ycc/skills/clean/scripts/planning_docs.py" scan --repo "<target>" --save "$WORKDIR/report.json"
   ```

   Options: `--stale-days N` (90), `--grace-days N` (14), `--root DIR`, `--keep GLOB`,
   `--include GLOB`. The last three repeat.

3. Show the whole Markdown report.
4. With `--dry-run` or `--report-only`, or headless: stop here with
   `Dry run complete. Nothing was imported or removed.`

### Verdicts

| Verdict     | Meaning                                                                                                                                                                                                               |
| ----------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `completed` | In a `completed/` or `archive/` directory, has a done status, has every checkbox ticked, or its path names an issue that a later code commit shipped and no box is open. Unchanged for the grace period.              |
| `stale`     | Marked superseded or abandoned, or unchanged for `--stale-days`.                                                                                                                                                      |
| `review`    | Not provable: old notes under `docs/internal`, shipped issues with open checkboxes, and files that are not Markdown. Not touched. `--include` turns a Markdown file into `stale`; other files are the user's to move. |
| `keep`      | Recent, a decision record or index, marked living, edited in the working tree, or still referenced from a file that stays.                                                                                            |

References are found in every text file Git does not ignore, committed or edited: repository paths, relative links, URLs,
feature directories, and distinctive file names. A path that code builds from pieces is
not found, so ask the user to check the list before confirming.

## 2. Confirm this repository

First read the Linear mapping of the **target**, not of the current directory:

```bash
bash "${HOME}/.gemini/config/plugins/ycc/ycc-shared/scripts/resolve-artifact-store.sh" --shell "<target>"
```

When the workspace, team, or label is empty, fill it as in
`~/.gemini/config/plugins/ycc/ycc-shared/references/artifact-store.md` > Save step 2, but only
gather the values: skip its pointer setup, which would write to the repository.

Ask once (class `confirm-destructive`), naming the `owner/repo` slug, the counts, and the
Linear workspace, team, and label:
`Import {n} docs from {owner/repo} into Linear {workspace}/{team} ({p} projects, {a} archived), then remove them in one commit?`
Options: proceed, change the selection (rerun step 1 with `--keep` or `--include`), or
stop. Never mark proceed as recommended. Anything but a clear yes stops the run.

Then check, before the first Linear write:

- The checkout is on a topic branch with nothing staged. If not, stop and say so.
- artifact-store.md > Linear call gate passes.
- The docs contain no secrets. If one does, leave it out and tell the user.

## 3. Import

Write `{}` to `$WORKDIR/imports.json` first, unless a retry already has that file. Work through `projects` in `report.json`, using the mapping the user confirmed:

1. **Project.** Find a Project named exactly `name` with the repository label. Reuse one
   that exists, but never change its state or archive it: people own it. Otherwise create it and append its
   id to `$WORKDIR/created-projects.txt`, so a retry knows this workflow made it. When
   `ARTIFACT_LINEAR_PROJECT` is set, put every Document in that Project instead, and skip step 5.
2. **Documents.** One per path, titled `<slug> · <kind>` from the report's `docs` entry. The
   body is the scanned version, unchanged: `git -C "<target>" show <sha>` with the `sha` from
   the report, not the file on disk. Split bodies over about 100 KB as in artifact-store.md > Size
   and diagrams. Search for the title first. If a Document with that title exists and its
   body matches (step 3), reuse it. If it differs, skip the path, drop
   any entry an earlier run left for it in `imports.json`, and report it; never overwrite.
3. **Check.** Read each Document back and compare all of its content, in order, with what
   was uploaded: headings, paragraphs, list items, code blocks, and tables. Linear may
   restyle Markdown (list markers, spacing); that is a match. Missing, reordered, or
   reworded text is not: fix the Document and check again, or leave the path unrecorded.
4. **Record** the path in `$WORKDIR/imports.json` right after its check, before the next
   write. For a split doc, record the first part, and only once every part is checked:

   ```json
   { "docs/plans/x/plan.md": { "document": "<id>", "sha": "<sha from report.json>" } }
   ```

5. **Archive.** When `archive` is true, the Project's id is in `created-projects.txt`, and all its documents
   are recorded, set it to completed and archive it. If the Linear MCP has no archive
   tool, leave it completed and list it for the user to archive. Never delete a Project
   as a substitute. Projects with `archive: false` stay in backlog.

On a failed Linear write, stop importing (class `failure-recovery`). Report what was
recorded, and offer to prune only that. First repeat step 3 for every path recorded by an
earlier run, and drop the entries that fail. A retry reuses the same `$WORKDIR`. Without it, list
completed Projects from the earlier run for the user to archive by hand.

## 4. Prune

Preview, then commit with the slug the user confirmed:

```bash
"${HOME}/.gemini/config/plugins/ycc/skills/clean/scripts/planning_docs.py" prune --repo "<target>" \
  --report "$WORKDIR/report.json" --imports "$WORKDIR/imports.json"
"${HOME}/.gemini/config/plugins/ycc/skills/clean/scripts/planning_docs.py" prune --repo "<target>" \
  --report "$WORKDIR/report.json" --imports "$WORKDIR/imports.json" --confirm "<owner/repo>"
```

`prune` rescans first. It keeps any doc that is not in `imports.json`, changed since the
import, or is referenced again. It refuses a slug that does not match the repository, a
default branch, an unfinished merge, and an index with staged changes. The result is one local
`docs(internal): …` commit. Never push it; the user opens the pull request.

## 5. Summary

Report the commit, the docs removed, the docs imported but kept with the reason, the
Projects with links, and any Project left to archive by hand. Keep `$WORKDIR` and print its
path when anything was skipped.

If planning docs remain, suggest hiding them from agent search with a root `.ignore` file,
which ripgrep-based search tools honor. Reading a file by its path still works:

```gitignore
/docs/plans/
/docs/prps/
/docs/research/
```
