# Disclosure Routing

## Contents

- Visibility check
- Routes
- Draft security advisories (GitHub)
- Report-only findings
- Re-runs

Where warden may file each finding. The goal: a public repository never gets a
public issue that tells attackers how to exploit an unfixed `critical` or `high`
vulnerability.

## Visibility check

Linear and Jira are private trackers: every finding becomes an issue there
(`issue`). For forge trackers, find the repository's visibility once in Phase 0:

| Forge           | Command                                                                    | Private when            |
| --------------- | -------------------------------------------------------------------------- | ----------------------- |
| GitHub          | `gh repo view <slug> --json visibility -q .visibility` (or the GitHub MCP) | `PRIVATE` or `INTERNAL` |
| GitLab          | `glab repo view <slug> -F json` → `visibility`                             | `private` or `internal` |
| Forgejo / Gitea | `tea api repos/<owner>/<repo>` → `private` (when `tea api` exists)         | `true`                  |

When the check fails or is unavailable, treat the repository as **public**.

## Routes

| Tracker / visibility     | `critical`, `high` (`extra.private`)                 | `medium`, `low`     |
| ------------------------ | ---------------------------------------------------- | ------------------- |
| Linear, Jira             | `issue`                                              | `issue`             |
| Private forge repository | `issue`                                              | `issue`             |
| Public GitHub            | `advisory` (draft repository security advisory)      | `issue` (sanitized) |
| Public GitLab            | `private-issue` (`glab issue create --confidential`) | `issue` (sanitized) |
| Public Forgejo / Gitea   | `report-only`                                        | `issue` (sanitized) |

`--public-ok` turns every route on a public forge into `issue`. Say so in the plan.

A **sanitized** public issue states the weakness, its location, and the fix. It
leaves out attack steps and anything that helps exploitation (inputs, payload shapes,
bypass details). Its Agent notes carry the CWE and the fix guidance only.

## Draft security advisories (GitHub)

Creating a draft advisory needs admin or security-manager rights on the repository.
Create one per finding:

```bash
gh api -X POST "repos/<owner>/<repo>/security-advisories" --input "$WORKDIR/advisory-<n>.json"
```

Write the JSON with the file tool, never with shell interpolation:

```json
{
  "summary": "<title>",
  "description": "<issue body from the template, including the ycc-finding line>",
  "severity": "high",
  "cwe_ids": ["CWE-89"],
  "vulnerabilities": [
    {
      "package": {
        "ecosystem": "<npm|pip|go|rust|maven|nuget|composer|rubygems|actions|other>",
        "name": "<package or repository name>"
      },
      "vulnerable_version_range": null,
      "patched_versions": null,
      "vulnerable_functions": ["<anchor>"]
    }
  ]
}
```

Use the repository's package ecosystem and published name when it is a library, else
`other` with the repository name. Set `vulnerable_version_range` to `<= <latest
release>` when the project publishes versions, else leave it `null`. Record the returned `html_url` and `ghsa_id`.

On `403` or `404` (no rights, or the feature is unavailable), do not fall back to a
public issue. Mark the finding `report-only` and tell the user to file it privately:
enable private vulnerability reporting, or create the advisory in the Security tab.

## Report-only findings

The finding stays in the final report, in full, and goes nowhere else. The summary
lists them first under **Not filed: private** with the reason and the manual route
(the Security tab, a maintainer, or `--public-ok`).

## Re-runs

Look up existing advisories as well as issues: `gh api --paginate
"repos/<owner>/<repo>/security-advisories?per_page=100"` (all states), and match the
`ycc-finding:` marker in `description`. A matching advisory is `unchanged`: people own
advisories after creation, so warden never edits them.

Listing unpublished advisories needs the same admin or security-manager rights as
creating them. When the list call fails (`403`, `404`), warden cannot tell whether an
advisory already exists, so every `advisory` route becomes `report-only` for this run.
Never create an advisory without a successful lookup first.
