# Documentation Decision Guide

## Decision Framework

At Step 6, decide separately for each feature or change. Record why you
updated or skipped docs. Include any updates in the same commit as the change.

1. Honor `--no-docs`. Skip extra docs for docs-only or test-only changes,
   formatting, typos, obvious edits and internal refactors.
2. Identify who needs to act. Users need feature guides, API consumers need
   contracts and new developers need setup or architecture guidance.
   Skip information with no audience.
3. Judge impact. New features and substantial changes (often more than four
   files) deserve review. Small fixes (often fewer than three files) rarely
   need docs. A single changed endpoint can still break clients.
4. Document lasting decisions. Explain a temporary workaround in a code
   comment. Mark experimental behavior and keep its docs minimal.

Resolve the structure before writing. Use the dispatch template first,
then a project template, then the matching `docs-git-committer` built-in
structure. Update the existing topic when possible.

## Feature Documentation (docs/features/)

Use `docs/features/[feature-name].doc.md` for new user-facing features,
new integrations, complex data flows, significant API changes and breaking
changes. Include migration guidance for affected users.

- Explain the outcome, user flow and data flow.
- Identify key implementation files, configuration, limitations and edge cases.
- Keep feature-specific design here. Link to shared architecture or API docs.
- Skip ordinary fixes unless behavior changes. Minor performance improvements
  and internal module changes alone do not need a feature guide.

## AGENTS.md Updates (RARELY NEEDED)

Never update the root `AGENTS.md`. Consider only the affected directory.
Require all the conditions in at least one of these cases.

- A new critical pattern is local, unobvious from the code and necessary
  for future changes in that directory.
- A local security boundary changed and developers need a new precaution
  to avoid introducing a vulnerability.
- A major design decision fundamentally changes work in that directory,
  establishes a local convention and needs guidance beyond architecture docs.

Give an actionable rule, link to the details and keep the entire file under
50 lines. Skip standard practices, feature descriptions and API details.
When in doubt, leave it unchanged.

## Architecture Documentation (docs/architecture/)

Use `docs/architecture/[topic].md` for system-wide design changes, new
services, major technology decisions and cross-cutting concerns. Document
security patterns in `docs/architecture/security.md` even when no local
`AGENTS.md` change is warranted.

- Show the system diagram, components, responsibilities and communication.
- Explain data flow, technology choices, scaling and trade-offs, including
  alternatives considered.
- Include major dependency decisions and performance strategy changes.
  Skip routine upgrades, isolated module edits and local optimizations.

## API Documentation (docs/api/)

Update `docs/api/[endpoint-or-group].md` for new public endpoints and every
public contract change, including authentication and error behavior.
Skip private interfaces and implementations with unchanged contracts.

- Give method, path, purpose, authentication and required permissions.
- Specify request parameters, headers and body, response status codes,
  formats and errors. Include request and response examples.
- Show before and after for changed behavior. For breaking changes,
  include migration instructions and update the feature guide too.

## Setup/Installation Documentation (docs/setup.md)

Update `docs/setup.md` or the contribution section for new required
dependencies, changed environment variables, installation, configuration
or deployment steps. Skip development-only dependency, test library and
lint tool updates unless they change setup.

## Documentation Priority Matrix

Apply every relevant row. One change can affect several audiences.

| Change              | Primary documentation            | Also check                          |
| ------------------- | -------------------------------- | ----------------------------------- |
| New feature         | Feature                          | Public API                          |
| Public API change   | API                              | Feature if significant              |
| Breaking change     | Feature and affected API         | System-wide design                  |
| Architecture change | Architecture                     | Feature impact and rare local rules |
| Security pattern    | Architecture                     | Local rules and public API          |
| Dependency          | Setup if required                | Major technology decisions          |
| Performance         | Architecture if strategy changes | User-visible behavior               |
| Fix or refactor     | Usually none                     | Changed behavior                    |
