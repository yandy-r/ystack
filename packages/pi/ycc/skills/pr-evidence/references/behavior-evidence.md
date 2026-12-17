# Behavior Evidence

For a code change that is neither UI nor performance, show the reviewer that the
PR does what its summary claims. Pick one or two proofs, run them, and paste
trimmed output. Real runs only: never write output by hand.

## Contents

- Choose the proof
- Capture
- Write it up

## Choose the proof

Use the first that fits the PR's claim:

1. **Fails on base, passes on branch.** For a bug fix or new behavior with a test,
   copy the branch version of every new, changed or renamed test file into the
   base worktree, then run the same test on both sides, so both runs execute the
   same assertions. This is the strongest proof. Two limits:
   - Copy test-only files. When tests live in the same file as the fix (for
     example Rust `#[cfg(test)]` modules), copying would carry the fix into the
     base: use a before/after run (2) instead.
   - The base run must fail at the assertion that shows the old behavior. If it
     fails earlier (an import or symbol the branch adds), it proves nothing: use
     another proof.
2. **Before/after run.** For a CLI, API, MCP tool, migration or script, run the
   same command or request on both sides and show what changed (exit code,
   response body, rows, printed output).
3. **Logs.** For background jobs, sync or retries, show the log lines from a
   local run on the branch that prove the new path ran.
4. **Same result both sides.** For a refactor, run the affected test suite on both
   sides and show matching pass counts.

Targeted runs beat full-suite summaries. "task test passed" alone is not evidence.

## Capture

```bash
mkdir -p "$EVIDENCE/behavior"
# base worktree from Phase 1; if it is missing, create it before copying anything
[[ -d "$EVIDENCE/base-src" ]] || git worktree add --detach "$EVIDENCE/base-src" "$MERGE_BASE"
# same assertions on both sides: copy the branch's new, changed or renamed test files
git diff --name-only --diff-filter=AMR "$MERGE_BASE" HEAD -- <test paths> |
  while IFS= read -r t; do mkdir -p "$EVIDENCE/base-src/$(dirname "$t")"; cp "$t" "$EVIDENCE/base-src/$t"; done
( cd "$EVIDENCE/base-src" && <command> ) >"$EVIDENCE/behavior/base.txt" 2>&1; echo "exit=$?" >>"$EVIDENCE/behavior/base.txt"
<command> >"$EVIDENCE/behavior/head.txt" 2>&1; echo "exit=$?" >>"$EVIDENCE/behavior/head.txt"
```

Trim each file to the lines that show the difference. Mask tokens, emails,
hostnames and customer names. Never paste secret values or production data.

## Write it up

```markdown
## Evidence

**Behavior** — `<command>` at `<head-sha>` vs merge-base `<base-sha>`.
Before: `QuoteLockTest` fails, the editor still sends a price patch (409).
After: 4 passed, 0 failed.

<details><summary>Output</summary>

    base: FAIL  quote-lock.test.ts > disables price on sent quotes
    head: PASS  quote-lock.test.ts (4 tests)

</details>
```

Lead with one plain line on what changed between the two runs. When a proof
cannot run (needs secrets, a device, paid services, production data), say so
with the blocker instead of skipping: `Evidence: not captured — the sync needs
live Xero credentials; reviewer should run <command> against the sandbox.`
