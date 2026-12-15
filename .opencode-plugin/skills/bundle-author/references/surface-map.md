# Surface Map

## Contents

- Surfaces
- Post-Scaffold Required Commands
- Never Edit — Generated Targets
- Quick Reference

Reference for every source-of-truth location a new skill or agent occupies in
the `ycc/` tree. Use this when scaffolding to know exactly what to create and where.

---

## Surfaces

### Skill

| Field                | Value                                                                          |
| -------------------- | ------------------------------------------------------------------------------ |
| Path                 | `.opencode-plugin/skills/<kebab-name>/SKILL.md`                                             |
| Required frontmatter | `name`, `description`                                                          |
| Optional frontmatter | `argument-hint`, `allowed-tools`, `disable-model-invocation`, `user-invocable` |
| Subdirs              | `references/` (static content), `scripts/` (bash helpers)                      |

Skills are user-invocable as native slash commands by default.
Set `user-invocable: false` for passive guidance that should not appear in the
slash menu. Set `disable-model-invocation: true` for explicitly user-triggered
workflows. Both fields must be booleans. `scripts/validate-ycc-skills.sh`
validates frontmatter and rejects the retired `ycc/commands/` directory.

The `description` field is the trigger surface for opencode — include plain-language
phrasing that describes when the skill should activate.

Script and reference paths inside the skill body use the plugin root variable:

```
~/.config/opencode/skills/<kebab-name>/scripts/<name>.sh
~/.config/opencode/skills/<kebab-name>/references/<name>.md
```

The skill body is freeform markdown organized into phases.

---

### Agent

| Field                | Value                                |
| -------------------- | ------------------------------------ |
| Path                 | `.opencode-plugin/agents/<kebab-name>.md`         |
| Required frontmatter | `name`, `description`                |
| Optional frontmatter | `tools`, `model`                     |
| Invocation           | Invoked by skills via the native `subagent` tool |

The agent body is the system prompt. Agents are invoked by skills, not
directly by users. Always ensure a skill will consume the agent before
adding it.

---

### Shared Helper Script

| Field       | Value                                                    |
| ----------- | -------------------------------------------------------- |
| Path        | `.opencode-plugin/shared/scripts/<kebab-name>.sh`             |
| Sourced via | `~/.config/opencode/shared/scripts/<name>.sh` |
| Threshold   | Only create when two or more distinct skills need it     |

All scripts must start with `#!/usr/bin/env bash` and use `set -euo pipefail`. Write
output to stdout and errors to stderr. Exit 0 on success, 1 on error.

---

## Post-Scaffold Required Commands

After scaffolding any surface, always run these in order:

```sh
# 1. If an agent was scaffolded (--with-agent), add "<name>": "<provider>/<model>"
#    under targets.opencode.agents in ycc/settings/models.json first; the opencode
#    generator fails fast on missing agents.

# 2. Regenerate inventory + Cursor + Codex + opencode bundles from source
./scripts/sync.sh

# 3. Run the full validator sweep
./scripts/validate.sh

# 4. If scripts were scaffolded, make them executable
chmod +x .opencode-plugin/skills/<name>/scripts/*.sh
```

Do not skip `./scripts/sync.sh`. Every generated bundle and package goes stale
immediately when `ycc/` changes.

---

## Never Edit — Generated Targets

`./scripts/sync.sh` regenerates every runtime bundle and package from `ycc/`, plus
generated files such as `docs/inventory.json` and `.cursor-plugin/marketplace.json`.
Do not hand-edit them. The repository root `AGENTS.md` is the authoritative list of
bundle and package targets: see its "Source and generated targets" section and
target table. Do not keep a copy of that list here, because it goes stale as targets
are added.

The Claude plugin manifest and marketplace catalog are source files, not generated
ones. The `bundle-release` workflow maintains them.

Make all source changes under `ycc/` and let the generators produce the bundles.

---

## Quick Reference

```
ycc/
├── skills/
│   ├── _shared/
│   │   └── scripts/        ← shared bash helpers
│   └── <kebab-name>/
│       ├── SKILL.md         ← required (add `user-invocable: false` for passive guidance)
│       ├── references/      ← static reference docs
│       └── scripts/         ← skill-scoped bash helpers
└── agents/
    └── <kebab-name>.md      ← agent system prompt
```

Invocation policy: workflow, arguments, examples, and tool permissions live in
`SKILL.md`; no wrapper command is created. Enforced by
`scripts/validate-ycc-skills.sh`.

---

See also: `when-not-to-scaffold.md` (this directory), `AGENTS.md` (repo root).
