# `ycc:init --artifact-store=linear` live verification (YAN-1690)

Live check of the artifact-store step that YAN-1157 (#490) added to `ycc:init`. Before this check,
only unit tests and a smoke test of the helper covered it. Every run below took place on 2026-12-16
in throwaway repos, against the real Linear workspace.

Result: the artifact-store step works in Claude Code and Codex. Claude Code needed an extra allow
rule before `/ycc:init` would start at all (YAN-3566), and Codex leaves the helper command out of its
dry-run report (YAN-3567).

## Environment

| Item        | Value                                                                                             |
| ----------- | ------------------------------------------------------------------------------------------------- |
| Claude Code | 2.1.346, `ycc@ycc` 6.6.0 loaded in place from `main` at `ef35ac5c`; Linear through its MCP server |
| Codex       | codex-cli 0.174.0, installed `ycc@ycc` 6.5.0; Linear through the `codex_apps` connector           |
| Repos       | Small Python project with one commit and a local bare `origin`; a separate repo per runtime       |
| Linear      | One workspace with two teams, and no `ARTIFACT_LINEAR_*` hint unless stated                       |
| Permissions | Claude ran in `acceptEdits` mode with Linear write tools denied; Codex ran with `workspace-write` |

Interactive runs used a terminal session. Headless runs used `claude -p` and `codex exec`.

## Results

### 1. `--artifact-store=linear`: pass in both runtimes

Both runs also passed `--no-release-model` to skip the unrelated release-model offer.

| Check                                      | Claude Code                                   | Codex                                         |
| ------------------------------------------ | --------------------------------------------- | --------------------------------------------- |
| Gathers the workspace and teams by MCP     | Yes. Asked which of the two teams to use      | Yes. Asked which of the two teams to use      |
| Commit holds only the pointer files        | `.plans-config` and `.gitignore`              | `.plans-config` and `.gitignore`              |
| Commit message                             | `chore(ycc): configure Linear artifact store` | `chore(ycc): configure Linear artifact store` |
| Pushes nothing                             | `origin/main` unchanged                       | `origin/main` unchanged                       |
| `## Planning artifacts` in `AGENTS.md`     | Yes, with the template text                   | Yes, but with the sentence reworded           |
| `AGENTS.md` and `CLAUDE.md` left untracked | Yes                                           | Yes                                           |

Both pointers hold `store: linear`, the workspace, the chosen team and `repo:<repo-name>` as the label.

### 2. `--artifact-store=linear --dry-run`: writes nothing, with a gap in Codex

| Run                                        | Files and commits | Planned `.plans-config` | Helper command in the report                        |
| ------------------------------------------ | ----------------- | ----------------------- | --------------------------------------------------- |
| Claude Code, before setup                  | Unchanged         | Shown                   | Short form, without the workspace, team or label    |
| Codex, before setup                        | Unchanged         | Shown                   | Missing                                             |
| Codex headless, `ARTIFACT_LINEAR_TEAM` set | Unchanged         | Shown                   | Missing                                             |
| Claude Code headless, after setup          | Unchanged         | Shown                   | Not needed: "skip (linear pointer already tracked)" |

Every run before setup called `artifact-store-pointer.sh` with the full arguments plus `--dry-run`.
The team hint replaced the team question in the third run.

### 3. Headless without the flag: step skipped

| Runtime     | Command                  | Result                                                                           |
| ----------- | ------------------------ | -------------------------------------------------------------------------------- |
| Claude Code | `claude -p "/ycc:init"`  | Reported the artifact store as skipped. Fell back to a dry run and wrote nothing |
| Codex       | `codex exec '$ycc:init'` | Stopped to ask for profile confirmation and wrote nothing                        |

Neither run made a pointer or a commit. Both stopped at the profile confirmation, which comes before
the artifact-store step, so these runs show no setup without the flag but did not reach that step.

## Gaps and follow-ups

- YAN-3566: the skill's `Bash(…/scripts/*.sh:*)` rule does not match in Claude Code, so the injected
  `profile-project.sh` call is refused and `/ycc:init` aborts. The Claude runs above added an allow
  rule for the helper directory on the command line. 19 other skills use the same form.
- YAN-3567: the Codex dry-run report omits the helper command.
- Codex ran the installed 6.5.0 bundle, not 6.6.0.
- OMP and the other runtimes were not run. The issue asked for Claude Code and one more runtime.

No run created a Linear Document, issue or label.
