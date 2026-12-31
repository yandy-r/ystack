# Reading the compatibility-audit report

## Contents

- What each section means
- Per-target verdict semantics
- How to fix drift
- How to fix install-assumption failures
- Why we don't collapse to a single pass/fail
- Annotated sample report

This document explains how to interpret the output of `ycc:compatibility-audit`: the
structure of the human-format report, what each per-target verdict means, and how to act
on the most common failure classes.

---

## What each section means

The Markdown report has one section per target. Each section contains three subsections:

**Validator sweep** — output of `./scripts/validate.sh --only <target>` (`<target>,<target>-native`
for Claude, Cursor and Codex; `packages` for pi). Runs the per-target validators, including each generator's
`--check` drift check, manifest JSON, executable bits, and file counts. Drift means the
generated bundle is stale: a skill, agent, or rule file is missing or no longer matches the
`ycc/` source. A failure here means the bundle cannot be trusted for release.

**Install assumptions** — output of `audit-install-assumptions.sh`. Checks vary by
target. Claude checks marketplace and plugin metadata. Cursor checks the package
layout and scans selected code and config files for Claude references. Codex checks
manifest and marketplace JSON, optional MCP JSON, and the skills path. For `omp`, `OM1` passes while the root
`.omp-plugin/` is absent only if the matrix marks `INSTALL_PATH:omp` `unsupported` or `partial`
(`partial` with no listed OMP package: installed by `install.sh --target omp` from a generated
export); once the catalog exists, `OM2` requires a valid `.omp-plugin/marketplace.json`. For
`pi`, `PI1` fails closed both ways on an installable package (`packages/pi/*/package.json`): until
one exists every `pi` matrix cell must be `unsupported` (a skills-only `packages/pi/ycc/skills`
tree does not count), and once one exists `INSTALL_PATH:pi` must not be `unsupported`.

**Feature-vs-matrix** — output of `audit-target-features.sh`. Cross-references
capabilities in the source tree against `target-capability-matrix.md`. Features present
in source but absent from a bundle are flagged here with their matrix verdict alongside.

---

## Per-target verdict semantics

Each target section ends with one of three capability verdicts (from the matrix) and one
overall verdict.

**supported** — fully available with a primary-source citation in the matrix Notes
section. A missing artifact for a `supported` feature is a portability bug.

**partial** — available in a limited or adapted form. Read the note in
`target-capability-matrix.md` for that `capability:target` key before acting. For
example, `COMMANDS:cursor` is `partial` because slash commands are surfaced via rule-file
guidance, not as executable artifacts. This is expected behavior, not a bug.

**unsupported** — does not exist on that target. A matched surface is either a
portability bug (a generated artifact that should not be there) or an intentionally
target-specific file that should be documented. Verify whether the absence is intentional
before treating it as a failure.

The overall per-target verdict is:

- `FAIL` — drift detected, validation failed, or install assumptions violated.
- `WARN` — no hard failures, but `partial` or `unsupported` gaps documented in the matrix.
  These are expected and do not block release.
- `PASS` — all checks passed; only `supported` features or no gaps present.

---

## How to fix drift

Drift means the generated bundle is out of sync with `ycc/`. Run from the repository
root:

```
./scripts/sync.sh && ./scripts/validate.sh
```

`sync.sh` regenerates every generated target; `validate.sh` confirms drift and structural
correctness. After both exit 0, re-run `ycc:compatibility-audit` to confirm the validator
sweep passes.

Do not hand-edit `.cursor-plugin/` or `.codex-plugin/`. Those paths are generator-owned.

---

## How to fix install-assumption failures

Checks are keyed by short codes. One-liner remediation per group:

**Claude (C1-C4)**

- `C1` — Restore or fix `.claude-plugin/marketplace.json` so it parses as JSON.
- `C2` — In the marketplace `plugins` array, ensure the `ycc` entry has
  `"source": "./ycc"`.
- `C3` — Restore or fix `ycc/.claude-plugin/plugin.json` so it parses as JSON.
- `C4` — Supply a nonempty plugin `version`. If the marketplace entry specifies
  a version, make sure the two versions match.

**Cursor (CR1-CR4)**

- `CR1-CR4` — regenerate via `./scripts/sync.sh`. If residue persists after regeneration,
  open an issue — a generator is leaking Claude-specific content (e.g., a raw
  plugin-root variable reference) into the Cursor bundle instead of rewriting it.

**Codex (CX1-CX4)**

- `CX1-CX4` — regenerate via `./scripts/sync.sh`. If the `plugin.json` / skills directory
  mismatch persists, there is a codex generator regression; open an issue with the full
  `validate-codex-plugin.sh` output attached.

---

## Why we don't collapse to a single pass/fail

Each target operates under a different runtime contract. Cursor does not support slash
commands as executable artifacts; Codex does not support hooks. These are expected,
documented gaps — not failures. Collapsing the targets into one aggregate verdict
would obscure which target needs attention and why. The per-target verdict model preserves
this distinction: `FAIL` on `cursor` with `PASS` on `claude` and `codex` isolates the
problem to a Cursor generator regression, not a source-tree issue.

---

## Annotated sample report

Partial human-format report with inline annotations above each subsection.

```
## compatibility-audit report

# --- Target: cursor ---
# Validator sweep: two skills were added to ycc/ but not yet propagated to .cursor-plugin/.
- Validation: FAILED — drift: 2 skills missing from .cursor-plugin/ (bundle-author, compatibility-audit)
# Install assumptions: CR2 found a missing rules directory.
- Install assumptions: CR2 failed — missing packages/cursor/ycc-rules/rules/
# Feature-vs-matrix: COMMANDS is "partial" on Cursor — expected per the capability matrix.
- Feature gaps: slash commands not supported on Cursor (expected, per capability matrix)

Verdict: FAIL

---

# --- Target: codex ---
# Validator sweep: all codex validators passed and the bundle matches the source tree.
- Validation: passed (no drift)
# Install assumptions: JSON and skills path checks passed.
- Install assumptions: all checks passed
# Feature-vs-matrix: HOOKS.* are "unsupported" on Codex — expected per the capability matrix.
- Feature gaps: hooks not supported on Codex (expected, per capability matrix)

Verdict: WARN
```

The `WARN` on `codex` is not actionable — it reflects documented `unsupported` hook
status in the matrix. Only `cursor` requires action: run
`./scripts/sync.sh && ./scripts/validate.sh` to regenerate and fix the stale bundle.
