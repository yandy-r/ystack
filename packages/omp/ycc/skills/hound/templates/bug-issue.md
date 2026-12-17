# Bug issue body template

Title: `<short statement of the wrong behavior>` (no `[hound]` prefix; the label marks
provenance). Fill every `{…}`; drop a section only when it has nothing to say.

```text
## What goes wrong

{One or two sentences: the wrong behavior and who or what it affects.}

## Where

- `{path}:{line}` in `{anchor}`
- {more locations for the same root cause}

## How to trigger it

{Concrete input or state, from the entry point to the faulty code. Steps a person can
follow.}

## Expected vs actual

- Expected: {…}
- Actual: {…}

## Evidence

{Why this is a real bug: the code path, quoted lines (short), related tests, past fixes.}

## Suggested fix

{The smallest change that fixes the root cause. A test that would catch it.}

>>> Agent notes

- Severity: {severity} · Confidence: {confidence} · Category: {category} · Rule: {rule}
- Found at commit `{COMMIT}` on `{branch}` by /skill:hound
- Files to read first: {paths}
- Validation: {test or command that proves the fix}

>>>

ycc-finding: {fingerprint}
```

The `>>>` collapsible syntax is Linear's. For GitHub, Forgejo, and GitLab use
`<details><summary>Agent notes</summary>` … `</details>`; for Jira, a plain
`Agent notes` heading. The `ycc-finding:` line always stays last and outside any
collapsible block.
