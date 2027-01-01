---
name: bundle-release
description: 'Prepares ycc bundle releases for ycc maintainers only. Use when bumping ycc version, regenerating release bundles, or drafting ycc release notes.'
argument-hint: '<new-version> [--dry-run] [--skip-notes] [--no-publish]'
allowed-tools:
  - Read
  - Grep
  - Glob
  - Write
  - Bash(git:*)
  - Bash(gh release create:*)
  - Bash(python3:*)
  - 'Bash(ycc/skills/bundle-release/scripts/bump-version.sh:*)'
  - 'Bash(ycc/skills/bundle-release/scripts/draft-notes.sh:*)'
  - 'Bash(ycc/skills/bundle-release/scripts/preflight.sh:*)'
  - 'Bash(${CURSOR_PLUGIN_ROOT}/skills/bundle-release/scripts/bump-version.sh:*)'
  - 'Bash(${CURSOR_PLUGIN_ROOT}/skills/bundle-release/scripts/draft-notes.sh:*)'
  - 'Bash(${CURSOR_PLUGIN_ROOT}/skills/bundle-release/scripts/preflight.sh:*)'
  - 'Bash(ycc/skills/_shared/scripts/release-feature-sets.sh:*)'
  - 'Bash(${CURSOR_PLUGIN_ROOT}/skills/_shared/scripts/release-feature-sets.sh:*)'
  - Bash(./scripts/sync.sh:*)
  - Bash(./scripts/validate.sh:*)
---

# ycc Bundle Release

This skill prepares a `ycc` release by validating a clean tree, bumping the version
across all source product version fields, regenerating the derived Cursor,
Codex, and opencode bundles, running the full validator sweep, and drafting release notes. It
never commits or pushes on its own. The maintainer reviews the changes and runs the
emitted commands, or approves the release first so the agent may run them (see
Approval below).

## Arguments

Parse `$ARGUMENTS` for:

- **new-version** (required, first positional) — target semver, e.g. `2.1.0`.
- **--dry-run** — run preflight and print the full release plan, write nothing.
- **--skip-notes** — skip drafting `docs/releases/<version>.md`.
- **--no-publish** — publish nothing, even with a maintainer approval record. Pushing the
  `v<new-version>` tag starts `.github/workflows/release.yml`, which publishes the
  opencode npm package, so an approved `--no-publish` run commits and tags locally, then
  stops before the push and `gh release create`. Without an approval record the skill
  never publishes anyway.

**Questions:** class `confirm-publish` (semver concern, release-branch intent, running the Phase 7 commands); headless (no question tool or chat turn): stop before the bump and print the concern plus the rerun command. See `${CURSOR_PLUGIN_ROOT}/skills/_shared/references/question-policy.md`.

**Approval:** an agent may start this skill itself. A maintainer approval record for
`<new-version>` (see `${CURSOR_PLUGIN_ROOT}/skills/_shared/references/release-approval.md`)
lets the agent run the Phase 7 commands; without one, the skill stops after emitting them.

## Phase 0: Pre-flight

**Trusted checkout first.** This skill runs scripts from the checkout
(`ycc/skills/bundle-release/scripts/`, `./scripts/sync.sh`, `./scripts/validate.sh`), so a
modified checkout could run arbitrary code. Unless the user typed this skill's slash
command in this conversation, verify the checkout with plain `git` before running any of
them, and STOP on any mismatch:

1. `git fetch https://github.com/yandy-r/ystack.git main`, the canonical repository
   named here rather than whatever `origin` points at;
2. `git symbolic-ref --short HEAD` prints `main`;
3. `git rev-parse HEAD` equals `git rev-parse FETCH_HEAD` from step 1;
4. `git status --porcelain --untracked-files=all` prints nothing, so no uncommitted or
   untracked change can alter a script;
5. `git status --porcelain --ignored --untracked-files=all -- ycc scripts` lists no
   ignored file outside `__pycache__/` directories, so no ignored module can shadow an
   import of the checkout's scripts.

This trusts only code already merged to the canonical `main`. A pull-request branch, a
clone whose `origin` is a fork, a local commit or a local edit fails the check.

Preflight, version bumping and draft notes source `scripts/resolve-repo-root.sh` to locate the checkout.

Run `ycc/skills/bundle-release/scripts/preflight.sh`. On non-zero
exit, STOP and surface the full stderr output to the user. Do not proceed.

Checks owned by `preflight.sh`:

- Working tree is clean (`git status --porcelain` returns empty output).
- Currently on `main` branch (or user has confirmed a release branch is intentional).
- Version parity: every participating product version field (marketplace `plugins[]`
  entries, optional metadata versions and package manifests) equals the canonical
  `ycc/.claude-plugin/plugin.json` version. The helper reads
  `ycc/settings/packages.json` directly: every included native entry must have an
  existing versioned manifest regardless of `listed`; deferred/excluded paths are
  suppressed from the bounded scan, and file-copy entries are skipped. Included
  opencode npm manifests are required to exist at the lockstep version
  (check-only). `ycc-mods` is excluded. The bounded scan
  remains a backstop for unmodeled manifests; versionless marketplace entries and
  unmodeled optional manifests stay versionless. See `references/version-policy.md`
  for the exact runtime paths.
- No stale version literals (`version: X.Y.Z` or `"version": "X.Y.Z"`) in hand-edited
  docs (`CLAUDE.md`, `AGENTS.md`, `README.md`, `docs/README.md`) where the semver does
  not match the current bundle version. Author should use the `<managed by
bundle-release>` placeholder form in example snippets — see
  `references/version-policy.md` for the full rule.
- `./scripts/validate.sh` passes on the pre-release tree.

## Phase 1: Semver sanity check

Read `ycc/skills/bundle-release/references/version-policy.md`.
Compare the current version (reported by preflight output) against the requested
`<new-version>`.

Group the commits since the last tag into feature sets:

```
ycc/skills/_shared/scripts/release-feature-sets.sh --format text
```

A single `feat` commit does not require a minor; a complete feature set does. When
feature sets are listed, ask which are complete and user-visible (one multi-select
question; "none" is valid), then rerun with `--complete <set,...>` to read
`Required bump`. Several `feat` commits for one feature are one set, and a set still in
progress or hidden behind an off-by-default switch is not complete. A set whose `feat`
commits shipped in an earlier patch is not listed; if it is now complete, name it in
`--complete` anyway (the helper finds it before the range).

`Required bump` reads commit markers only, so also apply the Major rules in
`references/version-policy.md`: a renamed or removed skill, command or agent is a major
even without a `!` marker. Check with
`git diff --name-status <last-tag>..HEAD -- ycc/skills ycc/agents` (any `D` or `R` entry
for a `SKILL.md` or agent file).

The floor is the higher of `Required bump` and the Major rules. A requested version below
it (a patch over a complete set, such as a finished new skill, or a non-major over a
breaking change or a renamed/removed surface) is refused, not confirmed: stop, name what
sets the floor, and ask for a version at or above it. A patch over in-progress sets is
expected; name those sets once and continue. Headless, treat every set as in progress,
and on a refusal print the concern plus the rerun command.

## Phase 2: Dry-run check

If `--dry-run` was passed, print the full release plan:

- Current version and new version.
- Source files that will be modified: `ycc/.claude-plugin/plugin.json` and
  `.claude-plugin/marketplace.json`.
  The package model is validated, not bumped; generated `packages/**` and runtime
  manifests are check-only (including the required opencode npm manifest).
- Derived bundles that will be regenerated (`.cursor-plugin/`, `.codex-plugin/`, `.opencode-plugin/`,
  the `.omp-plugin/` catalog, and `packages/omp/<pkg>/.omp-plugin/plugin.json`).
- All commands that would be executed, in order.

Then STOP without writing or executing anything.

## Phase 3: Bump version

Run `ycc/skills/bundle-release/scripts/bump-version.sh <new-version>`.

The wrappers share `scripts/release_versions.py`, which reads
`ycc/settings/packages.json`, discovers required included native and bounded
unmodeled product version fields, and validates all inputs before writing. A missing
or malformed model or required manifest causes no writes; a write error mid-bump
has best-effort rollback only (not crash-atomic).
Generated surfaces (`packages/` including `packages/omp/<pkg>/.omp-plugin/plugin.json`,
runtime bundles, the `.omp-plugin/` catalog, `.agents/plugins/marketplace.json`)
are checked by preflight but never bumped directly. Bumped files are JSON
re-serialized (2-space indent, trailing newline), preserving key order and unrelated
fields. After it exits, surface the diff (`git diff` of the modified files from
`git status --short`) for user review. If the script exits non-zero, surface stderr
and STOP.

## Phase 4: Regenerate derived bundles

Run `./scripts/sync.sh`. Source and generated versions temporarily differ after the
bump; sync must finish before post-bump parity checks can pass. Never fix stale
generated versions by hand. Review all source package/marketplace changes along
with the generated diff; after committing the reviewed changes, `preflight.sh` can
check parity again (its clean-tree gate still applies).

If it fails, surface the following rollback command and STOP:

```
for path in ycc/.claude-plugin/plugin.json .claude-plugin/marketplace.json \
            packages .agents/plugins/marketplace.json .agents-plugin \
            .cursor-plugin .codex-plugin .opencode-plugin .omp-plugin docs/inventory.json; do
  if git ls-files --error-unmatch -- "$path" >/dev/null 2>&1; then
    git checkout -- "$path"
  fi
done
./scripts/sync.sh
```

Do not hand-edit `packages/`, `.agents/plugins/marketplace.json`, `.agents-plugin/`,
`.cursor-plugin/`, `.codex-plugin/`, `.opencode-plugin/`, or `.omp-plugin/` — regenerate them only.
The rollback loop restores tracked paths (including deleted files) but does not
remove newly generated untracked files; review those separately.

## Phase 5: Validate

Run `./scripts/validate.sh`.

If it fails, surface the same rollback command as Phase 4 and STOP. Fix the reported
error, re-run `./scripts/sync.sh` if needed, then re-run `./scripts/validate.sh` before
continuing.

## Phase 6: Draft release notes

Unless `--skip-notes` was passed, run:

```
ycc/skills/bundle-release/scripts/draft-notes.sh <new-version>
```

This reads `references/release-notes-template.md` and writes `docs/releases/<new-version>.md`.
The `{{PACKAGES_TABLE}}` placeholder is rendered from `ycc/settings/packages.json`
with Package, Runtime, Status, Mechanism, Listed, Version or target, and Notes
columns. Included packages show the release version; deferred/excluded entries
show their target. Experimental and opt-in markers come from the package model;
file-copy fallback is noted separately. Prompt the user to review the
Packages, Summary, and Upgrade Notes sections before committing. If the script
exits non-zero, surface stderr and STOP.

## Phase 7: Emit next-step commands

ALWAYS emit the following block, substituting the actual `<new-version>` value:

```
Release prepared. No commits have been made — review the diff, then run:

(
set -e
for path in ycc/.claude-plugin/plugin.json .claude-plugin/marketplace.json \
            packages .agents/plugins/marketplace.json .agents-plugin \
            .cursor-plugin .codex-plugin .opencode-plugin .omp-plugin docs/inventory.json \
            docs/releases/<new-version>.md; do
  if [ -e "$path" ] || git ls-files --error-unmatch -- "$path" >/dev/null 2>&1; then
    git add -A -- "$path"
  fi
done
git commit -m "chore(release): v<new-version>"
git tag v<new-version>
git push --atomic origin <branch> v<new-version>
gh release create v<new-version> --notes-file docs/releases/<new-version>.md --title "v<new-version>"
)
```

The subshell runs with `set -e`, so a failed `git add`, commit, tag or push stops every
later step without closing the user's shell. `--atomic` makes the branch and the tag land
together or not at all. The loop skips absent paths safely. If `--skip-notes` was passed,
omit the `docs/releases/<new-version>.md` line from the loop and the `gh release create`
line. If `--no-publish` was passed, the block ends at `git tag v<new-version>`: omit the
push and `gh release create` lines, and tell the user that pushing the tag starts the npm
publish workflow, so the push and the GitHub release are manual steps this skill does not
emit. `<branch>` is the branch that receives the release
commit: `main`, or the release branch the user confirmed in Phase 0, so the pushed tag
always points at a commit on the pushed branch. The push names that branch and the one
release tag; it never pushes other local tags.

With a maintainer approval record for `<new-version>`, and only after Phases 0–6 passed,
the agent reviews the diff and the drafted notes, then runs these commands itself and
quotes the approval line in its summary. Before the commit it checks three things and
stops if any fails: the current branch is `main` (a confirmed release branch gets the
emitted commands only); `git rev-parse -q --verify refs/tags/v<new-version>` finds no
existing tag; and `git remote get-url --push origin` is the canonical repository,
`git@github.com:yandy-r/ystack.git` or `https://github.com/yandy-r/ystack.git` (with or
without `.git`), so the push cannot land on a fork. It then:

- stops after the local commit and tag, and reports the push and the GitHub release as the
  remaining steps, when `--no-publish` was passed;
- skips `gh release create`, and reports it as the remaining step, when
  `docs/releases/<new-version>.md` does not exist (for example after `--skip-notes`).

A failed commit hook, tag or push stops the run; never retry with `--no-verify` or
`--force`. Without an approval record, stop here.

## Important Notes

- Never commits or pushes without a maintainer approval record for the version. Without
  one, the user reviews all changes and runs the emitted commands.
- Never hand-edits generated paths, including `packages/**`; use `./scripts/sync.sh`.
- Rollback command for any mid-run failure after Phase 3: the conditional
  `git checkout` loop from Phase 4 followed by `./scripts/sync.sh`.
- `references/release-notes-template.md` is the release-notes template; `scripts/draft-notes.sh` reads it (Phase 6), so read it directly only when editing the notes layout.
- See `references/version-policy.md` for semver bump rules and the never-edit list.
