# Opportunity Lenses

## Contents

- Dependency pre-pass
- Categories
- Value guide
- Rejection checklist

Scout's scanner checklist. Put the selected categories (all, or `--focus`) and the
dependency pre-pass results into each scanner brief, together with finding-hunt.md >
Finding schema.

## Dependency pre-pass

The parent runs these before Phase 2, from `REPO_ROOT`, only for manifests that exist
and tools that are installed. Each is read-only; skip any that would write inside the
repository, and never pass a fix or update flag.

| Ecosystem | Read-only command                                                                                                                        |
| --------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| npm/pnpm  | `npm outdated --json` (needs `node_modules`), else `npm view <pkg> version` per direct dependency                                        |
| Python    | `pip index versions <pkg>` per direct dependency, or the PyPI JSON API                                                                   |
| Go        | `go list -m -u -json all` (uses the module cache outside the repository)                                                                 |
| Rust      | `cargo outdated --root-deps-only --format json` when installed, else the crates.io API                                                   |
| Actions   | read `uses:` pins in `.github/workflows/`; compare with the action's latest release                                                      |
| Runtimes  | `.nvmrc`, `engines`, `python_requires`, `go` directive, `rust-version`, Docker base images; compare with the runtime's end-of-life dates |

Report direct dependencies only. Flag a major version behind, a deprecated or archived
package, or a runtime at or near end of life. One issue per dependency group that must
move together.

## Categories

The rule names in each row are the complete list for that category: use one of
them exactly, or `<category>-other` when none fits. Never coin a rule name; the
fingerprint depends on it.

| Category (`--focus` key) | Look for (**rules**: the closed list)                                                                                                                                                                                             |
| ------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `promised-features`      | README, docs, CLI help, or config options that describe behavior the code lacks or stubs (`documented-not-implemented`, `stubbed-feature`)                                                                                        |
| `todos`                  | TODO, FIXME, HACK, and "not yet supported" paths that describe a feature (`todo-feature`); skip TODOs that describe bugs (hound) or style                                                                                         |
| `api-completeness`       | CRUD gaps across sibling resources, missing pagination, filtering, sorting, bulk operations, or export that peers have (`missing-pagination`, `crud-gap`, `missing-filtering`, `missing-bulk-operation`, `missing-export`)        |
| `consistency`            | one module supports an option, format, or platform that its siblings do not (`inconsistent-option`, `platform-gap`)                                                                                                               |
| `updates`                | dependency pre-pass hits; deprecated APIs in use (`deprecated-api`, `major-behind`, `runtime-eol`, `deprecated-package`)                                                                                                          |
| `dx`                     | missing or broken dev scripts, slow or absent CI steps, no formatter or linter, hard onboarding, missing dev containers (`missing-ci-step`, `onboarding-gap`, `missing-dev-script`, `missing-formatter`, `missing-dev-container`) |
| `docs`                   | undocumented public APIs, commands, or configuration; stale examples that no longer match the code (`undocumented-api`, `stale-example`, `undocumented-config`, `undocumented-command`)                                           |
| `observability`          | no structured logs, metrics, health checks, or tracing on service paths; errors without context (`missing-health-check`, `unstructured-logging`, `missing-metrics`, `missing-tracing`, `errors-without-context`)                  |
| `performance`            | clear, measurable wins: N+1 queries, missing indexes for existing queries, repeated heavy work without caching, missing streaming for large payloads (`n-plus-one`, `missing-cache`, `missing-index`, `missing-streaming`)        |
| `ux-and-a11y`            | for UIs: missing loading, empty, and error states; keyboard and screen-reader gaps; no responsive layout (`missing-empty-state`, `a11y-gap`, `missing-loading-state`, `missing-error-state`, `not-responsive`)                    |

## Value guide

Rank by value to users or maintainers, then by effort. A finding is worth filing when
someone reading the issue would agree it is worth scheduling. Merge small related
items (five undocumented flags of one command) into one issue.

## Rejection checklist

Verifiers reject a candidate when any of these hold:

- The capability already exists (search for it under other names) or a dependency
  provides it.
- The repository's docs, ADRs, or non-goals rule it out.
- The tracker already has an open or declined issue for it.
- It is a bug or a security weakness (route to hound or warden).
- It has no anchor in the repository (pure speculation), or the version data is stale.
