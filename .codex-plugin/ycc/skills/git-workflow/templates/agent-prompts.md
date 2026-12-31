## Native prompt substitution

Before forwarding any prompt, replace every `<installed ycc plugin root>` with the absolute installed ycc plugin root (resolve `../../..` from this document's directory). Forward only absolute resource paths; keep the user's project as cwd.

# Agent Prompt Templates

Use this at Step 14 after choosing the agent path in Phase 1. Prepare one
`docs-git-committer` prompt per independently committable change.

## Agent Scope Guidelines

- Group by feature or logical area. Include its tests and documentation.
- Assign each path to exactly one agent, including shared docs and new files.
  Combine scopes that need the same file or give it one explicit owner.
- Aim for 2–15 files and one session per scope. A complex single file can
  stand alone. Combine small related changes instead of dispatching per file.
- Name the outcome, list every path and describe what changed and why.
  Include dependencies, compatibility impact and any documentation override.

## Coordination Guidelines

- For one cohesive change (typically under 10 files), use one Agent call.
- For independent features, especially at 10+ files, send all Agent calls
  in one message. Use one call per scope, even when several share a type.
- Use sequential calls only for commit dependencies, tight coupling or high
  conflict risk. State the order and what each dependent agent needs.
- Use `Commit [feature-name] with docs` as the description. Fill the prompt
  below and include the applicable variation before dispatch.

## Standard Agent Prompt Structure

```text
You own the documentation and commit for [feature scope].

## Changed Files in Your Scope

[Exact paths, including tests and any documentation you own]

## Context

[What changed, why, dependencies and compatibility impact]

## Documentation Templates

[Dispatch template, project template or built-in structure, in that order]
[Documentation decision, applicable variation and any --no-docs flag]

## Your Tasks

1. Review the diff for your assigned files only.
2. Apply the guidance in
   <installed ycc plugin root>/skills/git-workflow/templates/documentation-decision.md
   Resolve the template before writing. Use the docs-git-committer built-in
   structure for the selected doc type if no override applies.
3. Read this reference before drafting the Conventional Commit message:
   <installed ycc plugin root>/skills/git-workflow/templates/commit-types.md
4. Validate the full message before committing. Revise and rerun until it passes:
   <installed ycc plugin root>/skills/git-workflow/scripts/validate-commit.sh "<your-commit-message>"
5. Commit source, tests and accompanying docs together in ONE commit.
   Chain staging and committing in a single command with explicit paths:
   git add -- [paths] && git commit -m "<validated message>" -- [paths]

## Important Constraints

Use only Git CLI commands for version control. Stay within your assigned
scope. Do not push or handle PRs or issues. The main skill owns those steps.

## Expected Output

Return the commit hash and message, files committed, docs created or updated,
and the reason for each documentation decision, including skips.
```

## Template Variations by Change Type

### New Feature Implementation

Use `feat`. Include the user flow and create concise, user-focused
`docs/features/[feature-name].doc.md`. Identify any public API changes.

### Bug Fix

Use `fix`. Give the symptom, cause and verification. Explain complex fixes
in the body. Skip feature docs for simple fixes unless behavior changes.

### API Changes

List affected endpoints and before/after examples. Update the relevant
`docs/api/[endpoint-or-group].md` for public contract changes. Consider
feature docs for significant changes. Choose `feat` or `fix` by impact.
For incompatible changes, update feature docs, include migration steps and
add a `BREAKING CHANGE:` footer.

### Refactoring

Use `refactor` and explain in the body that behavior is unchanged.
Skip feature docs and `AGENTS.md` for internal restructuring.

### Security Pattern Introduction

Use `feat` for a new security feature. Document the strategy, requirements,
configuration and examples in
`docs/architecture/security.md`. Consider `[directory]/AGENTS.md` only
for a critical local rule. Keep it under 50 lines and never edit the root.
