# Branching and releases

These rules decide where every change to ystack (the `ycc` bundle) goes and how
versions ship. They apply to humans and agents alike, on every task, without being
restated in prompts.

The core idea: **a change's target release is decided before work starts, and the target
decides the base branch.** A release is a tag on a branch — never a set of commits picked
from somewhere else after the fact.

## Current state

The block below is read by tools; the table is generated from it. Change both with
`release-state-update.sh` (or `/ycc:release-model`), never by hand.

<!-- ycc-release-state
model: trunk-only
trunk: main
support: latest-minor
backport_label: backport:{X.Y}
tracker: none
-->

<!-- ycc-release-state:table:begin -->

Model: **trunk-only**. Support window: latest-minor.

| Role  | Branch | Notes                        |
| ----- | ------ | ---------------------------- |
| Trunk | `main` | Every release is tagged here |

<!-- ycc-release-state:table:end -->

## Rules

1. **Know the target before you branch.** A bug in a shipped version is a patch; everything
   else goes to the next release, unless the maintainer says otherwise. Name it in the PR
   description (see [Planning](#planning)).
2. **Branch off `main` and PR back into it.** Topic branches are short-lived (days, not
   weeks) and named `<type>/<issue-id>-<slug>`. If one falls behind, rebase it.
3. **Never "sync" one long-lived branch into another.** No `sync main into …` PRs.
4. **Every release comes from `main`.** Fixes ship in the next release; there are no
   maintenance branches and no backports. When an older version needs patches, upgrade the
   model with `/ycc:release-model --upgrade` instead of branching ad hoc.
5. **No new long-lived branches.** Large work lands on `main` in small PRs. See
   [Unfinished work](#unfinished-work).
6. **`main` is always releasable.** CI green, and nothing half-built reachable by users.
7. **A maintainer approves each release once** ("ship x.y.z to prod?"), following
   [Releasing](#releasing). After that approval, agents may tag, publish and cut the release.
   The approval must name the version; the
   [release approval contract](ycc/skills/_shared/references/release-approval.md) says what
   it covers.

## Where does my change go?

Every change targets the next release and goes into `main`. Bugs and security fixes
may prompt an earlier release; they never create a branch of their own.

## Unfinished work

Big features merge incrementally instead of living on a side branch. Anything a user could
reach before it is finished stays hidden: behind a setting or environment variable that
defaults to off, or simply not wired into navigation or routes until the last PR. When a
change cannot be hidden (a rename, a data-directory move), prepare everything behind the
scenes first and make the switch in one final PR shortly before the release.

List the project's feature switches here as they are added, with their default and the
release that flips them.

### Open v6.0.0 package-model gates

The package model is recorded in
[ADR 0001](docs/internal/adr/0001-package-model-and-versioning.md). Only its gates that are
still open are listed here; they change nothing about the release procedure below.
Per-package status is in [`ycc/settings/packages.json`](ycc/settings/packages.json). Set
`listed: true` for a new package only after package validators, lockstep preflight,
migration and dedupe tests, and clean-machine fork installs pass for it.

| Gate                      | State                                                                                                                                                                 | Flips when                                                                           |
| ------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------ |
| Codex `ycc-hooks`         | Excluded. Hook trust is verified ([spike](docs/internal/spikes/codex-hook-trust.md), YAN-1149), but shipping Codex hooks is still No-Go.                              | An adapted `SessionStart` / `UserPromptSubmit` reporter is implemented and verified. |
| Claude `ycc-agents` split | Deferred to **v7.0.0** as a breaking change, with distinct manifest names and qualified `ycc-agents:` references ([spike](docs/internal/spikes/claude-namespace.md)). | Production reference validation and live dispatch tests pass, then v7.0.0 ships.     |

## Releasing

Tags follow `vX.Y.Z` and are cut on `main`. Hand-edited version files:
`ycc/.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json` (always the same
version). Generated package manifests are not edited by hand. `./scripts/sync.sh`
refreshes them, and preflight checks that they match. Changelog: none; each release
has notes in `docs/releases/<version>.md`.
A minor needs a complete feature set, not just a `feat:` commit: several `feat` commits
for one feature (same scope, or a shared `Feature-Set:` footer) ship in patches until the
set is complete. Breaking changes are always a major.
`/ycc:bundle-release` prepares a release. It publishes only with the maintainer's approval
for the version (rule 7).

### Every release — from `main`

1. On an up-to-date `main`, run `/ycc:bundle-release <version>`. It bumps the source
   version fields, runs `./scripts/sync.sh` (including `packages/claude/` and
   `packages/cursor/`), runs `./scripts/validate.sh`, and drafts
   `docs/releases/<version>.md`. This step never commits.
2. Review the notes, then commit `chore(release): vX.Y.Z` with the version bump, the
   regenerated bundles, `docs/inventory.json` and the release notes.
3. Tag `vX.Y.Z` on that commit and push `main` with that one tag. The tag push starts
   the npm publish workflow, so it counts as publishing.
4. Publish the GitHub release from `docs/releases/<version>.md`.

`/ycc:bundle-release` prints the exact commands for steps 2–4. An agent holding the
maintainer's approval for the version (rule 7) starts `/ycc:bundle-release` itself and runs
steps 2–4; nobody types a second command. Without that approval it stops after step 1.
Use `/ycc:releaser` only for other projects.

## Planning

Targets are decided in the PR description: say which release a change is for.
