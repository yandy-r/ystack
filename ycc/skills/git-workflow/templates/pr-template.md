# Pull Request Template and Guidelines

At Step 23, use the base and branch resolved in Step 22. Review the full
branch diff and `create-pr.sh --analyze` output, including changed docs.
Follow `references/pr-creation.md` for issue verification, forge selection
and creation. Preserve the repository's PR template and required sections.

## PR Title Guidelines

Use `<type>(<scope>): <description>` with the commit conventions in
`commit-types.md`. Name the affected area and use a specific imperative verb.
Aim for 60 characters or fewer for display.

- Single commit — reuse its validated subject.
- Related commits — describe the combined result for the feature.
- Unrelated commits — split where possible. Otherwise title the PR for the
  primary change and list the others in the description.

Run `validate-commit.sh` on the title and revise until it passes.

## PR Description Structure

Use these sections as a fallback. Map them into the repository template
when one exists. Replace placeholders and retain required evidence.

```markdown
## Summary

[Explain the problem, approach, impact and trade-offs in 2–4 sentences.]

## Changes

- [Group by feature or area. Explain what changed and why.]
- [Identify significant removals, refactors and dependency changes.]
- [Call out configuration, deployment or database migrations.]

## Documentation

[Separate created and updated paths. Include feature, API, setup and
architecture docs as applicable. Explain why if no docs were needed.]

## Testing

### [Feature or fix]

[Prerequisites, setup, commands and test data]

1. [Action and expected result]
2. [Edge case or error path and expected result]

[For fixes, show reproduction before and verification after. For refactors,
show how you verified unchanged behavior. Repeat for each affected area.]

## Related Issues

[Verified issue links and any relevant design docs or RFCs]

## Breaking Changes

[State “No breaking changes” or identify what breaks and who is affected.
Show before/after usage, code and configuration migration steps, and how
to verify the migration. Link the migration guide.]

## Checklist

- [ ] Self-review complete and project conventions followed
- [ ] Complex logic explained and documentation updated as needed
- [ ] Tests added or updated and passing locally
- [ ] No new lint warnings
- [ ] Issues linked and breaking changes documented
```

For Step 26a, use `Closes KEY-123` for verified Linear work and `Refs KEY-123`
for references. Use `Closes #123` for linked GitHub issues completed here.
`Fixes` for bugs and `Resolves` also close issues. Use `Related to` for partial
GitHub work. Never duplicate lines already present in the template.

## PR Types and When to Use Them

- **Regular PR** — ready for immediate review and merge after approval.
  Work and docs are complete and tests pass. Use `gh pr create` on GitHub.
- **Draft PR** — work or docs are incomplete, tests fail, early feedback
  is wanted or breaking changes need agreement. Use `gh pr create --draft`
  on GitHub and `gh pr ready [PR-number]` once ready.

## PR Size Guidelines

- Up to 300 changed lines preferred. Keep one focused change.
- Through 800 lines, group related work into logical commits and explain
  each area. Consider splitting independent changes.
- Above 800 lines, split if possible. If unavoidable, document the design,
  consider an RFC and schedule a synchronous review.

## Quality Checklist

- Review the diff for debug output, commented-out code, oversized functions,
  missing error handling and TODOs without issue links.
- Check new behavior, integration coverage for features, edge cases and
  test reliability. Include manual checks and expected results.
- Verify feature and API docs, README setup changes and migration guidance.
- Adapt the checklist to project requirements. Identify deployment steps,
  database migrations and any tests still outstanding.
