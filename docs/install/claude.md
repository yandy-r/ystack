# Claude Install Guide

This guide covers Claude Code and the Claude app (Chat and Cowork). Both install
`ycc` as native plugins from the same marketplace, but they keep separate plugin
lists, so a plugin installed with `claude plugin` does not appear in Chat or
Cowork.

## Claude Code Quick Start

The `ycc` marketplace lists four plugins: `ycc` (skills and agents), `ycc-mcp`
(MCP servers), `ycc-hooks` (the `WorktreeCreate` hook; needs Claude Code
2.1.300 or later), and `ycc-all` (installs the other three through
dependencies). Base `ycc` is the default; the others are opt-in. Install
straight from the published repository:

```bash
claude plugin marketplace add yandy-r/ystack
claude plugin install ycc@ycc        # base (default)
```

Optional: install everything at once, which adds the MCP servers and hooks:

```bash
claude plugin install ycc-all@ycc    # ycc + ycc-mcp + ycc-hooks
```

From a checkout, `install.sh` runs the same plugin CLI and also delivers what
plugins cannot carry (settings, the statusline, the `CLAUDE.md` rules, and the
mods). Run this from the repository root:

```bash
./install.sh install --target claude                 # ycc@ycc
./install.sh install --target claude --mcp --hooks   # + ycc-mcp@ycc and ycc-hooks@ycc in this project
```

The `base` step registers this checkout as the `ycc` marketplace
(`claude plugin marketplace add <checkout> --scope user`) and installs `ycc@ycc`
at user scope. After the command completes, run `/reload-plugins` in Claude Code
or start a new Claude Code session.

## Package Compatibility

The [Claude marketplace](../../.claude-plugin/marketplace.json) lists the
source `ycc` plugin and the add-ons generated under `packages/claude/`.
The `ycc-all` manifest uses bare dependency names, which resolve within
the same marketplace. See [Claude native add-on packages](../internal/claude-native-packages.md).

- Claude Code **2.1.300** is the minimum for the `WorktreeCreate` hook in
  `ycc-hooks@ycc`. The plugin `WorktreeCreate` fixture ran on 2.1.300.
  On 2.1.143 only the plugin `SessionStart` fixture ran. See the
  [Claude hooks spike](../internal/spikes/claude-hooks.md).
- The `ycc-all@ycc` dependency smoke test installed all three constituent
  plugins on Claude Code **2.1.301** from a local marketplace. The v6.0.0
  maintainer verification (YAN-1141) also covered a published install on a
  clean host. On older clients, install the individual packages if dependency
  installation fails.
- Skills and agents share `ycc@ycc` through v6. The `ycc-agents` split is
  deferred to v7 because it changes qualified agent references. The
  [Claude namespace spike](../internal/spikes/claude-namespace.md) verified
  dispatch with distinct manifest names on Claude Code 2.1.143 and 2.1.300.

## Add MCP, Hooks, Settings, Rules, And Plugins

```bash
./install.sh sync --target claude --intent base,mcp,hooks,settings,rules       # this project
./install.sh sync --target claude --intent mcp,hooks,settings,plugins --global # user scope
```

`sync` never runs `base` unless you name it. The step-flag `install` form is
equivalent:

```bash
./install.sh install --target claude --settings --rules --mcp --hooks
./install.sh install --target claude --only mcp,hooks --global
./install.sh install --target claude --only settings --global
```

Step behavior:

| Step       | Effect                                                                                                                                                                                                                                                                                                                                                                     |
| ---------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `base`     | Runs `claude plugin marketplace add <checkout or yandy-r/ystack> --scope user` and `claude plugin install ycc@ycc --scope user` (default). With an explicit `--project`, installs `ycc@ycc --scope project` instead; see [Project-Scoped Base](#project-scoped-base). The `skills`, `agents` and `commands` intents map here: those components ship only inside `ycc@ycc`. |
| `mcp`      | `claude plugin install ycc-mcp@ycc --scope project` (default) or `--scope user` (`--global`).                                                                                                                                                                                                                                                                              |
| `hooks`    | `claude plugin install ycc-hooks@ycc --scope project` (default) or `--scope user` (`--global`). Needs Claude Code 2.1.300 or later. The hook keeps worktrees in `<repo>/.claude/worktrees/`.                                                                                                                                                                               |
| `settings` | Default (project): merges the preference keys (`env`, `attribution`, `model`, `modelSettings`, `alwaysThinkingEnabled`, `effortLevel`) from `ycc/settings/settings.json` into `<project>/.claude/settings.json`. With `--global`: merges every managed key into `~/.claude/settings.json` and copies the statusline script.                                                |
| `rules`    | Symlinks `ycc/settings/rules/CLAUDE.md` into `~/.claude/CLAUDE.md`, the user memory file Claude Code reads.                                                                                                                                                                                                                                                                |
| `mods`     | Registers `ycc/mods/` as the local `ycc-mods` marketplace and installs every mod it lists. Sync with `--intent mods`; see [`ycc/mods`](../../ycc/mods/README.md).                                                                                                                                                                                                          |

The `plugins` intent maps to `settings` and merges `enabledPlugins` and
marketplace entries into `~/.claude/settings.json` (`--global` only).

Settings are merge-safe: unmanaged local keys are preserved, and managed keys
you changed locally are kept unless `--force` is passed. Model defaults are
`claude-fable-5-1` at Medium effort for the main session and `opus[1m]` at High
effort for subagents. `--rules` symlinks the global rules file so edits stay live.

## MCP And Hooks Scope

The `mcp` and `hooks` steps install the native plugins at project scope by
default (project = git root of the current directory, else the current
directory). Claude Code writes the enablement to `<project>/.claude/settings.json`.
Pass `--global` to install them at user scope instead:

```bash
./install.sh sync --target claude --intent mcp,hooks             # this project
./install.sh sync --target claude --intent mcp,hooks --global    # every project
./install.sh remove --target claude --intent mcp,hooks           # uninstall the project plugins
./install.sh remove --target claude --intent mcp,hooks --global  # uninstall the user plugins
```

- Project scope is refused at `$HOME`.
- When the project does not yet know the `ycc` marketplace, the installer
  declares it in `<project>/.claude/settings.local.json` (local mode) or
  `<project>/.claude/settings.json` (repo mode), and never repoints an existing
  declaration. See [Claude Project Plugins](README.md#claude-project-plugins).
- `hooks` at either scope needs Claude Code 2.1.300 or later. An explicit
  `--target claude` run stops with `ycc-hooks needs Claude Code 2.1.300 or later`
  on an older client; `--target all` warns and skips the step.
- `install --package ycc-mcp` or `ycc-hooks` installs the plugin at user scope.

## Project-Scoped Base

The `base` step installs `ycc@ycc` at user scope by default, because the
workflow bundle is usually wanted in every project. Pass an explicit
`--project` to install it for the current project only:

```bash
./install.sh install --target claude --only base --project               # this project (local mode)
./install.sh install --target claude --only base --project --mode repo   # this project, upstream source
./install.sh remove --target claude --only base --project                # uninstall it from this project
```

- Claude Code writes the enablement to `<project>/.claude/settings.json`, and
  nothing goes to `~/.claude/settings.json`.
- The `ycc` marketplace declaration follows the `mcp` and `hooks` rules: repo
  mode declares `yandy-r/ystack` in `<project>/.claude/settings.json`; local
  mode declares the checkout path in `<project>/.claude/settings.local.json`,
  so a machine path is never committed. An existing declaration is reused and
  never repointed. See [Claude Project Plugins](README.md#claude-project-plugins).
- `remove --project` uninstalls the project copy. It drops only the declaration
  the installer wrote, and keeps it while `ycc-mcp@ycc` or `ycc-hooks@ycc` is
  still enabled in the project or another install still uses the marketplace.
- When `ycc@ycc` is also installed at user scope, the run prints the
  `remove --target claude --only base --global` command, so its skills and
  agents do not load twice. User scope is never changed by a `--project` run.
- `remove --only base --global` uninstalls the user copy but keeps the user
  `ycc` marketplace while another `@ycc` install (such as a project `ycc@ycc`
  that reuses it) is still recorded, because removing a marketplace uninstalls
  every plugin installed from it.
- Project scope is refused at `$HOME`, and `install --package ycc` stays at
  user scope.

The native plugins replace the MCP servers and `WorktreeCreate` hook older
installers merged into `~/.claude.json` and `~/.claude/settings.json`. The
installer no longer removes those leftovers, and a plugin hook plus a leftover
settings hook would both run. See
[Upgrading From A Pre-Native Install](README.md#upgrading-from-a-pre-native-install).

## Settings Scope

The `settings` step defaults to the project's shared `.claude/settings.json`,
the file Claude Code reads from the session's working directory and that
outranks `~/.claude/settings.json`. Only preference keys go there.
`statusLine` (it points at a script only the global step installs),
`permissions`, `skipAutoPermissionPrompt` and
`skipDangerousModePermissionPrompt` stay global. The `plugins` config group is
skipped with a notice at default scope. An explicit `--project` opts in: it
merges the non-ycc plugins and their marketplaces into the project file (see
[Claude Project Plugin Enablement](README.md#claude-project-plugin-enablement)).

`.claude/settings.json` is usually committed, so its values apply to everyone
who works in the repository. Review the diff before committing, or keep these
preferences global with `--global`. From `$HOME` a default run skips the step
with a notice. A defaulted run warns while `~/.claude/settings.json` still holds
ycc-managed keys. See
[Project Vs Global Scope](README.md#project-vs-global-scope).

## Global Rules

Claude Code documents `~/.claude/CLAUDE.md` as its user memory file
([official memory guide](https://code.claude.com/docs/en/memory)). The `rules`
step links only that file. Older `~/.claude/AGENTS.md` links are left alone on
install; `remove --intent rules` still removes them if owned by this checkout.
Real files and foreign links are preserved on remove.

Rules symlinks stop rather than overwrite an existing real rules file; pass
`--force` when you intentionally want to replace it. Structured config files
merge instead, so `--force` there only resolves conflicts on managed keys you
edited locally.

## Local Vs Repo Mode

Local mode is the default and points Claude Code at this checkout:

```bash
./install.sh install --target claude --mode local
```

Repo mode registers the upstream GitHub repository instead:

```bash
./install.sh install --target claude --mode repo
```

Use repo mode for a non-developer install that should track the published
repository instead of a local checkout. Update it with
`claude plugin install ycc@ycc --scope user` or the in-Claude `/plugins` UI.

## Mods

Narrow the mods step to named mods with `--mods`:

```bash
./install.sh sync   --target claude --intent mods --mods status-bar
./install.sh remove --target claude --intent mods --mods status-bar
```

See [Selecting Mods](README.md#selecting-mods).

## Skills As Slash Commands

Claude Code has no separate command layer for ycc. Public skills are native
`/ycc:<name>` slash invocations from `ycc@ycc`; skills with
`user-invocable: false` stay hidden from the slash menu.

Older ycc releases also installed standalone copies into `~/.claude/skills` and
`~/.claude/agents`, and wrappers into `~/.claude/commands`. The installer no
longer touches them; see
[Upgrading From A Pre-Native Install](README.md#upgrading-from-a-pre-native-install).

## Live Iteration

In local mode, edits under `ycc/` are picked up by Claude Code after
`/reload-plugins`. No rsync or cache clear is needed. The `WorktreeCreate` hook
ships in `ycc-hooks@ycc` from the generated `packages/claude/ycc-hooks/`; rerun
`./scripts/sync.sh --only claude` after editing `ycc/settings/hooks/`.

If you move or rename this checkout, refresh the registered marketplace path:

```bash
./install.sh install --target claude --only base
```

## Claude App: Chat And Cowork

Chat and Cowork install plugins from **Customize → Plugins**, saved to your
Claude account rather than to one machine. Plugins installed with
`claude plugin` or `install.sh` stay on that machine, in Claude Code only, so
the `ycc` skills do not show up in Chat or Cowork until you install them there
as well:

1. Open **Customize → Plugins**, select **Add**, then **Add marketplace**, and
   enter `yandy-r/ystack`.
2. Install **ycc** (base, the default). Add **ycc-mcp**, **ycc-hooks**, or
   **ycc-all** only if you want them.
3. Start a new Chat or Cowork conversation and type `/ycc:` to list the skills.
   Guidance skills such as `/ycc:ts-patterns` work in Chat. Skills that run shell
   helpers or agents, such as `/ycc:prp-plan`, need Cowork or Claude Code.

Once installed, Claude's plugin browser lists `ycc` as installed and leaves it
out of search, so the search may show only `ycc-all`, `ycc-mcp`, and
`ycc-hooks`.

Chat runs skills and remote connectors only. Agents and hooks run in Cowork and Claude Code, and
skills that call the bundled shell helpers need Cowork's or Claude Code's shell.
In `ycc-mcp`, the remote (HTTP) servers such as Linear, Stripe and Context7 work
as connectors in Chat too, once you connect them on the plugin's page. The local
command-based servers (`github`, `xero`, `playwright`) run only where Claude
runs on your computer (Claude Code and local Cowork sessions).
Adding a marketplace may need your organization's admin to allow custom
plugins.

## Claude Desktop MCP Config

Without the plugin, Claude Desktop can still use the shared MCP server definitions from
[`../../mcp-configs/mcp.json`](../../mcp-configs/mcp.json). Add the `mcpServers`
object from that file to your Claude Desktop config, preserving any existing
servers.

Common Claude Desktop config locations:

| Platform | Config path                                                       |
| -------- | ----------------------------------------------------------------- |
| macOS    | `~/Library/Application Support/Claude/claude_desktop_config.json` |
| Windows  | `%APPDATA%\\Claude\\claude_desktop_config.json`                   |

The resulting file should contain a top-level `mcpServers` object:

```json
{
  "mcpServers": {
    "example-server": {
      "command": "example",
      "args": []
    }
  }
}
```

Restart Claude Desktop after editing the config. The installer's `mcp` step
installs the Claude Code `ycc-mcp@ycc` plugin; it does not edit the Claude
Desktop config.
