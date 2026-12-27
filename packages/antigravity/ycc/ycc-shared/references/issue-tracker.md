# Issue Tracker Sink — Shared Contract

## Contents

- Resolution
- Configuration keys
- Tracker gate
- Fingerprints
- Labels and priority
- Re-run rules
- Operations per tracker
- Private routing
- Failure handling

Single source of truth for how the finding skills (`hound`, `scout`, `warden`) find,
create, and update issues. They are read-only toward the repository: the tracker is
the only place they write. The workflow that produces findings lives in
[finding-hunt.md](finding-hunt.md).

## Resolution

Run the resolver once in Preflight and record every value it prints:

```bash
bash "${HOME}/.gemini/config/plugins/ycc/ycc-shared/scripts/resolve-issue-tracker.sh" ${TRACKER_FLAG}
```

`TRACKER_FLAG` is `--tracker=<name>` when the user passed it, else empty. First hit wins:

| Order | Signal                                                      | `TRACKER_SOURCE` |
| ----- | ----------------------------------------------------------- | ---------------- |
| 1     | `--tracker=` flag                                           | `flag`           |
| 2     | `tracker:` in the nearest in-repo `.plans-config`           | `config`         |
| 3     | `jira_project:` in `.plans-config` → `jira`                 | `jira-config`    |
| 4     | `linear_team:` in `.plans-config` → `linear`                | `linear-config`  |
| 5     | `tracker:` in `${XDG_CONFIG_HOME:-~/.config}/ycc/config`    | `global`         |
| 6     | artifact store explicitly set to `linear` (not the default) | `artifact-store` |
| 7     | forge of `origin` (`github`, `forgejo`, `gitea`, `gitlab`)  | `origin`         |
| 8     | nothing matched → `TRACKER=unknown`                         | `none`           |

Values: `linear`, `jira`, `github`, `forgejo`, `gitea`, `gitlab`. The resolver never
contacts a service. `TRACKER_FORGE` and `TRACKER_REPO_SLUG` always describe `origin`,
whatever the tracker, so issue bodies can link source files.

**Ambiguity** (class `clarify`). Ask once which tracker to use when:

- `TRACKER=unknown`, or
- `TRACKER_SOURCE=origin` and a Linear or Jira MCP is connected (its tools are in your
  tool list, loaded or deferred): the owner may track work there instead of in forge
  issues.

Offer the resolved tracker first. Tell the user that `tracker: <name>` in
`.plans-config` makes the choice stick; this skill never writes that file. Headless:
`unknown` stops with `Stopped: no issue tracker found. Rerun with --tracker=<name>.`;
the `origin` case keeps the resolved forge.

## Configuration keys

All optional, read from the nearest in-repo `.plans-config` (`key: value`):

| Key              | Meaning                                         |
| ---------------- | ----------------------------------------------- |
| `tracker`        | Pin the tracker (`linear`, `jira`, `github`, …) |
| `linear_team`    | Linear team key or name for new issues          |
| `linear_project` | Linear Project to add new issues to             |
| `jira_site`      | Jira Cloud site, e.g. `acme.atlassian.net`      |
| `jira_project`   | Jira project key, e.g. `ENG`                    |

`linear_workspace` and `linear_label` come from the artifact store as well; see
[artifact-store.md](artifact-store.md) > Store resolution.

## Tracker gate

Before any tracker call, confirm the tracker is reachable. Read tool schemas before the
first call to an MCP tool.

| Tracker             | Preferred                     | Fallback                | Gate failure message                                          |
| ------------------- | ----------------------------- | ----------------------- | ------------------------------------------------------------- |
| `linear`            | Linear MCP                    | none                    | `Needs an authorized Linear MCP. Connect Linear, then rerun.` |
| `jira`              | Atlassian/Jira MCP            | `acli jira workitem …`  | `Needs a Jira MCP or an authenticated acli. Connect one.`     |
| `github`            | GitHub MCP (`mcp__github__*`) | `gh` (`gh auth status`) | `Needs the GitHub MCP or an authenticated gh.`                |
| `forgejo` / `gitea` | `tea` (`forge_auth_ok`)       | none                    | `Needs an authenticated tea (tea login add).`                 |
| `gitlab`            | `glab` (`glab auth status`)   | none                    | `Needs an authenticated glab (glab auth login).`              |

A failed gate does not end the run: the hunt still runs and the skill prints the report
with `Not filed: <reason>`. `--dry-run` runs the same gate and the same read lookups,
so the plan can show create versus update; it only skips the writes.

Linear: when `TRACKER_LINEAR_WORKSPACE` is set, confirm the connected workspace
matches; on a mismatch ask (class `clarify`). Resolve the team from
`TRACKER_LINEAR_TEAM`, else ask (headless: stop and print the teams).
Jira: resolve the site from `TRACKER_JIRA_SITE` (MCP: the accessible-resources tool)
and the project from `TRACKER_JIRA_PROJECT`, else ask (headless: stop).

## Fingerprints

Every finding gets a durable id from the shared helper. Never hand-write one:

```bash
"${HOME}/.gemini/config/plugins/ycc/ycc-shared/scripts/finding-fingerprint.sh" <lens> <rule> <path> [anchor]
```

The output looks like `hound-3f2a9c1b7e4d`. Its inputs must be stable across runs:

- `rule`: exactly one name from the lens reference's closed rule list for the
  category, or `<category>-other` when none fits. Never coin a rule name.
- `path`: the root-cause file, repository-relative. Use `-` for repository-wide
  findings (a missing `SECURITY.md`, no CI scanning, an unpinned runtime).
- `anchor`: a stable locator such as a function, route, setting, or package name,
  never a line number. For a repository-wide finding (`path` is `-`), the anchor is
  the rule name itself. When two findings would share rule, path, and anchor,
  extend each anchor with the specific variable or call (`average_balance#len`).

Each issue body ends with one plain-text marker line, outside code blocks:

```text
ycc-finding: hound-3f2a9c1b7e4d
```

Plain text survives Linear and Jira markdown conversion; HTML comments do not. Search
by the 12-hex part: trackers tokenize on hyphens.

## Labels and priority

- **Provenance label**: `ycc-hound`, `ycc-scout`, or `ycc-warden` on every issue. It is
  the one label the skill may create when it is missing (Linear: on the team; GitHub:
  `gh label create --force`; GitLab: `glab label create`; Forgejo/Gitea: create it in
  the UI and skip labels when absent). Create it only when at least one planned write
  is an issue; advisories take no labels.
- **Type label**: `bug` (hound), `enhancement` (scout), `security` (warden), or the
  repository's equivalents (`type:bug`, `type:feature`, `type:security`, …). Use one
  only when it already exists; never invent taxonomy. When several exist (`bug` and
  `type:bug`), use the one `.github/labels.md` documents, else the one most used on
  existing issues.
- **Linear label**: also apply `TRACKER_LINEAR_LABEL` when set.

| Severity   | Linear priority | Jira priority | Forge label (only if it exists) |
| ---------- | --------------- | ------------- | ------------------------------- |
| `critical` | 1 Urgent        | Highest       | `priority:critical` / `P0`      |
| `high`     | 2 High          | High          | `priority:high` / `P1`          |
| `medium`   | 3 Medium        | Medium        | `priority:medium` / `P2`        |
| `low`      | 4 Low           | Low           | `priority:low` / `P3`           |

## Re-run rules

Before planning writes, list every issue carrying the provenance label, in **all**
states (open, closed, cancelled, done), **paging through every result**, and map each
to its `ycc-finding:` marker. Then search each finding's hex part as text (the Search
row below) to catch issues whose label someone removed; search only findings the
label list did not match. Search APIs are rate-limited (GitHub: 30 a minute): on a
`403` or `429`, wait for the reset (`gh api rate_limit`) and retry. A failed search is
never read as "no match". Then classify each finding:

| Match                                                      | Action                                                                                     |
| ---------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| none                                                       | **create**                                                                                 |
| open, evidence unchanged                                   | **unchanged**: no write                                                                    |
| open, evidence changed                                     | **update**: replace the body's evidence section and add a `Still present @ <sha>` comment  |
| closed as completed / done                                 | **regressed?**: if the finding is still present, create a new issue that links the old one |
| closed as not planned / cancelled, or with no close reason | **declined**: never recreate; list it in the summary                                       |
| a security advisory (any state)                            | **unchanged**: advisories are edited by people only                                        |

Trackers that record no close reason (Gitea, Forgejo, GitLab) — or any closed issue
with no close reason — are treated as **declined**, so a declined finding is never
re-filed.

"Evidence changed" means the locations, severity, or reproduction differ from the
stored body. People own title, assignee, priority, state, and labels after creation;
updates never touch them. Never close, reopen, or delete an issue. An open issue whose
finding is gone is listed as `possibly fixed` in the summary, not edited.

## Operations per tracker

Use MCP tools when connected and the CLI otherwise. Security advisories have no MCP
tool: warden always uses `gh api` for them. Pass bodies through a file or a
quoted heredoc, never through an interpolated shell string.

| Operation | Linear MCP                                   | Jira (MCP / `acli`)                                                                                           | GitHub (MCP / `gh`)                                                                                                                              | Forgejo/Gitea (`tea`)                                                                                                                             | GitLab (`glab`)                                                       |
| --------- | -------------------------------------------- | ------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------- |
| List      | list issues by label, all states, every page | JQL `project = KEY AND labels = ycc-<lens>` / `acli jira workitem search --jql … --json --paginate`           | `gh api --paginate "repos/<owner>/<repo>/issues?labels=ycc-<lens>&state=all&per_page=100"` (skip items with `pull_request`; read `state_reason`) | `tea issues list --labels ycc-<lens> --state all --fields index,state,title,body --output json --page <n>` (increment `--page` from 1 until `[]`) | `glab issue list --label ycc-<lens> --all --per-page 100` (all pages) |
| Search    | search issues by `<hex>` text query          | JQL `project = KEY AND text ~ "<hex>"`                                                                        | `gh api "search/issues?q=repo:<owner>/<repo>+<hex>+in:body"`                                                                                     | `tea issues list --keyword <hex> --state all --fields index,state,title,body --output json --page <n>` (increment `--page` from 1 until `[]`)     | `glab issue list --search <hex> --all`                                |
| Create    | create issue                                 | create tool / `acli jira workitem create --project KEY --type Bug --summary … --description-file … --label …` | `issue_write` / `gh issue create --title --body-file --label`                                                                                    | `tea issues create --title --description`                                                                                                         | `glab issue create --title --description --label`                     |
| Update    | update issue description by id               | edit tool / `acli jira workitem edit --key … --description-file … --yes`                                      | `issue_write` (update) / `gh issue edit <n> --body-file`                                                                                         | `tea issues edit <n> --description`                                                                                                               | `glab issue update <n> --description`                                 |
| Comment   | post comment on issue                        | comment tool / `acli jira workitem comment create --key … --body-file …`                                      | `add_issue_comment` / `gh issue comment <n> --body-file`                                                                                         | `tea comment <n>`                                                                                                                                 | `glab issue note <n> --message`                                       |

Jira issue types: hound uses `Bug`, scout uses `Story` (or `Task` when the project has no
Story type), warden uses `Bug` with the security label. Check the project's types
before the first create. Linear: create on `TRACKER_LINEAR_TEAM`, in
`TRACKER_LINEAR_PROJECT` when set, applying the provenance label on create and adding it
without replacing existing labels on update (per the connected tool's schema). Forgejo/Gitea: `tea`'s `--limit` sets page size and
servers cap it, so step `--page` from `1` until `[]` and request `body` explicitly via
`--fields index,state,title,body --output json` (default fields omit `body`).

## Private routing

Only `warden` uses this section; its disclosure rules live in
`~/.gemini/config/plugins/ycc/skills/warden/references/disclosure.md`. The sink contract here
is only that a finding marked `private` must never reach a public issue.

## Failure handling

Class `failure-recovery`: when a write fails, stop new writes. Report what was filed
(with links), the failed call and its error, and the rerun command. Fingerprints make
the rerun safe: completed issues match and are not filed twice.
