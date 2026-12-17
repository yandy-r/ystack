# Enhancement issue body template

Title: an outcome, such as `Add pagination to GET /orders` or
`Upgrade React from 17 to 19`. No `[scout]` prefix; the label marks provenance. Fill
every `{…}`; drop a section only when it has nothing to say.

```text
## Summary

{One or two sentences: what to add or change, and who benefits.}

## Why

{The value, and the evidence from the repository: the docs promise, TODO, sibling
feature, or version data. Link `{path}:{line}` locations.}

## Proposal

{The suggested shape of the change. For updates: current version, target version, and
the breaking changes that matter here.}

## Acceptance criteria

- [ ] {observable outcome}
- [ ] {tests or docs that prove it}

>>> Agent notes

- Kind: {extra.kind} · Effort: {extra.effort} · Priority: {severity} · Confidence: {confidence}
- Category: {category} · Rule: {rule}
- Found at commit `{COMMIT}` on `{branch}` by /skill:scout
- Files to read first: {paths}
- Risks and open questions: {…}

>>>

ycc-finding: {fingerprint}
```

The `>>>` collapsible syntax is Linear's. For GitHub, Forgejo, and GitLab use
`<details><summary>Agent notes</summary>` … `</details>`; for Jira, a plain
`Agent notes` heading. The `ycc-finding:` line always stays last and outside any
collapsible block.
