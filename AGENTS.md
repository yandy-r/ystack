# ystack — Agent Rules

This repository ships the `ycc` development-workflow bundle: planning, implementation,
git, research, docs, and orchestration. The Claude-facing `ycc/` tree is the source;
other runtime bundles are generated from it. Keep the plugin name `ycc` stable.

## Canonical policy

- This file is the canonical, tool-neutral repository policy. Claude imports it through
  `CLAUDE.md`; Codex and opencode read `AGENTS.md` natively, and Cursor reads it
  when available; Cursor user rules are settings-configured.
- Keep this file ≤150 lines and `CLAUDE.md` ≤40 lines. Put only Claude-specific notes in
  `CLAUDE.md`, and path-specific Claude guidance in `.claude/rules/` with `paths:` frontmatter.
- Use HTML block comments (`<!-- -->`) for maintainer notes, not injected instructions.
- Prefer a fitting MCP server; read its tool schema before calling it.
- Follow [CONTRIBUTING.md](CONTRIBUTING.md) for scope/guardrails and contributor details.

## Source and generated targets

- Add workflow logic under `ycc/`, not generated bundles. Do not hand-edit generated
  `.codex-plugin/`, `.opencode-plugin/`, `.omp-plugin/`, `.agents-plugin/`, `packages/claude/`,
  `packages/cursor/`, `packages/omp/`, `packages/opencode/`, `packages/pi/`,
  `packages/antigravity/`, or `packages/muse/` files; change their source/generator, then regenerate.
- Do not add top-level workflow plugins. Extend `ycc` or use the sibling-repo decision
  gate in `CONTRIBUTING.md`. Claude-only mods are the documented exception in `CLAUDE.md`.
- Skills use `kebab-case` directories under `ycc/skills/`; agents use `kebab-case.md`
  under `ycc/agents/`. Keep shared helpers in `ycc/skills/_shared/scripts/`.
- When adding, renaming, or removing an agent, update `ycc/settings/models.json` under
  `targets.opencode.agents`. Assign an appropriate capability/cost tier using a full
  `provider/model` reference; sample model IDs are placeholders, not provider guarantees.
  The opencode generator fails fast on missing agents; validate the model policy too.
- Shell helpers use `kebab-case.sh`, Bash with strict error handling and input guards;
  Python public APIs need type hints. Detailed script guidance is in `.claude/rules/scripts.md`.

See [Install Guides](docs/install/README.md) for install options and the
[capability matrix](ycc/skills/_shared/references/target-capability-matrix.md) for runtime support.

| Target                      | Generated / managed surface                                                            | User install destination                                                                                   |
| --------------------------- | -------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| Cursor settings             | `packages/cursor/installer-fallback/config/cli-config.json`                            | `~/.cursor/cli-config.json` via `install.sh` (`--global`)                                                  |
| Codex                       | `.codex-plugin/`; plugins listed in `.agents/plugins/marketplace.json`                 | `codex plugin add ycc@ycc` (via `install.sh`)                                                              |
| opencode npm plugin         | `packages/opencode/ycc-opencode/` (`@yandy-r/ycc-opencode`, from `.opencode-plugin/`)  | `plugins` entry in `~/.config/opencode/opencode.json` via `install.sh install --target opencode`           |
| opencode settings and rules | `.opencode-plugin/{opencode.json,AGENTS.md}`                                           | Project `opencode.json` (`--settings`), user `~/.config/opencode/AGENTS.md` (`--rules`)                    |
| Cross-tool `agents`         | `.agents-plugin/{skills,ycc-shared}/`                                                  | `~/.agents/skills/`, `~/.agents/ycc-shared/`                                                               |
| Claude                      | Source plugin `ycc/`, listed in `.claude-plugin/marketplace.json`                      | `claude plugin install ycc@ycc` (via `install.sh`)                                                         |
| Claude native add-ons       | `packages/claude/` MCP, hooks, dependency bundle                                       | Listed in root `.claude-plugin/marketplace.json`; `install.sh` installs them via `claude plugin`           |
| Cursor native packages      | `packages/cursor/{ycc,ycc-rules,ycc-mcp,ycc-hooks}/`                                   | Listed in root `.cursor-plugin/marketplace.json`; installed in Cursor's `/plugins`                         |
| OMP native packages         | `packages/omp/{ycc,ycc-mcp,ycc-rules}/`; listed in root `.omp-plugin/marketplace.json` | `omp plugin install <pkg>@ycc`, or `install.sh install --target omp` (user or `--project` scope)           |
| Antigravity (experimental)  | `packages/antigravity/{ycc,ycc-mcp,ycc-rules}/`                                        | `~/.gemini/config/plugins/` via `install.sh install --target antigravity` (`agy plugin install` or copy)   |
| Muse Code                   | `packages/muse/{ycc,ycc-mcp,ycc-rules}/`                                               | Owned copies in `~/.local/share/ycc/muse/` via `install.sh install --target muse` (`muse plugins install`) |

- The `agents` target is skills-only; never write `~/.agents/plugins/` (owned by Codex).
- Codex local mode syncs custom agents from `.codex-plugin/agents/` to `~/.codex/agents/`.
- For opencode, `--settings --global` merges `~/.config/opencode/opencode.json`.
- Pi currently generates skills under `packages/pi/ycc/skills/`.
  `./scripts/sync.sh --only pi` generates them, and `./scripts/validate.sh --only packages`
  checks their drift. `install.sh` has no `pi` target.
- Project rules here are not user-global plugin rules. opencode's generated `AGENTS.md`
  comes from `ycc/settings/rules/CLAUDE.md`, never this repository's root rules.

## Testing Changes

- After changing `ycc/skills/` or `ycc/agents/`, run both before declaring done:
  `./scripts/sync.sh` (regenerate all bundles) and `./scripts/validate.sh` (CI validators).
- For other generated sources/generators, regenerate their affected targets and validate
  them. Use `./scripts/sync.sh --help` and `./scripts/validate.sh --help` to list scoped targets.
  Run the full checks above after changing skills or agents.
- For `ycc/` changes, validate `.claude-plugin/marketplace.json` and
  `ycc/.claude-plugin/plugin.json` with `python3 -m json.tool`, check plugin-root references
  resolve, and ensure shell helpers remain executable. Test changed skills/agents live in
  the relevant runtime when permitted; report skipped runtime checks honestly.
- There is no `npm test` or npm build target. Validation lives in `scripts/validate.sh`;
  run the relevant `scripts/test_*` / `scripts/test-*` suites for changed behavior.

| Command                                                       | Purpose                                                             |
| ------------------------------------------------------------- | ------------------------------------------------------------------- |
| `./scripts/sync.sh`                                           | Regenerate compatibility bundles and inventory                      |
| `./scripts/validate.sh`                                       | Run every validate.sh target. CI runs it after `npm run lint`.      |
| `./scripts/sync.sh --only claude`                             | Regenerate native Claude packages                                   |
| `./scripts/validate.sh --only claude,claude-native,packages`  | Generator, native policy, parity, optional CLI validation           |
| `./scripts/sync.sh --only cursor`                             | Regenerate native Cursor packages and the settings input            |
| `./scripts/validate.sh --only cursor,cursor-native,packages`  | Cursor content, generator, native policy fixtures, parity           |
| `./scripts/validate.sh --only codex,codex-native,packages`    | Codex content, native packages, policy fixtures, parity             |
| `./scripts/sync.sh --only omp`                                | Regenerate OMP skills, agents, commands, manifests (`packages/omp`) |
| `./scripts/validate.sh --only omp`                            | OMP drift, policy, catalog/lockstep/closure, golden tests           |
| `./scripts/sync.sh --only antigravity`                        | Regenerate Antigravity plugins (`packages/antigravity`)             |
| `./scripts/validate.sh --only antigravity`                    | Antigravity drift, generator and installer tests                    |
| `./scripts/sync.sh --only muse`                               | Regenerate Muse Code plugins (`packages/muse`)                      |
| `./scripts/validate.sh --only muse`                           | Muse drift, generator, live `muse plugins validate`, installer      |
| `./scripts/validate.sh --only practices`                      | Authoring ratchet, including `.claude/rules` `paths` frontmatter    |
| `./scripts/validate.sh --only types`                          | `mypy --strict` over pyproject.toml `[tool.mypy]` files             |
| `python3 scripts/test_validate_practices.py`                  | Authoring-validator regression tests                                |
| `./scripts/install-shellcheck.sh`                             | Install the pinned ShellCheck matching CI                           |
| `npm run lint` / `npm run lint:modified` / `npm run lint:fix` | Python, shell, and Markdown lint / changed files / fixes            |
| `npm run format` / `npm run format:modified`                  | Python + docs formatting / changed files                            |

## MUST / MUST NOT

- **Secrets**: Never commit `.env`, `.env.encrypted`, tokens, or API keys.
- **Issues**: Use YAML form templates under `.github/ISSUE_TEMPLATE/` when present.
  Never create title-only or template-bypass issues. If CLI forms fail, mirror the
  form fields via tooling/API and apply the correct taxonomy labels.
- **Pull requests**: Follow `.github/pull_request_template.md`, include an Evidence
  section (see the PR template), link the issue (`Closes #…`), and label using
  `.github/labels.md` (`type:`, `area:`, `priority:`, `status:`). Never invent ad-hoc labels.
- **Commits**: Use Conventional Commits 1.0.0 (`feat|fix|docs|refactor|perf|test|build|ci|chore(scope): …`).
  Files under `docs/plans`, `docs/research`, or `docs/internal` must use `docs(internal): …`.
  Prefer `chore(…): …` for other non-user-facing churn.
- **Modularity & reuse**: Decompose into small, cohesive units with minimal cross-module
  coupling. Avoid copy-paste duplication; extract shared logic into `ycc/skills/_shared/`.

## Worktrees

- Default to a git worktree for non-trivial work.
- ycc skill-managed worktrees default to the roots below. See the
  [worktree strategy](ycc/skills/_shared/references/worktree-strategy.md) for native harness placement.

  | Agent       | Worktree root                         |
  | ----------- | ------------------------------------- |
  | Claude      | `<repo-root>/.claude/worktrees/`      |
  | opencode    | `<repo-root>/.opencode/worktrees/`    |
  | Codex       | `<repo-root>/.codex/worktrees/`       |
  | Cursor      | `<repo-root>/.cursor/worktrees/`      |
  | OMP         | `<repo-root>/.omp/worktrees/`         |
  | Antigravity | `<repo-root>/.antigravity/worktrees/` |
  | Muse        | `<repo-root>/.muse/worktrees/`        |

- The portable `agents` bundle selects its worktree root by runtime and falls back to
  `<repo-root>/.agents/worktrees/`.
- Each worktree is named `<repo>-<branch-or-feature>/`; the out-of-repo
  `~/.claude-worktrees/` rule is retired (legacy worktrees are left in place).
- `YCC_WORKTREE_ROOT` overrides the root; keep the active root gitignored.

## Branching & releases

[`RELEASING.md`](RELEASING.md) is the source of truth for branches and releases. Branch
off `main` and PR back into it; every release is tagged from `main`. Never merge one
long-lived branch into another to sync it.

- Decide the target release before branching. Preserve the machine-readable release
  state and its generated table; update them with the release-state helper, not by hand.
- A maintainer approves each release once; after that, agents may tag, publish and cut
  it. Follow the release preparation and publication workflow in `RELEASING.md`.
