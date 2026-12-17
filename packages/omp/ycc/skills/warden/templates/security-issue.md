# Security issue body template

Title: the weakness and where, such as `SQL injection in order search` or
`GitHub Actions workflow runs untrusted PR code with secrets`. No `[warden]` prefix;
the label marks provenance. For a **sanitized** public issue (disclosure.md > Routes),
omit the "Attack path" section and keep "Evidence" to locations only.

```text
## Summary

{One or two sentences: the weakness, what an attacker could do, and who is affected.}

## Where

- `{path}:{line}` in `{anchor}`
- {more locations for the same root cause}

## Attack path

{In words: entry point, what the attacker controls, how it reaches the sink, and the
impact. No working exploit or payload.}

## Evidence

{Why this is real: the code path, missing check, audit tool output (advisory ids),
and why existing protections do not apply. Secrets redacted.}

## Fix

{The recommended remediation, with the safe API or setting to use. For a leaked
secret: rotate it first, then remove it and purge it from history.}

## References

- {CWE-xxx: name}
- {GHSA / CVE ids, OWASP cheat sheet links}

>>> Agent notes

- Severity: {severity} · Confidence: {confidence} · CWE: {extra.cwe} · Exploitability: {extra.exploitability}
- Category: {category} · Rule: {rule} · Route: {route}
- Found at commit `{COMMIT}` on `{branch}` by /skill:warden
- Files to read first: {paths}
- Validation: {test that proves the fix, e.g. a negative test with hostile input}

>>>

ycc-finding: {fingerprint}
```

The `>>>` collapsible syntax is Linear's. For GitHub, Forgejo, GitLab, and advisories
use `<details><summary>Agent notes</summary>` … `</details>`; for Jira, a plain
`Agent notes` heading. The `ycc-finding:` line always stays last and outside any
collapsible block.
