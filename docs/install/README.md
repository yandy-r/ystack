# Install Guides

Each runtime guide covers its install routes, package IDs and runtime
requirements. This page covers the shared `install.sh` interface. The package
model lives in [`ycc/settings/packages.json`](../../ycc/settings/packages.json).
See [ADR 0001](../internal/adr/0001-package-model-and-versioning.md) for the
package model and versioning decisions.

## Runtime Guides

| Runtime     | Guide                              | Route                                                                                                            |
| ----------- | ---------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| Claude      | [`claude.md`](claude.md)           | `claude plugin install` of `ycc@ycc`, `ycc-mcp@ycc`, `ycc-hooks@ycc` or the `ycc-all@ycc` bundle                 |
| Codex       | [`codex.md`](codex.md)             | `codex plugin add` of `ycc@ycc` (`ycc-mcp@ycc` opt-in), with custom agents, settings and rules from `install.sh` |
| Cursor      | [`cursor.md`](cursor.md)           | `agent plugin marketplace add`, then pick the packages in `/plugins`                                             |
| OMP         | [`omp.md`](omp.md)                 | `omp plugin install` of `ycc@ycc`, `ycc-rules@ycc` (`ycc-mcp@ycc` opt-in)                                        |
| opencode    | [`opencode.md`](opencode.md)       | npm plugin `@yandy-r/ycc-opencode`, registered in the `plugins` array                                            |
| agents      | [`agents.md`](agents.md)           | File copy of skills into `~/.agents/skills` for Zed and other tools                                              |
| Antigravity | [`antigravity.md`](antigravity.md) | `agy plugin install` from a checkout, with an installer-owned copy when `agy` is unavailable                     |
| Muse Code   | [`muse.md`](muse.md)               | `muse plugins install` from installer-owned copies in `~/.local/share/ycc/muse`                                  |

## Installer Model

Run `install.sh` from the repository root, or `ycc` once it is on `PATH`. Every
invocation starts with a command: `install`, `sync`, `remove`, `list`, `cli`, or
`completion`. A bare `./install.sh --target ...` is rejected. `install` is the
first-time setup (the `base` step plus the opt-in `--settings`, `--rules`,
`--mcp` and `--hooks` flags, or `--only`). After that, `sync` is the
recommended entry point:

```bash
./install.sh sync --target <claude|cursor|codex|opencode|agents|omp|antigravity|muse|all> --intent <intents>
```

You say **what** you want synced. Each target maps the intent onto the steps it
supports and reports anything it cannot do instead of silently substituting.

```bash
./install.sh sync --target claude --intent base,mcp,hooks
./install.sh sync --target all --intent settings,rules --global
./install.sh sync --target cursor --intent base,rules,mcp
./install.sh remove --target claude --only mcp
```

### Base Install, `--all` And Per-Target MCP

`install --target <t>` installs only the base ycc package: skills, agents,
commands and (where a package carries them) rules. MCP servers and hooks are
opt-in, so a runtime with its own native connectors (Claude's Linear or Stripe
connectors, for example) never gets a second copy of those servers:

```bash
./install.sh install --target all                                  # base only, every target
./install.sh install --target all --all                            # base + MCP + hooks (the old full install)
./install.sh install --target claude,opencode --mcp=opencode       # MCP servers on opencode only
./install.sh install --target claude,codex --mcp=codex --hooks=claude
```

`--all` runs the `mcp` and `hooks` steps on every selected target; `--settings`
and `--rules` stay separate flags. `--mcp=<targets>` and `--hooks=<targets>`
narrow those steps to the named targets, which must also be in `--target`. On
`sync` and `remove`, name the components with `--intent mcp` / `--intent hooks`
per target instead.

Each opt-in is recorded in `~/.config/ycc/install-optins.json`, so a later
base-only `install` or `sync --intent base` keeps it, and `remove --intent mcp`
drops it. A `--package` install that includes `ycc-mcp` (or the opencode package)
counts as an opt-in. OMP and Muse `--project` opt-ins are recorded apart from
the user-scope one, so a project run never retires or drops the user's MCP.

**Migrating an older full install.** Older installers bundled `ycc-mcp` into
the base step on Codex, OMP, Antigravity and Muse, and the opencode package
always registered its MCP servers. On the next base-only run:

- Codex, OMP, Antigravity, Muse: when ycc owns an installed `ycc-mcp` and you
  never opted in, the installer prints a `DEPRECATED` warning and removes that
  `ycc-mcp` (only the copy ycc installed; edited or foreign copies stay). To
  keep it, run `install --target <t> --mcp` once.
- opencode: the package registers its MCP servers only when its `plugins` entry
  sets `"options": {"mcp": true}`. An entry an older installer wrote has no such
  option, so the servers go away on the next opencode start (plugin reload);
  `install` says so once. `install --target opencode --mcp` writes the option.
- Claude and Cursor never bundled MCP into base, so nothing changes there.
  Remove an unwanted Claude `ycc-mcp@ycc` with
  `./install.sh remove --target claude --intent mcp --global`.

Two install routes exist, depending on the target:

- **Native packages: claude, codex, cursor, omp, opencode.** `install` and
  `sync` install ycc only through the runtime's own plugin mechanism. Claude
  gets `ycc@ycc`, `ycc-mcp@ycc` and `ycc-hooks@ycc` from the `ycc` marketplace
  in this repository (`ycc-mcp@ycc` and `ycc-hooks@ycc` opt-in). Codex gets `ycc@ycc`, and `ycc-mcp@ycc` with `--mcp`. Cursor gets the
  marketplace registration plus a `/plugins` hint, because its CLI cannot
  install plugins non-interactively. OMP gets `ycc@ycc` and `ycc-rules@ycc`,
  and `ycc-mcp@ycc` with `--mcp`. opencode gets one `plugins` entry for the npm plugin
  `@yandy-r/ycc-opencode`: a `file://` path to this checkout's package in
  `--mode local`, the pinned published release in `--mode repo` (see
  [opencode.md](opencode.md)). The installer still delivers what no plugin can
  carry: settings, rules and instructions, the Claude statusline, Codex custom
  agents, the Claude mods, and opencode's opt-in third-party plugin catalog.
- **File copy: agents.** The cross-tool `agents` target has no native route.
  The installer copies its skills into `~/.agents/skills`, and the selection
  flags `--skills` and `--with-deps` apply to it only.

Claude `mcp` and `hooks`, and `settings` on Claude, Codex and opencode default
to project scope. Cursor and OMP settings, Codex MCP and the opencode package
entry are global only. See [Project Vs Global Scope](#project-vs-global-scope).
To undo any of it, see [Removing Installed Config](#removing-installed-config).

### Upgrading From A Pre-Native Install

Releases before v6.3.0 installed Claude, Codex, Cursor, OMP and opencode through
copied files, merged MCP and hook config, and links. Through v6.6.x, the
installer retired that legacy state automatically. From v6.7.0 it no longer
does: `install`, `sync` and `remove` touch only the native packages and the
config they manage today.

If a machine still carries a pre-native install, run one `sync` from a v6.6.x
checkout first, then return to `main`:

```bash
git checkout v6.6.0
./install.sh sync --target <targets> --intent base,mcp,hooks --global
```

Include `mcp` and `hooks` with `--global`. The v6.6.x cleanup retires the
Claude settings hook and MCP servers only once `ycc-hooks@ycc` and
`ycc-mcp@ycc` are enabled at user scope, and the Codex `[mcp_servers.*]`
tables only once `ycc-mcp@ycc` is installed. A base-only run leaves those
entries behind. That run retires only what it can prove ycc wrote and keeps
edited or foreign entries; remove anything it reports as kept by hand.
Alternatively, remove all the leftovers by hand:

| Target   | Legacy leftovers to remove                                                                                                                                                                                                                                                                                                                                                     |
| -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| claude   | ycc copies in `~/.claude/skills`, `~/.claude/agents` and `~/.claude/commands`; the `WorktreeCreate` entry running `bash ~/.claude/hooks/worktree-create.sh` in `~/.claude/settings.json` and the `~/.claude/hooks` link; ycc MCP servers in `~/.claude.json`; `local-ycc-plugins` and `ycc@local-ycc-plugins` entries in `~/.claude.json` and `~/.claude/settings.local.json`. |
| codex    | The `ycc@local-ycc-plugins` table and ycc `[mcp_servers.*]` tables in `~/.codex/config.toml`, the `~/.codex/plugins/ycc` and `~/.agents/plugins/ycc` links, `~/.codex/plugins/cache/local-ycc-plugins/`, the `ycc` entry in `~/.agents/plugins/marketplace.json`, ycc copies in `~/.codex/skills`, and a `~/.codex/CLAUDE.md` link to this checkout.                           |
| cursor   | ycc copies in `~/.cursor/{skills,agents,rules,commands}`, the ycc `sessionStart` entry in `~/.cursor/hooks.json` and its script, ycc servers in `~/.cursor/mcp.json`, and `~/.cursor/CLAUDE.md` / `AGENTS.md` links to this checkout.                                                                                                                                          |
| omp      | An `omp plugin link` of a ycc package from this checkout, and a `ycc` marketplace registered at the checkout root. The native install refuses both until they are gone; see [omp.md](omp.md#legacy-installs).                                                                                                                                                                  |
| opencode | ycc copies in `~/.config/opencode/{skills,agents,commands,shared,ycc-sensitive-guard}`, the `./ycc-sensitive-guard` `plugins` item and ycc `mcp.servers` entries in `~/.config/opencode/opencode.json`.                                                                                                                                                                        |

A leftover Claude settings hook and the `ycc-hooks@ycc` plugin hook for the same
event both run, and a leftover MCP server with the same name as a package's
server wins over it, so remove those first.

### `ycc` Command On PATH

Project-scoped runs happen from inside the other project, where `./install.sh`
does not exist. Link the installer onto `PATH` once:

```bash
./install.sh cli                 # symlink install.sh as `ycc`
ycc completion --install         # shell completion for $SHELL
cd ~/code/other-project && ycc sync --target claude --intent mcp
```

- `cli` links into the first of `$XDG_BIN_HOME`, `~/.local/bin`, `~/bin` already
  on `PATH` (else `~/.local/bin`, with a warning); `--dir <dir>` overrides.
- `ycc` is the installer itself, reached through a symlink, so it always runs
  this checkout's HEAD. `--project` targets the git root of your current directory.
- `completion --shell bash|zsh|fish` prints the script (default: `$SHELL`);
  `--install` symlinks it into the shell's per-user completion directory:

| Shell | Destination                                                                                     |
| ----- | ----------------------------------------------------------------------------------------------- |
| bash  | `${BASH_COMPLETION_USER_DIR:-${XDG_DATA_HOME:-~/.local/share}/bash-completion}/completions/ycc` |
| zsh   | `${XDG_DATA_HOME:-~/.local/share}/zsh/site-functions/_ycc` (must be in `fpath`)                 |
| fish  | `${XDG_CONFIG_HOME:-~/.config}/fish/completions/ycc.fish`                                       |

Both `cli` and `completion --install` refuse to replace an existing file or a
symlink pointing elsewhere unless you pass `--force`. Without bash-completion or
the zsh `fpath` entry, source the script instead: `eval "$(ycc completion --shell bash)"`
or `source <(ycc completion --shell zsh)`.

### Intents

| Intent     | Meaning                                                                                                                                                                                                                                             |
| ---------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `base`     | Install the target's ycc package or bundle. claude/codex: the `ycc` plugin from the `ycc` marketplace. cursor: register the marketplace. omp/opencode: the native packages. agents: the copy.                                                       |
| `skills`   | claude, codex, cursor, opencode: part of the `ycc` package (maps to `base`). agents: the whole `~/.agents/skills` target.                                                                                                                           |
| `agents`   | claude, cursor, opencode: part of the `ycc` package (maps to `base`). codex: custom agents in `~/.codex/agents` (no native carrier).                                                                                                                |
| `commands` | claude, cursor, opencode: part of the `ycc` package (maps to `base`; opencode names them `/ycc:<skill>`).                                                                                                                                           |
| `settings` | Merge repo-managed config keys (models, effort levels, statusline, ...). Project scope by default on Claude, Codex and opencode; `--global` for user config. Cursor and OMP: `--global` only.                                                       |
| `rules`    | Link the global instructions file each runtime reads (Claude `CLAUDE.md`, Codex `default.rules` + `AGENTS.md`, opencode/OMP `AGENTS.md`). Cursor: the `ycc-rules` package (maps to `base`).                                                         |
| `mcp`      | Opt-in. claude: `claude plugin install ycc-mcp@ycc`. codex: `codex plugin add ycc-mcp@ycc` (user scope). cursor: the `ycc-mcp` package (maps to `base`). opencode: `options.mcp` on the package entry. omp/antigravity/muse: the `ycc-mcp` package. |
| `hooks`    | claude: `claude plugin install ycc-hooks@ycc` (Claude Code 2.1.300 or later). cursor: the `ycc-hooks` package (maps to `base`). Others: no-op.                                                                                                      |
| `plugins`  | Merge plugin enablement and marketplace entries. Global-only (pass `--global`), except opencode catalog plugins. Add `base` for CLI-side registration too. OMP: maps to `base`.                                                                     |
| `mods`     | Install the Claude Code mods under `ycc/mods` (claude only).                                                                                                                                                                                        |

Per-target mapping (intents a target cannot execute are skipped with a notice):

| Intent     | claude     | cursor     | codex      | opencode   | agents   | omp           | antigravity | muse    |
| ---------- | ---------- | ---------- | ---------- | ---------- | -------- | ------------- | ----------- | ------- |
| `base`     | `base`     | `base`     | `base`     | `base`     | `base`   | `base,dedupe` | `base`      | `base`  |
| `skills`   | `base`     | `base`     | `base`     | `base`     | `skills` | no-op         | `base`      | `base`  |
| `agents`   | `base`     | `base`     | `agents`   | `base`     | no-op    | no-op         | `base`      | `base`  |
| `commands` | `base`     | `base`     | no-op      | `base`     | no-op    | no-op         | `base`      | `base`  |
| `settings` | `settings` | `settings` | `settings` | `settings` | no-op    | `settings`    | no-op       | no-op   |
| `rules`    | `rules`    | `base`     | `rules`    | `rules`    | no-op    | `rules`       | `rules`     | `rules` |
| `mcp`      | `mcp`      | `base`     | `mcp`      | `mcp`      | no-op    | `mcp`         | `mcp`       | `mcp`   |
| `hooks`    | `hooks`    | `base`     | no-op      | no-op      | no-op    | no-op         | no-op       | no-op   |
| `plugins`  | `settings` | no-op      | `settings` | `settings` | no-op    | `base,dedupe` | `base`      | `base`  |
| `mods`     | `mods`     | no-op      | no-op      | no-op      | no-op    | no-op         | no-op       | no-op   |

`sync` is exclusive: it never implicitly runs `base`. On Claude, `skills`,
`agents` and `commands` run `base`, because those components ship only inside
the `ycc` plugin. opencode maps `skills`, `agents` and `commands` to `base`
the same way, because they ship only inside `@yandy-r/ycc-opencode`; on
`remove` those three intents print one notice and remove nothing (`remove
--intent base` takes back the package entry). opencode's `mcp` sets
`options.mcp` on that entry, and `remove --intent mcp` drops it. On omp,
antigravity and muse, `mcp` installs or removes only the `ycc-mcp` package. On Cursor, every package intent
runs the one marketplace step, and the `/plugins` hint names the packages the
requested intents need (`ycc`, `ycc-rules`, `ycc-mcp`, `ycc-hooks`).

Global instructions are linked as `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`, or
`~/.config/opencode/AGENTS.md`, not both filenames. Cursor rules ship as the
`ycc-rules` package. See each target page for official loading references.
Install and sync keep older rule links; `remove` unlinks only links to this
checkout.

### Standalone Slices (agents, Codex agents)

The `skills` step of the `agents` target installs entries one by one into
`~/.agents/skills`, with no plugin or marketplace registration. Codex custom
agents use the same mechanism, because Codex plugins cannot carry them:

| Target | Destinations                                                            |
| ------ | ----------------------------------------------------------------------- |
| agents | `~/.agents/skills/<name>` (+ `~/.agents/ycc-shared/`)                   |
| codex  | `~/.codex/agents/<name>.toml` (custom agents only; always the full set) |

- Codex agents are copied with plugin-root paths re-pointed at the new location
  and `ycc:` prefixes dropped, so each works without the plugin. The agents
  target's skills are already generated for `~/.agents` and are copied as-is.
- What ycc installed is recorded in `~/.config/ycc/installed-units.json`. An
  existing entry is replaced only when ycc installed it or it is identical;
  your own skills or agents with the same name need `--force`. Entries the
  bundle no longer ships are pruned on the next sync.
- `--only` / `--intent` skip a slice a target has no home for (for example
  `commands` on codex), so `--target all --only agents` just works. With
  `--target all`, `--only` also skips any other step a target lacks (for
  example `--only mcp` on the agents target); a step no target has is an error.

### Selecting Skills

`--skills` (comma-separated) narrows the `agents` target's `skills` step to the
named skills, and `--with-deps` adds their dependencies. They apply to the
**agents target only**. The native-package targets (claude, codex, cursor, omp,
opencode) install whole packages, so:

- with only native targets selected, these flags are an error;
- with `--target all` (or another mix), they apply to the agents target, and
  the native targets skip them with one notice.

```bash
ycc list skills --target agents                 # what --skills accepts
ycc sync --target agents --intent skills --skills code-review,git-workflow
ycc remove --target agents --intent skills --skills visual-recap
ycc sync --target agents --intent skills --skills code-review --with-deps
```

- Selection narrows, it never prunes: entries ycc installed earlier stay
  installed and recorded, and a later full sync without the flag changes
  nothing for them. `remove --skills a` takes back only `a`.
- `~/.agents/ycc-shared/` always ships with any selected skill. A selective
  remove keeps it while another ycc skill remains in `~/.agents/skills`.
- `base` is never narrowed: `--intent base,skills --skills x` installs every
  skill and warns that `--skills` did not narrow the run.
- Unknown names stop the run before any target writes.
- After a selective install, the installer scans the selected skills for
  `ycc:<name>` references and warns about the ones not installed there (with
  the command that adds them). Warnings never fail the run.
- `--with-deps` (`install` / `sync` only, with `--skills`) adds those
  dependencies instead of warning about them. It walks the `ycc:<name>`
  references transitively and adds every one the target ships, prints
  `agents: --with-deps adds ...`, and skips dependencies you already have from
  elsewhere unless ycc owns them. `remove --with-deps` is rejected.
- Shell completion offers the names after `--skills`, narrowed to the
  `--target` already on the command line (via `ycc list skills`).

There is no per-server MCP selection. Every native target, opencode included,
ships the whole server list in its package; disable a single server in the
runtime itself.

> **Removed in this release:** `--mcps`, `--agents`, `--commands`,
> `--skills-home` and the `list-mcps` alias. opencode now loads everything from
> `@yandy-r/ycc-opencode`, so there is nothing left to narrow there, and no
> second skills copy to deduplicate against `~/.agents/skills`. Drop those
> flags from scripts; an unknown flag stops the run.

### Merge Semantics

Structured config files (`~/.claude/settings.json`, `~/.codex/config.toml`,
`~/.config/opencode/opencode.json`, `~/.cursor/cli-config.json`, and their
project counterparts) are **merged**, not copied:

- Only keys this repository declares as managed are written; every other key
  in your file is preserved.
- A managed value the installer previously wrote is updated automatically on
  later runs.
- A managed value **you** changed is preserved with a warning; `--force` takes
  the repo value instead.
- Ownership is tracked by hash in `~/.config/ycc/managed-config-state.json`
  (hashes only, never values, so tokens never leak into state), separately per
  destination file, so a project file and the global file never share state.
- Plugin list items (opencode `plugins`; claude's legacy `pluginMarketplaces`,
  which the installer now only takes back) are
  keyed by package name (version stripped) or `name`. When the repo bumps a
  version (`pkg@1.0.0` → `pkg@1.1.0`), the item the installer added is
  replaced in place, never duplicated. A same-name item you wrote yourself is
  kept with a warning; `--force` replaces it.

This is what makes new-machine setup reliable: run the same
`sync --global` command on any machine and repo-managed settings land without
clobbering machine-local trusted projects, provider credentials, or CLI-written
marketplace entries.

### Project Vs Global Scope

`--project` and `--global` (mutually exclusive) work with `install`, `sync`,
and `remove`. Without either flag, steps that support project scope use it and
every other step stays global. The project is the git root of the current
directory, else the current directory. Project-capable by default: Claude
`mcp` and `hooks`, and `settings` on Claude, Codex and opencode. The omp `base`
step accepts an explicit `--project` (omp's own default stays user scope). The
opencode `base` step always writes the user `~/.config/opencode/opencode.json`.
`install --package` keeps `mcp`, `hooks` and `settings` global.

| Target | Step    | `--project` (default)                                                                            | `--global`                                         |
| ------ | ------- | ------------------------------------------------------------------------------------------------ | -------------------------------------------------- |
| claude | `mcp`   | `claude plugin install ycc-mcp@ycc --scope project`                                              | `claude plugin install ycc-mcp@ycc --scope user`   |
| claude | `hooks` | `claude plugin install ycc-hooks@ycc --scope project` (writes `<project>/.claude/settings.json`) | `claude plugin install ycc-hooks@ycc --scope user` |
| codex  | `mcp`   | none: `--project` is an error                                                                    | `codex plugin add ycc-mcp@ycc` (the default)       |
| cursor | all     | none: Cursor plugins are installed in `/plugins`                                                 | marketplace registration (the default)             |
| omp    | `base`  | `omp plugin install --scope project <package>@ycc` (refused at `$HOME`)                          | `--scope user` (default)                           |

Both Claude `hooks` scopes need Claude Code 2.1.300 or later. Claude project
plugins are refused at `$HOME`. An explicit Claude selection stops before any
writes when the `hooks` step lacks the Claude CLI or finds an older version;
`--target all` warns and skips that hooks step instead.

The `settings` step writes a project file with preference keys only:

| Target   | `settings --project` (default)                                                                                                        | `settings --global`                                                  | Project keys                                                                                                                                                                       |
| -------- | ------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| claude   | `<project>/.claude/settings.json`                                                                                                     | `~/.claude/settings.json` + copied `~/.claude/statusline-command.sh` | `env`, `attribution`, `model`, `modelSettings`, `alwaysThinkingEnabled`, `effortLevel`                                                                                             |
| codex    | `<project>/.codex/config.toml` (loaded only for trusted projects)                                                                     | `~/.codex/config.toml`                                               | `personality`, `model`, `model_reasoning_effort`, `model_context_window`, `model_auto_compact_token_limit`, `plan_mode_reasoning_effort`, `service_tier`, `[agents]`, `[features]` |
| opencode | `<project>/opencode.json`; [catalog plugins](opencode.md#third-party-plugins) also ship companions in `<project>/.opencode/`          | `~/.config/opencode/opencode.json`                                   | `$schema`, `model`, `agents`, `providers`, `experimental.subagent_depth`; catalog plugins                                                                                          |
| cursor   | none: skipped with a notice unless `--global`; `--project` is rejected (Cursor's project `.cursor/cli.json` carries permissions only) | `~/.cursor/cli-config.json`                                          | —                                                                                                                                                                                  |
| omp      | none: skipped with a notice unless `--global`; `--project` is rejected (ycc never writes `.omp/config.yml`)                           | `<agentDir>/config.yml`                                              | —                                                                                                                                                                                  |

- **Global-only keys.** Claude `statusLine` (and the statusline script),
  `permissions`, `skipAutoPermissionPrompt` and
  `skipDangerousModePermissionPrompt`; Codex `approval_policy`,
  `approvals_reviewer`, `sandbox_mode` and `[sandbox_workspace_write]`, so a
  project file never widens the approval or sandbox posture. Codex provider,
  auth, profile, `notify` and `otel` keys are ignored by Codex at project
  level and never written there.
- **Global-only group.** The `plugins` config group (Claude, Codex, and
  opencode bundle plugins). At default scope a requested group is skipped with
  `<target>: the plugins group is global-only — skipped at project scope. Pass --global to merge it.`;
  an explicit `--project` with `--intent plugins` or `--plugins` is rejected
  before anything runs. opencode catalog plugins are the exception and install
  per project. Claude opts in with an explicit `--project`: see
  [Claude Project Plugin Enablement](#claude-project-plugin-enablement).
- **Committed files.** `<project>/.claude/settings.json`,
  `<project>/.codex/config.toml` and `<project>/opencode.json` are usually
  committed and shared with everyone who works in the repository. Project
  values also outrank each user's global ones there. Review the diff before
  committing, or keep these preferences global with `--global`.
- **Codex trust.** Codex loads `<project>/.codex/config.toml` only when the
  project is trusted in `~/.codex/config.toml`; the installer warns when it
  writes the file and never writes `[projects]` trust entries itself.
- **`$HOME`.** Project settings need a project directory. From `$HOME`, a
  default run skips the step with a notice, and an explicit `--project` is
  rejected.
- **Removal.** `remove --intent settings` takes managed keys back from the
  project file, and only keys ycc recorded writing: a key you added yourself
  stays even when its value matches the repo exactly. A file left empty is
  deleted. Add `--global` to clean the user files.

A defaulted settings run warns while the global file still holds ycc-managed
keys from earlier syncs:
`<target>: settings now default to project scope; <global dest> still holds ycc-managed keys from earlier syncs — pass --global to update or remove them.`

#### Claude Project Plugins

The project-scope `mcp` and `hooks` steps, and `base` with an explicit
`--project`, run `claude plugin install <plugin>@ycc --scope project`. They reuse a `ycc` marketplace this project
already declares (in `<project>/.claude/settings.json` or
`<project>/.claude/settings.local.json`) without repointing it, so a committed
or pinned declaration (a `ref`, a fork) is never rewritten.

The CLI never creates a registration from a declaration alone, and
`claude plugin marketplace add` rewrites the entry it writes from its
arguments (dropping keys such as `autoUpdate`, turning a relative directory
path into an absolute one, appending `.git` to a git url). So when the machine
has no `ycc` registration (a fresh clone, or another project's `remove` dropped
it), the installer re-registers a project or local declaration with
`claude plugin marketplace add <source> --scope <declaration scope>` only when
that add reproduces the declaration's content: the entry holds nothing but
`source`, and the source is github (`repo[#ref]`), a directory with an absolute
normalised `path`, or a git url ending in `.git` (https, http or `git@`, with
an optional `#ref`). Any other declaration is left untouched: the installer
warns `ycc is declared in <file> but not registered on this machine;
re-registering would rewrite that declaration` and skips the plugin install.

A declaration in `~/.claude/settings.json` (the `settings` step writes one) is
not a registration, but the CLI rejects a project or local add whose source
differs from it (directory sources excepted). With no registration and no
project or local declaration, local mode adds the checkout directory with
`--scope local`, and repo mode adds the user declaration's own source (for
example `yandy-r/ystack#main`) with `--scope project`; the user file stays
byte-identical. When no declaration is visible, the machine registration
decides: absent, or exactly the unpinned source the installer would declare,
local mode declares the absolute checkout path with `--scope local` in
`<project>/.claude/settings.local.json` (machine-specific and gitignored by
Claude) and repo mode declares `yandy-r/ystack` with `--scope project` in
`<project>/.claude/settings.json` (portable). Registered from any other source
(a fork, a `ref` pin, a subpath), or with an unreadable list, the installer
warns and skips the plugin install rather than repoint anything. Every
`marketplace add` is guarded: when the CLI rejects it, the installer warns with
the CLI's reason line and skips the plugin install without aborting the run.
Plugin enablement always goes in the project's `settings.json`.

Removing project `mcp` or `hooks` uninstalls the project plugin. Only a
declaration exactly matching what the installer writes (the local directory
shape pointing at this checkout, the unpinned upstream `yandy-r/ystack` project
shape, or that repo pinned exactly as the user declaration repo mode copies) is
removed, and only when no other `@ycc` plugin is enabled in either project
settings file and no other project or user scope still has a `@ycc` install
(removing the declaration drops the CLI's machine-wide registration). Other
pins and forked declarations are kept.

An explicit `--project` combined with a step that has no project scope (for
example `./install.sh install --target claude --only rules,mcp --project`) is
rejected before anything runs: the error is about `rules`, not `mcp`. Drop
`--project` to get project MCP plus global rules in one run. The same applies to
Cursor and OMP `settings`, Codex `mcp`, and to an explicitly requested
global-only group (opencode project plugins accept catalog `--plugins` names
only, and Claude merges its project plugins with an explicit `--project`). An
OMP project install shadows the user install inside that project, and
`--project` at `$HOME` is refused (see [`omp.md`](omp.md#project-scope)).

### MCP Servers

`mcp-configs/mcp.json` is the single list of managed servers. The native
targets ship it in their packages: `ycc-mcp` on Claude, Codex, Cursor, OMP,
Antigravity and Muse, and `@yandy-r/ycc-opencode` on opencode, which registers
every server at setup when its entry sets `options.mcp` (`{env:VAR}`
placeholders resolve from the environment). Every route is opt-in (`--mcp`,
`--all`, `--intent mcp`; see [Base Install](#base-install---all-and-per-target-mcp)). The whole list installs
at once; there is no per-server selection. Codex's package uses a generated
translation (`.codex-plugin/config/mcp-servers.json`); a server defined under
`[mcp_servers.*]` in `.codex-plugin/config/config.toml` replaces its translation
(Codex-only extras such as `bearer_token_env_var` and per-tool `approval_mode`).
OMP users disable a single server with `disabledServers` (see
[omp.md](omp.md#mcp-servers)).

#### GitHub MCP prerequisite

Install [GitHub CLI](https://cli.github.com/) and sign in with `gh auth login`
before enabling GitHub MCP. The runtime's `PATH` must also provide a POSIX `sh`
and [Node.js/npm](https://nodejs.org/) with `npx`.

ycc launches `mcp-remote` through `npx` to bridge the runtime's stdio connection
to GitHub's remote endpoint, `https://api.githubcopilot.com/mcp/`. No
`github-mcp-server` binary or Docker installation is needed. At each server
startup, `gh auth token` supplies the token; a failed authentication lookup stops
startup before launching the bridge. The token is passed through the bridge's
environment-variable header substitution, not written into managed config or
included in process arguments. Restart the MCP server after changing GitHub
accounts or credentials.

Older opencode installs merged the GitHub server into `opencode.json` as
`github-mcp-server stdio`, `npx @modelcontextprotocol/server-github`, or the
bare `https://api.githubcopilot.com/mcp` URL. A server with the same name in
your config wins over the package's, so remove such a leftover by hand (see
[Upgrading From A Pre-Native Install](#upgrading-from-a-pre-native-install)).

### Selecting Plugins

By default the `plugins` intent merges every plugin entry the repo manages for
a target. `--plugins <names>` (comma-separated) narrows `install`, `sync`, and
`remove` to just those entries. The `plugins` config group is global-only, so
pass `--global`; only opencode catalog plugins and, with an explicit
`--project`, Claude's non-ycc plugins also install per project:

```bash
ycc sync   --target claude   --intent plugins --plugins superpowers@claude-plugins-official,context7@claude-plugins-official --global
ycc remove --target codex    --intent plugins --plugins cloudflare@openai-curated --global
ycc sync   --target opencode --intent plugins --plugins @prevalentware/opencode-goal-plugin --global
ycc sync   --target opencode --intent plugins --plugins oh-my-opencode-slim            # current project
ycc sync   --target opencode --intent plugins --plugins oh-my-opencode-slim --global   # user config
ycc list plugins --target claude
```

| Target   | Names                                                         | What a name selects                                                            |
| -------- | ------------------------------------------------------------- | ------------------------------------------------------------------------------ |
| claude   | `enabledPlugins` keys (`name@mkt`)                            | the `enabledPlugins` key plus its marketplace (`extraKnownMarketplaces` entry) |
| codex    | `[plugins."name@mkt"]` table names                            | that table in `~/.codex/config.toml`                                           |
| opencode | `plugins` package names (version dropped), then catalog names | that `plugins` item; a catalog name installs that opt-in third-party plugin    |

- Entries not named are left alone, along with their state. `settings` keys in
  the same run stay whole: `--intent settings,plugins --plugins x` still merges
  every managed setting.
- Marketplaces follow their plugins and are never listed or selected on their
  own (`--plugins claude-plugins-official` is an unknown name). `remove`
  (selective or full) keeps a marketplace while an enabled plugin in your
  `settings.json` still uses it, and says so.
- `--plugins` requires the `plugins` config group: `--intent plugins` on
  `sync`/`remove`, or `install --only settings --global`.
  `--intent settings --plugins x` and `install --package … --plugins x` are
  rejected before anything is written.
- Without `--global`, the group is skipped with
  `<target>: the plugins group is global-only — skipped at project scope. Pass --global to merge it.`,
  and an explicit `--project` rejects it. opencode catalog names are the
  exception: they install into the project at default scope or `--project`.
  Claude merges at an explicit `--project` (see below).
- Each name must be managed for a selected target, else the run stops before
  writing anything. A target that manages none of the named entries skips its
  plugins group with a warning; cursor, agents and omp have no plugins group.
- Shell completion offers the names after `--plugins`, narrowed to the
  `--target` already on the command line (via `ycc list plugins`).
- opencode also lists an opt-in catalog of pinned third-party plugins
  (`ycc/settings/opencode-plugins.json`, for example `oh-my-opencode-slim`).
  Only `--plugins` installs one: its pinned `plugins` item, its managed keys
  and its companion config, plus printed manual follow-ups. See
  [Third-party plugins](opencode.md#third-party-plugins).

### Claude Project Plugin Enablement

`./install.sh sync --target claude --intent plugins --project` opts in to
committing plugin enablement for a team. It merges the repo's
`enabledPlugins` entries, minus every `ycc@…` plugin, plus the
`extraKnownMarketplaces` entries they use, into `<project>/.claude/settings.json`.
The ycc marketplace stays with the native ycc packages: the `mcp` and `hooks`
steps declare it at project scope through the `claude` CLI, and `base`
installs the ycc plugin at user scope, so the two never collide. `--plugins`
narrows the run; a `ycc@…` name is skipped with a notice. Without an explicit
`--project` (default scope), the group is skipped as before.

The project file is usually committed by the team, so a value equal to the
repo's proves nothing: `sync` adopts nothing it did not write, and
`remove --target claude --intent plugins --project` takes back only the entries
the ownership state records. A marketplace that a remaining plugin still uses
is kept. Claude Code honors a project's marketplace declarations only after
each user accepts the folder's workspace trust prompt, and each user still
installs the enabled plugins.

### Selecting Mods

On claude, `--mods <names>` (comma-separated) narrows the `mods` step:

```bash
ycc list mods --target claude                   # what --mods accepts (status-bar)
ycc sync    --target claude --intent mods --mods status-bar
ycc install --target claude --only mods --mods status-bar
ycc remove  --target claude --intent mods --mods status-bar
```

- `--mods` registers the `ycc-mods` marketplace and installs only the named
  mods. `remove --mods` uninstalls only the named mods and keeps the `ycc-mods`
  marketplace (and says why) while another `*@ycc-mods` key is still listed in
  `enabledPlugins` in `~/.claude/settings.json`. Without `--mods`, `remove`
  uninstalls every mod and the marketplace.
- `--mods` needs the `mods` step (`--intent mods`, `--only mods`). Unknown
  names, or a run where no selected target has the step, stop before anything
  is written.

The Claude `ycc-hooks` package always installs its whole hook set; there is no
per-event selection.

### Removing Installed Config

```bash
./install.sh remove --target claude --only mcp                  # project plugin
./install.sh remove --target claude --intent mcp --global
./install.sh remove --target codex --intent settings,rules      # project settings + global rules
./install.sh remove --target codex --intent settings,plugins,rules --global
./install.sh remove --target all --intent base,settings,rules,hooks,plugins,mods
./install.sh remove --target opencode --intent base                # the plugins entry
./install.sh remove --target opencode --intent plugins --plugins oh-my-opencode-slim --purge-cache --global
```

The example removing every intent above still uses project scope for Claude
`mcp` and `hooks` and for Claude, Codex, and opencode settings; it skips the
global-only `plugins` group and Cursor and OMP settings with a notice. Global
settings and plugins need a separate `--global` run, for example
`./install.sh remove --target claude,codex,opencode --intent settings,plugins --global`
(add `./install.sh remove --target cursor,omp --intent settings --global` for
those two).

`remove` undoes any intent on any target, using the same intent → step mapping
as `sync` (an intent a target does not support is reported and skipped). It
requires `--only` or `--intent`, and rejects `--mode` and the additive
`--settings`/`--rules`/`--mcp`/`--hooks` flags. Only what the installer owns is
taken back:

| Step / intent                  | What `remove` does                                                                                                                                                                                                                                                                                                                                                                                                                |
| ------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `settings`, `plugins`          | Strips repo-managed keys from the structured config (`settings.json`, `cli-config.json`, `config.toml`, `opencode.json`). List entries lose only the items the installer appended. A claude marketplace stays while an enabled plugin still uses it. opencode catalog plugins (the selected ones, else every one ycc installed) also lose their companion files when unchanged; `--purge-cache` also deletes their package cache. |
| `mcp`                          | claude: `claude plugin uninstall ycc-mcp@ycc` at the step's scope. codex: `codex plugin remove ycc-mcp@ycc`. opencode: drops `options.mcp` from the package entry. omp/antigravity/muse: only the `ycc-mcp` package.                                                                                                                                                                                                              |
| `hooks` (claude)               | `claude plugin uninstall ycc-hooks@ycc` at the step's scope. At project scope, a marketplace declaration goes only as described under [Claude Project Plugins](#claude-project-plugins).                                                                                                                                                                                                                                          |
| `rules`                        | Removes the symlinks, only while they still point at this checkout. A real file you put there is never deleted.                                                                                                                                                                                                                                                                                                                   |
| claude statusline script       | Removed (with `--global` only) while identical to the repo copy; an edited copy needs `--force`.                                                                                                                                                                                                                                                                                                                                  |
| `base`                         | claude: `claude plugin uninstall ycc@ycc` + marketplace remove. codex: the `ycc@ycc` and `ycc-mcp@ycc` plugins, the `ycc` marketplace, and the custom agents ycc recorded. cursor: `agent plugin marketplace remove ycc` (uninstall the packages themselves in `/plugins`). opencode: the `@yandy-r/ycc-opencode` entry ycc wrote. omp: the recorded installs for the scope, then the `ycc` marketplace and export once unused.   |
| `skills`, `agents`, `commands` | agents and Codex custom agents: the standalone entries ycc recorded (or that are still identical to the bundle). Never your own entries without `--force`. opencode: nothing (a notice).                                                                                                                                                                                                                                          |
| `mods` (claude)                | Uninstalls each mod and the `ycc-mods` marketplace. With `--mods`, only the named mods; the marketplace stays while another ycc mod is still listed in `enabledPlugins`.                                                                                                                                                                                                                                                          |

- opencode `remove --intent base` keeps a ycc-opencode entry it did not write
  (another version or checkout you added by hand) unless `--force`.
- A managed value you edited is kept with a warning; `--force` removes it.
- `--purge-cache` is valid only with `remove`. It deletes the
  `${XDG_CACHE_HOME:-~/.cache}/opencode` `npm/`, `packages/` and `node_modules/`
  copies of each catalog plugin removed from `opencode.json`.
- A config file left empty is deleted. Codex TOML removal keeps comments,
  trusted projects and unrelated tables.

### Previewing With `--dry-run`

```bash
./install.sh sync --target claude --intent base,mcp,hooks --dry-run
./install.sh remove --target all --only settings --dry-run
./install.sh remove --target claude --intent settings,hooks,rules --dry-run
./install.sh remove --target claude,codex,opencode --only base --dry-run
```

`--dry-run` works with `install`, `sync` and `remove` and writes no config,
file, plugin install or ownership state. Each target previews the steps it can:
`settings` and `rules` preview their managed-key and link changes; Claude
`base`, `mcp` and `hooks` print the `claude plugin` calls they would run; Codex
`base` and `mcp` print the `codex plugin` calls and the config merge, and Codex
`agents` lists each custom agent it would copy; agents `base` and `skills` list
each skill and shared helper they would copy; Cursor `base` prints the
marketplace call and the `/plugins` hint; opencode `base` previews the
`plugins` entry it would add or replace; `remove --only base` previews on
Claude, Codex and opencode; every OMP step previews itself (see the
[OMP guide](omp.md)).
A preview never runs the bundle build: it prints
`dry-run: <target> bundle generation ... has no preview — skipped` and previews
against the committed bundle. Any step without a preview (such as Claude
`mods`) prints `dry-run: <target> <step> step has no preview — skipped` and
does not run.
Scope applies as usual: a default settings preview targets the project file and
creates no directories, and Cursor and OMP settings print the
`settings have no project scope` notice instead of a preview.

### Step Flags And Packages

`install` takes step flags instead of intents:

```bash
./install.sh install --target <claude|cursor|codex|opencode|agents|omp|antigravity|muse|all> [flags]
```

Without `--only`, the target's `base` step runs, and the additive flags run
additional steps: `--settings`, `--rules`, `--mcp`, `--hooks`, and `--all`
(`--mcp --hooks`). `--settings` follows the same scope rules as the `settings`
intent. `--hooks`, `--all` and the `=<targets>` forms are `install` only;
`sync` and `remove` use `--intent mcp` / `--intent hooks`.

```bash
./install.sh install --target claude --settings --rules --mcp --hooks
./install.sh install --target cursor --rules --mcp --hooks
./install.sh install --target codex --settings --rules
./install.sh install --target opencode --settings --rules
./install.sh install --target all --settings --rules --mcp
./install.sh install --target all --settings --rules --global   # new machine: user-global settings
```

Use `--only <steps>` to run exactly the listed steps and skip the default `base`
step:

```bash
./install.sh install --target claude --only rules
./install.sh install --target claude --only mcp,hooks --global
./install.sh install --target codex --only settings,rules
```

`--package <ids>` (`install` only) installs package closures from the package
model and cannot be combined with `--intent`, `--only` or the additive flags:

| Target      | Accepted IDs                               | Steps                                                                                                                                    |
| ----------- | ------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------- |
| claude      | `ycc`, `ycc-mcp`, `ycc-hooks`, `ycc-all`   | `ycc` → `base`, `ycc-mcp` → `mcp`, `ycc-hooks` → `hooks`, `ycc-all` → all three, at user scope; plus the `settings` and `rules` fallback |
| codex       | `ycc`, `ycc-mcp`                           | `ycc` → `base` (`ycc@ycc`), `ycc-mcp` → `mcp`; plus the custom agents (local mode), `settings` and `rules`                               |
| cursor      | `ycc`, `ycc-rules`, `ycc-mcp`, `ycc-hooks` | every package → `base` (the `/plugins` hint names them); plus `settings`                                                                 |
| omp         | `ycc`, `ycc-mcp`, `ycc-rules`              | each package → one `omp plugin install`; `--settings` and `--rules` stay opt-in                                                          |
| opencode    | `@yandy-r/ycc-opencode`                    | → `base` (the `plugins` entry); `--settings` and `--rules` stay opt-in                                                                   |
| antigravity | `ycc`, `ycc-mcp`, `ycc-rules`              | `ycc` and `ycc-rules` → `base`, `ycc-mcp` → `mcp`. The `AGENTS.md` link is opt-in via `--rules`.                                         |
| muse        | `ycc`, `ycc-mcp`, `ycc-rules`              | `ycc` and `ycc-rules` → `base`, `ycc-mcp` → `mcp`. The `AGENTS.md` link is opt-in via `--rules`.                                         |

```bash
./install.sh install --target claude --package ycc-all
./install.sh install --target cursor --package ycc,ycc-hooks
./install.sh install --target opencode --package @yandy-r/ycc-opencode
```

A package unavailable for a target fails before any writes; `--target all`
warns and skips that target. No catalog entries are ever created.

## Source Modes

`--mode local` is the default. Claude adds this checkout as a directory
marketplace, Codex registers the checkout with `codex plugin marketplace add`,
OMP exports the checkout's packages, opencode writes a `file://` entry for the
checkout's `packages/opencode/ycc-opencode`, and agents copies its skills.
Cursor rejects filesystem marketplaces, so it registers the published GitHub
catalog in both modes.

`--mode repo` installs from the upstream GitHub repository instead of the local
checkout (opencode: the npm registry). It is supported by the `claude`, `codex`,
`cursor`, `omp` and `opencode` targets:

```bash
./install.sh install --target claude --mode repo
./install.sh install --target codex --mode repo
./install.sh install --target omp --mode repo
./install.sh install --target opencode --mode repo   # @yandy-r/ycc-opencode@<version>
./install.sh install --target all --mode repo
```

opencode pins the product version of this checkout, so pull and run `install`
again to move to a newer release. With `--target all --mode repo`, agents is
skipped with a warning because it has no remote-source install surface.
`--target all` (any mode) also skips omp unless `omp >= 18.12.2` is on `PATH`.

## Regenerate And Validate

When editing source-of-truth files under `ycc/`, regenerate derived bundles and
validate them before committing:

```bash
./scripts/sync.sh
./scripts/validate.sh
```

Both scripts accept `--only <targets>` for narrower runs, such as
`./scripts/sync.sh --only codex`.
