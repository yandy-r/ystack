# shellcheck shell=bash
# muse.sh — the Muse Code target (Meta's `muse` terminal coding agent):
# implements the per-target contract that install.sh dispatches through (see
# scripts/lib/install/steps.sh):
#   muse_valid_steps, muse_intent_steps <intent>, muse_config_groups,
#   muse_supports_repo_mode, sync_muse_target, remove_muse_target
# plus the optional hooks the generic shell calls when they exist:
#   muse_dry_run_steps, muse_in_all, muse_all_skip_reason, muse_repo_mode_hint
#
# Sourced by install.sh (never run directly); inherits SCRIPT_DIR and the
# shared helpers from core.sh / steps.sh. The steps it shares with antigravity
# live in targets/owned-copy.sh; this file holds only what is Muse's own.
#
# The generated plugins under packages/muse/ (ycc, ycc-mcp, ycc-rules) are copied to the
# ycc-owned folder ~/.local/share/ycc/muse/ and registered from there with
# 'muse plugins install <copy> --scope user', then approved so the ycc agents
# and MCP servers leave Muse's review queue. scripts/muse_install.py owns every
# muse call, the ownership record and the dry-run previews. The opt-in 'rules'
# step links the shared ycc AGENTS.md to Muse's user rules file
# ($XDG_CONFIG_HOME/muse/AGENTS.md). With --project, base registers the plugins
# at Muse's project scope ('--scope project'), then runs Muse's workspace-trust
# step for the project root; the owned copies (which the
# skills' helper paths name) stay in the user's data folder either way.

# shellcheck source=scripts/lib/install/targets/owned-copy.sh
source "${SCRIPT_DIR}/scripts/lib/install/targets/owned-copy.sh"

muse_label() { echo "Muse"; }

# muse_project_steps — steps that honour --project. rules stays user scope:
# project rules are the repository's own AGENTS.md, which ycc never writes.
muse_project_steps() { echo "base,mcp"; }

muse_valid_steps() { owned_copy_valid_steps; }

# muse_dry_run_steps — every step previews itself under --dry-run.
muse_dry_run_steps() { muse_valid_steps; }

# muse_intent_steps <intent> — Muse lists each skill as /ycc:<name>.
muse_intent_steps() { owned_copy_intent_steps "$1"; }

# muse_config_groups — no managed config file: Muse's settings.json carries no
# ycc-managed keys (MCP servers ship in the ycc-mcp plugin), and hooks are
# Claude-specific (Muse has no WorktreeCreate event).
muse_config_groups() { echo ""; }

# muse_supports_repo_mode — the only marketplace file Muse reads at a repo root
# is .agents/plugins/marketplace.json, which this repository owns for Codex.
muse_supports_repo_mode() { return 1; }
muse_repo_mode_hint() { echo "muse installs the local packages/muse plugins (the repo's .agents/plugins catalog belongs to Codex)"; }

# muse_config_dir — Muse's config root (holds settings.json and AGENTS.md).
muse_config_dir() { echo "${YCC_MUSE_CONFIG_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/muse}"; }

muse_bin() { echo "${YCC_MUSE_BIN:-muse}"; }

# muse_in_all — 'all' includes muse only where it is installed.
muse_in_all() { command -v "$(muse_bin)" >/dev/null 2>&1; }
muse_all_skip_reason() { echo "needs muse on PATH"; }

# muse_helper_args — remove honours the scope too, so --project never takes a
# user-scope install. A project install also runs Muse's workspace-trust step
# for the project root (muse_install.py trust_project): it reports trust, and
# records it only with YCC_MUSE_TRUST_PROJECT=1; remove leaves trust alone.
muse_helper_args() {
    if [[ "${SCOPE:-}" == "project" ]]; then
        printf '%s\n' --scope project --project-root "$(project_root)"
    fi
}

# muse_owns_mcp_package — true when ycc's ownership record lists ycc-mcp at
# this run's scope, so a project run never retires a user-scope copy.
muse_owns_mcp_package() {
    local scope=user
    [[ "${SCOPE:-}" == "project" ]] && scope=project
    python3 "$(owned_copy_helper muse)" owned --packages ycc-mcp --scope "${scope}" >/dev/null 2>&1
}

# muse_remove_mcp_package — remove only the ycc-owned ycc-mcp plugin.
muse_remove_mcp_package() { owned_copy_run_install muse remove ycc-mcp; }

sync_muse_target() { owned_copy_sync muse; }
remove_muse_target() { owned_copy_remove muse; }
