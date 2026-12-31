# Commit Types and Message Rules

Read before drafting any message, including a delegated commit. Use one
commit per logical change. Keep its source, tests and documentation together.
Apply the target repository's commit policy and hooks as well as these rules.

## Format

```text
<type>(<scope>): <subject>

[body]

[footers]
```

Omit the parentheses when there is no scope. Separate the subject, body
and footer blocks with blank lines. Remove unused blocks.

## Commit Types

Choose by the main effect of the change. Tests and docs shipped alongside
a feature or fix inherit its type.

| Type       | Use when the commit primarily changes                                 |
| ---------- | --------------------------------------------------------------------- |
| `feat`     | User or API capabilities, including new security features             |
| `fix`      | Incorrect behavior, regressions or vulnerabilities                    |
| `docs`     | Documentation only                                                    |
| `style`    | Formatting or whitespace with no behavior change                      |
| `refactor` | Internal structure with unchanged behavior                            |
| `test`     | Tests, fixtures or test coverage                                      |
| `chore`    | Maintenance such as routine dependency bumps or tooling               |
| `perf`     | Runtime speed, resource use or scalability                            |
| `ci`       | CI workflows, scripts or pipeline configuration                       |
| `build`    | Build tooling, packaging or external dependencies affecting the build |
| `revert`   | Reversal of an earlier commit                                         |

For API changes, use `feat` for new capabilities and `fix` for corrections.
Mark incompatibility separately. For a rollback, identify the reverted
commit and explain why in the body.

## Scope

Prefer the repository's existing module, feature, component, layer or package
name. The validator accepts lowercase letters, digits and hyphens. Omit the
scope for project-wide changes, when no single scope fits or when the change
is small and obvious.

## Subject Line

- Name the concrete change with a lowercase imperative verb. Omit the final period.
- Aim for at most 50 characters after the separator. The skill validator
  warns at 51–72 and rejects longer subjects.
- Move context and secondary details into the body.

## Body

For nontrivial changes, explain what changed, why it was necessary and
any important alternatives. Wrap at 72 characters and use bullets for
multiple related points.

- For a complex fix, identify the cause and how the fix prevents recurrence.
- For a refactor, state that behavior is unchanged.
- For performance work, include measured impact when available.

## Footer

### Breaking Changes

Use `BREAKING CHANGE:` followed by the incompatible change, affected callers
and required migration. Link the migration guide when available. You can
also put `!` immediately before the colon. The validator warns if `!` appears
without the explanatory footer.

```text
feat(api)!: require a project identifier

BREAKING CHANGE: Callers must supply a project ID when creating a task.
```

### Issue References

Use `Closes #123` for completed work, `Fixes #123` for a resolved bug or
`Resolves #123` where appropriate. Use `Related to #123` for partial work
that should leave the issue open.

## Validation Checklist

- Confirm the type and scope match the staged change.
- Check subject length, case, imperative wording and punctuation.
- Check body wrapping, migration details and issue references.
- Pass the complete message as one argument before committing.

```bash
~/.gemini/config/plugins/ycc/skills/git-workflow/scripts/validate-commit.sh "<commit-message>"
```

Revise and rerun until validation passes. Review any warnings before staging
and committing the assigned files.
