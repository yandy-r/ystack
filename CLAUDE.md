@AGENTS.md

# Claude-specific repository notes

- Invoke public skills as `/ycc:{skill}` and agents as
  `subagent_type: "ycc:{agent}"`. `user-invocable: false` hides passive skills from
  the slash menu.
- `./install.sh install --target claude` defaults to `--mode local`, which
  registers this checkout as a directory marketplace. Claude loads `ycc` in place.
  After editing `ycc/`, run `/reload-plugins` and check that the `ycc:` skills and
  agents are available. `--mode repo` registers the upstream GitHub marketplace.
- `${CLAUDE_PLUGIN_ROOT}` resolves to the loaded plugin's root. For the local
  `ycc@ycc` install, that is this checkout's `ycc/`. Skills use
  `${CLAUDE_PLUGIN_ROOT}/skills/{skill}/…`, and shared helpers use
  `${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/{name}.sh`.
- Claude mods live at `ycc/mods/<name>/`, each a complete plugin with a
  `hooks/hooks.json` `modules` entry. Their separate marketplace is
  `ycc/mods/.claude-plugin/marketplace.json` (`ycc-mods`), the deliberate exception
  to the single workflow-plugin rule. Generators do not read mods.
  `./install.sh sync --target claude --intent mods` installs them from the checkout.
  Validate with `./scripts/validate.sh --only mods`. See the [mods guide](ycc/mods/README.md).

<!-- Canonical branching and release policy lives in AGENTS.md (imported above). -->
