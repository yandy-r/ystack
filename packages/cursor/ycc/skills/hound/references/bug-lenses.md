# Bug Lenses

## Contents

- How to use this file
- Categories
- Severity guide
- Rejection checklist

Hound's scanner checklist. Put the selected categories (all, or `--focus`) into each
scanner brief, together with finding-hunt.md > Finding schema.

## How to use this file

Read the area's entry points first, then follow data into the code. For each category,
look for the listed patterns, and confirm each hit against the code around it before
reporting it. Prefer a few well-evidenced findings over many guesses. Report
`confidence: low` only when the defect is plausible but the trigger is unclear.

## Categories

The rule names in each row are the complete list for that category: use one of
them exactly, or `<category>-other` when none fits. Never coin a rule name; the
fingerprint depends on it.

| Category (`--focus` key) | Look for (**rules**: the closed list)                                                                                                                                                                                                                                                                          |
| ------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `logic`                  | inverted or off-by-one conditions, wrong operator, unreachable branch, wrong variable, swapped arguments, integer division or overflow, float equality (`inverted-condition`, `off-by-one`, `wrong-arg-order`, `wrong-operator`, `wrong-variable`, `integer-overflow`, `float-equality`, `unreachable-branch`) |
| `error-handling`         | swallowed or ignored errors, catch-all that hides failures, error returned as success, missing `await` on a rejecting promise, partial writes left on failure (`unchecked-error`, `swallowed-exception`, `missing-await`, `error-as-success`, `partial-write`)                                                 |
| `null-and-bounds`        | null/undefined/None dereference, empty-collection access, index out of range, unchecked map lookup, unwrap/`!` on fallible input (`null-deref`, `index-out-of-range`, `unchecked-unwrap`, `division-by-zero`, `empty-collection-access`, `unchecked-lookup`)                                                   |
| `concurrency`            | data races, shared mutable state without locks, check-then-act, deadlock ordering, goroutine/task leaks, unawaited background work, non-atomic counters (`data-race`, `toctou`, `task-leak`, `deadlock`, `non-atomic-update`, `unawaited-task`)                                                                |
| `resources`              | leaked files, sockets, connections, timers, or subscriptions; missing `close`/`defer`/`finally`/context managers; unbounded caches or queues (`resource-leak`, `unbounded-growth`, `missing-cleanup`)                                                                                                          |
| `state-and-data`         | stale cache invalidation, lost updates, non-idempotent retries, wrong transaction scope, timezone or locale bugs, encoding bugs, precision loss in money (`lost-update`, `timezone-bug`, `money-float`, `stale-cache`, `non-idempotent-retry`, `transaction-scope`, `encoding-bug`)                            |
| `contracts`              | caller and callee disagree on types, units, nullability, or ordering; schema and code drift; API response shape differs from its docs or types; wrong default (`contract-mismatch`, `schema-drift`, `wrong-default`, `unit-mismatch`)                                                                          |
| `async-and-lifecycle`    | race between init and use, event handlers registered twice, cleanup that never runs, retries without limit or backoff, timeouts missing on network calls (`double-registration`, `unbounded-retry`, `init-race`, `missing-timeout`, `cleanup-never-runs`)                                                      |
| `config-and-env`         | missing env var crashes at runtime instead of startup, wrong default per environment, feature flag inverted, path handling that breaks on another OS (`missing-config-check`, `os-path-bug`, `inverted-flag`, `wrong-env-default`)                                                                             |
| `tests-hiding-bugs`      | skipped or always-passing tests that cover a broken path, assertions that cannot fail, mocks that hide a real mismatch (`vacuous-test`, `skipped-failing-test`, `mock-hides-mismatch`). File the bug they hide, not the test.                                                                                  |

Language hints: Go `err` shadowing and nil-interface checks; Rust `unwrap`/`expect` on
input and `unsafe` invariants; Python mutable defaults and late-binding closures;
TypeScript `any` leaks, floating promises, and `==`; shell unquoted expansions and
missing `set -e` paths; SQL `NULL` comparisons.

## Severity guide

| Severity   | Meaning                                                                   |
| ---------- | ------------------------------------------------------------------------- |
| `critical` | data loss or corruption, or a crash of a core path, on common inputs      |
| `high`     | wrong results or a crash on realistic inputs; silent failure of a feature |
| `medium`   | wrong behavior on edge cases or rare states; recoverable failures         |
| `low`      | cosmetic or very unlikely effects with a clear defect                     |

## Rejection checklist

Verifiers reject a candidate when any of these hold:

- The input or state cannot reach the code (validated earlier, type makes it
  impossible, dead code, test fixture).
- The behavior is documented or intended (comments, docs, tests asserting it).
- A caller already handles the case the finding says is missed.
- The finding is style, performance-only, or a missing feature.
- The evidence quotes code that is not in the file at the recorded commit.
