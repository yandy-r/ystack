# shellcheck shell=bash
# antigravity.sh — the Google Antigravity target (App, IDE and the agy CLI):
# implements the per-target contract that install.sh dispatches through (see
# scripts/lib/install/steps.sh):
#   antigravity_valid_steps, antigravity_intent_steps <intent>,
#   antigravity_config_groups, antigravity_supports_repo_mode,
#   sync_antigravity_target, remove_antigravity_target
# plus the optional hooks the generic shell calls when they exist:
#   antigravity_dry_run_steps, antigravity_in_all, antigravity_all_skip_reason,
#   antigravity_repo_mode_hint
#
# Sourced by install.sh (never run directly); inherits SCRIPT_DIR and the
# shared helpers from core.sh / steps.sh. The steps it shares with muse live in
# targets/owned-copy.sh; this file holds only what is Antigravity's own.
#
# The generated plugins under packages/antigravity/ (ycc, ycc-mcp, ycc-rules)
# land in ~/.gemini/config/plugins/, the global folder the App, IDE and CLI all
# read. scripts/antigravity_install.py owns every agy call, the ownership record
# and the dry-run previews: with agy on PATH it runs 'agy plugin install <path>'
# / 'agy plugin uninstall <name>', else it places an owned copy. The opt-in
# 'rules' step links the shared ycc AGENTS.md to ~/.gemini/config/AGENTS.md.
# Skills reach their helpers by absolute global paths, so there is no project
# scope (no antigravity_project_steps): --project is rejected by preflight.

# shellcheck source=scripts/lib/install/targets/owned-copy.sh
source "${SCRIPT_DIR}/scripts/lib/install/targets/owned-copy.sh"

antigravity_label() { echo "Antigravity"; }

antigravity_valid_steps() { owned_copy_valid_steps; }

# antigravity_dry_run_steps — every step previews itself under --dry-run.
antigravity_dry_run_steps() { antigravity_valid_steps; }

antigravity_intent_steps() { owned_copy_intent_steps "$1"; }

# antigravity_config_groups — no managed config file: settings.json carries no
# ycc-managed keys, and hooks are Claude-specific.
antigravity_config_groups() { echo ""; }

# antigravity_supports_repo_mode — Antigravity documents no subdirectory
# install from a GitHub repository and publishes no marketplace format.
antigravity_supports_repo_mode() { return 1; }
antigravity_repo_mode_hint() { echo "antigravity installs the local packages/antigravity plugins (no published marketplace format)"; }

# antigravity_config_dir — the global folder shared by the App, IDE and CLI.
antigravity_config_dir() { echo "${YCC_ANTIGRAVITY_CONFIG_DIR:-${HOME}/.gemini/config}"; }

# antigravity_in_all — 'all' includes antigravity only where it is installed:
# agy on PATH, or an existing Antigravity config folder.
antigravity_in_all() {
    command -v agy >/dev/null 2>&1 || [[ -d "$(antigravity_config_dir)" ]]
}
antigravity_all_skip_reason() { echo "needs agy on PATH or an existing $(antigravity_config_dir)"; }

# antigravity_owns_mcp_package — true when ycc's ownership record lists ycc-mcp.
antigravity_owns_mcp_package() {
    python3 "$(owned_copy_helper antigravity)" owned --packages ycc-mcp >/dev/null 2>&1
}

# antigravity_remove_mcp_package — remove only the ycc-owned ycc-mcp plugin.
antigravity_remove_mcp_package() { owned_copy_run_install antigravity remove ycc-mcp; }

sync_antigravity_target() { owned_copy_sync antigravity; }
remove_antigravity_target() { owned_copy_remove antigravity; }
