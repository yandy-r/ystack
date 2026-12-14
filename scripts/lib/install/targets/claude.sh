# shellcheck shell=bash
# claude.sh — the Claude target: implements the per-target contract that install.sh
# dispatches through (see scripts/lib/install/steps.sh):
#   claude_valid_steps, claude_intent_steps <intent>, claude_config_groups,
#   claude_supports_repo_mode, sync_claude_target, remove_claude_target
# plus the optional project-scope hooks: claude_project_groups (settings),
# claude_settings_global_dest, claude_settings_file.
#
# Sourced by install.sh (never run directly); inherits SCRIPT_DIR and the
# shared helpers from core.sh / steps.sh / bundle.sh. The mods step lives in
# claude-mods.sh.

# shellcheck source=scripts/lib/install/targets/claude-mods.sh
source "${SCRIPT_DIR}/scripts/lib/install/targets/claude-mods.sh"

# claude_valid_steps — comma-separated steps Claude accepts for --only.
claude_valid_steps() { echo "base,settings,rules,mcp,hooks,mods"; }

# claude_dry_run_steps — base previews its 'claude plugin' calls in both
# directions; mods still needs its CLI and keeps the skip notice.
claude_dry_run_steps() { echo "base,mcp,settings,rules,hooks"; }

# claude_intent_steps <intent> — steps <intent> maps to; empty means no-op.
claude_intent_steps() {
    case "$1" in
        # skills/agents/commands ship only inside the native ycc plugin.
        base|skills|agents|commands) echo "base" ;;
        settings|rules|mcp|hooks) echo "$1" ;;
        # Claude plugin enablement is pure settings.json state (enabledPlugins,
        # extraKnownMarketplaces). Add 'base' explicitly to also run the CLI's
        # marketplace registration, which needs network access.
        plugins) echo "settings" ;;
        # Mods install from the ycc-mods marketplace via the claude CLI.
        mods) echo "mods" ;;
        *) echo "" ;;
    esac
}

# claude_config_groups — default managed config groups for settings.json.
# The intent filter (and its order) lives in config_groups_for_target.
claude_config_groups() { echo "settings,plugins"; }

# claude_project_steps — steps an explicit --project opts into (YAN-221). base
# stays user scope by default: a ycc install is usually machine-wide, so only
# --project installs ycc@ycc for one project (claude_plugin_step). Package
# installs stay global, as for mcp and hooks.
claude_project_steps() { [[ -n "${PACKAGE:-}" ]] || echo "base"; }

# claude_project_groups — settings-file config groups mergeable at project
# scope (<project>/.claude/settings.json): 'settings' through the helper's
# settings-project allowlist (preference keys; no statusLine, permissions,
# skip*PermissionPrompt). 'plugins' is opt-in (YAN-1730): only an explicit
# --project run that asks for it (--intent plugins or --plugins) merges the
# plugins-project group, narrowed by claude_project_entries.
claude_project_groups() {
    if [[ "${SCOPE:-}" == "project" ]] && { intent_requested plugins || has_selection plugins; }; then
        echo "settings,plugins"
    else
        echo "settings"
    fi
}

# claude_project_entries <group> <selected csv> — the project-safe entries of
# <group> (core.sh config_group_selection). Returns 1 for a group it does not
# narrow. For plugins: the selected names (when none were selected, every
# shipped name plus every name the project file's ownership state records)
# minus every ycc@... plugin, so the project file never collides with
# the ycc marketplace declaration the native ycc packages write at project
# scope through the claude CLI (claude_project_install_plugin).
claude_project_entries() {
    [[ "$1" == plugins ]] || return 1
    local name
    local -a names=() keep=() dropped=()
    if [[ -n "$2" ]]; then
        IFS=',' read -r -a names <<< "$2"
    else
        # Every shipped name plus every name this project file records, so a
        # plugin the repo dropped is still taken back.
        mapfile -t names < <({
            plugins_names claude
            python3 "${CONFIG_MERGE_HELPER}" --profile claude-settings \
                --source "${SCRIPT_DIR}/ycc/settings/settings.json" \
                --destination "$(claude_settings_file)" --groups plugins-project --list-owned-entries
        } | awk 'NF && !seen[$0]++')
    fi
    for name in "${names[@]}"; do
        [[ -n "${name}" ]] || continue
        if [[ "${name}" == *@ycc ]]; then dropped+=("${name}"); else keep+=("${name}"); fi
    done
    if [[ ${#dropped[@]} -gt 0 && -n "$2" ]]; then
        warn "claude: ${dropped[*]} not merged at project scope: the ycc marketplace there belongs to the native ycc packages (install ycc with --only base, adding --project for this project only; ycc-mcp and ycc-hooks with --intent mcp,hooks --project)" >&2
    fi
    local IFS=','
    echo "${keep[*]:-}"
}

# claude_settings_global_dest — the user-scope settings file (legacy-hint
# target and the default-scope skip destination).
claude_settings_global_dest() { echo "${HOME}/.claude/settings.json"; }

# claude_settings_file — the settings destination for the current scope:
# project <root>/.claude/settings.json, global ~/.claude/settings.json.
claude_settings_file() {
    if [[ "$(step_scope claude settings)" == "project" ]]; then
        echo "$(project_root)/.claude/settings.json"
    else
        echo "${HOME}/.claude/settings.json"
    fi
}

claude_supports_repo_mode() { return 0; }

# claude_marketplace_source — local checkout or upstream source for ycc.
claude_marketplace_source() {
    if [[ "${1:-${MODE:-local}}" == "local" ]]; then
        realpath "${SCRIPT_DIR}"
    else
        echo "yandy-r/ystack"
    fi
}

# claude_marketplace_declaration <root> [skip-user|only-user] — where a ycc
# marketplace declaration is visible to this project. Declarations, not the
# machine-wide marketplace registration, decide reuse: the CLI's `marketplace
# list` reports every marketplace registered on the machine, including one
# another project declared in its own settings.local.json, so trusting it would
# let a remove in that other project retract this project's plugin. Prints
# "<status>:<scope><US><source><US><exact>" (US = \x1f) — status declared or
# undeclared; <source> is the `marketplace add` argument that rebuilds the
# declared source and is empty for any shape the CLI would not keep verbatim:
# github repo[#ref], a normalised absolute directory path, or a git url ending
# in .git (https, http or git@) with an optional ref. <exact> is 1 when the
# entry holds nothing but that source, so `marketplace add <source>` would
# reproduce its content (the CLI may still reorder keys and re-indent the file;
# extra keys such as autoUpdate, and anything else
# the CLI rewrites, are lost by an add). An unreadable file counts as
# undeclared (adding is then guarded by the registration check). Scopes: user,
# project, local; "skip-user" ignores the user file, "only-user" reads only it.
claude_marketplace_declaration() {
    python3 - "${HOME}/.claude/settings.json" "${1}/.claude/settings.json" \
        "${1}/.claude/settings.local.json" "${2:-}" <<'PY'
import json
import os
import pathlib
import re
import sys


def source_arg(declaration):
    source = declaration.get("source") if isinstance(declaration, dict) else None
    if not isinstance(source, dict) or not isinstance(source.get("source"), str):
        return ""
    kind, ref = source["source"], source.get("ref")
    if ref is not None and not (isinstance(ref, str) and ref and "#" not in ref):
        return ""
    suffix = f"#{ref}" if ref else ""
    keys = set(source) - {"ref"}
    if kind == "github" and keys == {"source", "repo"} and isinstance(source["repo"], str):
        if re.fullmatch(r"[\w.-]+/[\w.-]+", source["repo"]):
            return source["repo"] + suffix
    if kind == "directory" and keys == {"source", "path"} and ref is None:
        path = source["path"]
        if isinstance(path, str) and os.path.isabs(path) and os.path.normpath(path) == path:
            return path
    if kind == "git" and keys == {"source", "url"} and isinstance(source["url"], str):
        url = source["url"]
        if re.fullmatch(r"(https?://|git@)[^#\s]+\.git", url):
            return url + suffix
    return ""


mode = sys.argv[4]
for scope, name in zip(("user", "project", "local"), sys.argv[1:4]):
    if mode == "skip-user" and scope == "user":
        continue
    if mode == "only-user" and scope != "user":
        continue
    try:
        config = json.loads(pathlib.Path(name).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        continue
    marketplaces = config.get("extraKnownMarketplaces") if isinstance(config, dict) else None
    declaration = marketplaces.get("ycc") if isinstance(marketplaces, dict) else None
    if isinstance(declaration, (dict, str)):
        arg = source_arg(declaration)
        exact = "1" if arg and isinstance(declaration, dict) and set(declaration) == {"source"} else "0"
        print(f"declared:{scope}\x1f{arg}\x1f{exact}")
        sys.exit(0)
print("undeclared:none\x1f\x1f0")
PY
}

# claude_registered_marketplace_source — the machine-wide registration for
# ycc, from `claude plugin marketplace list --json`. Prints "<status>:<source>"
# where status is registered (with a comparable source string; a ref or a
# github subpath is part of it), absent (the list parsed and has no ycc) or
# unknown (unparseable or failed lookup). Only a parsed list can establish
# absence; a failed lookup must never repoint an existing ycc.
claude_registered_marketplace_source() {
    local marketplaces
    marketplaces="$(claude plugin marketplace list --json 2>/dev/null)" || { echo "unknown:"; return; }
    python3 -c '
import json
import sys

try:
    entries = json.load(sys.stdin)
except (ValueError, TypeError):
    entries = None
if not isinstance(entries, list):
    print("unknown:")
    sys.exit(0)
entry = next((e for e in entries if isinstance(e, dict) and e.get("name") == "ycc"), None)
if entry is None:
    print("absent:")
    sys.exit(0)
repo, path, url = entry.get("repo"), entry.get("path"), entry.get("url")
ref, subpath = entry.get("ref"), entry.get("path")
pin = f"#{ref}" if isinstance(ref, str) and ref else ""
if isinstance(repo, str):
    where = f" (path {subpath})" if isinstance(subpath, str) and subpath else ""
    print("registered:repo " + repo + pin + where)
elif isinstance(path, str):
    print("registered:path " + path)
elif isinstance(url, str):
    print("registered:url " + url + pin)
else:
    print("registered:")
' <<< "${marketplaces}"
}

# claude_registered_source_matches — true when the machine-registered ycc
# source is exactly the unpinned source this run would declare: a ref or
# subpath pin makes it a different source, which adding must not repoint.
claude_registered_source_matches() {
    local registration="$1" source_arg
    source_arg="$(claude_marketplace_source)"
    case "${registration}" in
        "registered:repo yandy-r/ystack") [[ "${source_arg}" == "yandy-r/ystack" ]] ;;
        "registered:path ${source_arg}") return 0 ;;
        *) return 1 ;;
    esac
}

# claude_marketplace_add <source> <scope> — `marketplace add`, guarded: a CLI
# rejection (a source mismatch with the user declaration, a clone failure, ...)
# warns with the CLI's reason line and returns non-zero so the caller skips the
# plugin install instead of aborting the run.
claude_marketplace_add() {
    local source="$1" scope="$2" out rc=0 reason
    info "Running: claude plugin marketplace add ${source} --scope ${scope}"
    out="$(claude plugin marketplace add "${source}" --scope "${scope}" 2>&1)" || rc=$?
    [[ -n "${out}" ]] && printf '%s\n' "${out}"
    [[ ${rc} -eq 0 ]] && return 0
    reason="$(printf '%s\n' "${out}" | sed '/^[[:space:]]*$/d' | tail -n 1)"
    warn "claude plugin marketplace add ${source} --scope ${scope} failed${reason:+: ${reason}}"
    warn "Skipped the plugin install. Run 'claude plugin marketplace add <source> --scope ${scope}' yourself, or rerun with --global"
    return 1
}

# claude_project_install_plugin <plugin> — enable a native package in this
# project. A visible project/local declaration always wins (never repointed,
# never duplicated); otherwise the machine registration decides whether adding
# the declaration at this scope would repoint something. The CLI never
# creates a registration from a declaration alone, and `marketplace add`
# rewrites the declaration it writes from its arguments, so with no
# registration:
#   - a project/local declaration is re-added from its own source and scope
#     only when that reproduces it exactly (the entry holds just `source`, and
#     the source survives the CLI verbatim); anything else is warned about and
#     skipped rather than rewritten;
#   - a user-scope declaration is not a registration, but the CLI insists a
#     project/local add match it (directory sources aside). Local mode adds the
#     checkout directory, which the CLI always accepts; repo mode adds the user
#     declaration's own source at project scope when it can be rebuilt (the
#     user file stays untouched) and otherwise skips the install.
claude_project_install_plugin() {
    local plugin="$1" root declaration_line declaration declared_source declared_exact registration
    local user_declared=0 user_source="" source_arg marketplace_scope declared_file
    root="$(project_root)"
    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        marketplace_scope=project
        [[ "${MODE:-local}" != local ]] || marketplace_scope=local
        dry_run_note "run:" "claude plugin marketplace add $(claude_marketplace_source) --scope ${marketplace_scope} (if registration is needed)"
        dry_run_note "run:" "claude plugin install ${plugin}@ycc --scope project"
        return 0
    fi
    require_claude_cli
    command -v python3 >/dev/null 2>&1 || { err "python3 is required but not found"; exit 1; }
    (
        cd "${root}" || exit 1
        declaration_line="$(claude_marketplace_declaration "${root}")"
        registration="$(claude_registered_marketplace_source)"
        IFS=$'\x1f' read -r declaration declared_source declared_exact <<< "${declaration_line}"
        if [[ "${registration}" == absent:* && "${declaration}" == declared:user ]]; then
            user_declared=1
            user_source="${declared_source}"
            declaration_line="$(claude_marketplace_declaration "${root}" skip-user)"
            IFS=$'\x1f' read -r declaration declared_source declared_exact <<< "${declaration_line}"
        fi
        case "${registration}" in
            registered:*)
                if [[ "${declaration}" == undeclared:* ]] \
                    && ! claude_registered_source_matches "${registration}"; then
                    warn "The ycc marketplace is registered from a different source (${registration#registered:}); declaring it here would repoint it"
                    warn "Skipped the plugin install. Declare ycc for this project yourself, or rerun with --global"
                    exit 0
                fi
                ;;
            unknown:*)
                if [[ "${declaration}" == undeclared:* ]]; then
                    warn "The marketplace list could not be read; no marketplace is added because adding could repoint an existing ycc marketplace"
                    warn "Skipped the plugin install. Declare ycc for this project yourself, or rerun with --global"
                    exit 0
                fi
                ;;
        esac
        if [[ "${declaration}" == undeclared:* ]]; then
            # Nothing declares ycc for this project and the guards above
            # excluded a foreign registration, so adding at the mode's scope
            # repoints nothing.
            marketplace_scope=project
            [[ "${MODE:-local}" == "local" ]] && marketplace_scope=local
            source_arg="$(claude_marketplace_source)"
            if [[ ${user_declared} -eq 1 && "${marketplace_scope}" == "project" ]]; then
                # The CLI rejects a non-directory add that differs from the
                # user declaration, and a project file must stay portable, so
                # the user declaration's own source is the only usable one.
                if [[ -z "${user_source}" || "${user_source}" == /* ]]; then
                    warn "ycc is declared in ~/.claude/settings.json but not registered on this machine, and that declaration has no source this installer can add at project scope without the CLI rejecting it or writing a machine path into the project"
                    warn "Skipped the plugin install. Run 'claude plugin marketplace add <source> --scope project' with that declaration's source yourself, or rerun with --global"
                    exit 0
                fi
                source_arg="${user_source}"
            fi
            claude_marketplace_add "${source_arg}" "${marketplace_scope}" || exit 0
        elif [[ "${registration}" == absent:* ]]; then
            # The machine registration is gone (another project's remove, or a
            # fresh clone) while this project still declares ycc. Re-register
            # from the declaration's own scope and source, but only when that
            # add reproduces the declaration exactly.
            marketplace_scope="${declaration#declared:}"
            declared_file=".claude/settings.json"
            [[ "${marketplace_scope}" == "local" ]] && declared_file=".claude/settings.local.json"
            if [[ ${user_declared} -eq 1 && "${declared_exact}" == "1" && "${declared_source}" != /* \
                && "${user_source}" != "${declared_source}" ]]; then
                warn "ycc is declared in ${declared_file} but not registered on this machine, and ~/.claude/settings.json declares a different ycc source; the CLI would reject the add"
                warn "Skipped the plugin install. Align the two declarations, or rerun with --global"
                exit 0
            fi
            if [[ "${declared_exact}" != "1" ]]; then
                warn "ycc is declared in ${declared_file} but not registered on this machine; re-registering would rewrite that declaration"
                if [[ -n "${declared_source}" ]]; then
                    warn "Skipped the plugin install. Register ycc yourself (note: 'claude plugin marketplace add ${declared_source} --scope ${marketplace_scope}' would drop the declaration's other keys), or rerun with --global"
                else
                    warn "Skipped the plugin install. Register ycc yourself with claude plugin marketplace add <source> --scope ${marketplace_scope}, or rerun with --global"
                fi
                exit 0
            fi
            claude_marketplace_add "${declared_source}" "${marketplace_scope}" || exit 0
        else
            info "reusing the ycc marketplace declared in ${declaration#declared:} settings (not repointing it)"
        fi
        info "Running: claude plugin install ${plugin}@ycc --scope project"
        claude plugin install "${plugin}@ycc" --scope project \
            || warn "plugin install returned non-zero — check 'claude plugin list'"
    )
}



# claude_project_remove_plugin <plugin> — retract project enablement; remove
# only declarations the installer could write, once neither project file needs ycc.
claude_project_remove_plugin() {
    local plugin="$1" root actions action
    root="$(project_root)"
    require_claude_cli
    (
        cd "${root}" || exit 1
        run_claude_cli plugin uninstall "${plugin}@ycc" --scope project
    )
    actions="$(python3 - "${root}/.claude" "${plugin}" "$(realpath "${SCRIPT_DIR}")" \
        "${HOME}/.claude/plugins/installed_plugins.json" "$(cd "${root}" && pwd -P)" \
        "${HOME}/.claude/settings.json" <<'PY'
import json
import pathlib
import sys

directory, removed, checkout = pathlib.Path(sys.argv[1]), f"{sys.argv[2]}@ycc", sys.argv[3]
configs = {}
for scope, filename in (("project", "settings.json"), ("local", "settings.local.json")):
    path = directory / filename
    try:
        config = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
        if not isinstance(config, dict):
            raise ValueError("settings must be an object")
    except (OSError, ValueError):
        print(f"keep:{filename} could not be read")
        sys.exit(0)
    configs[scope] = config
others = set()
for config in configs.values():
    enabled = config.get("enabledPlugins")
    if isinstance(enabled, dict):
        others.update(key for key, value in enabled.items()
                      if isinstance(key, str) and key != removed and key.endswith("@ycc") and value is True)
if others:
    print("keep:other ycc plugins are still enabled: " + ", ".join(sorted(others)))
    sys.exit(0)
# Removing a declaration drops the CLI's machine-wide registration, which
# disables every other install from it (other projects, user scope) even
# when they declare ycc themselves. Keep it while any other install remains.
registry, project = pathlib.Path(sys.argv[4]), sys.argv[5]
try:
    installs = json.loads(registry.read_text(encoding="utf-8")).get("plugins") if registry.exists() else {}
except (OSError, ValueError, AttributeError):
    print("keep:the plugin registry could not be read")
    sys.exit(0)
elsewhere = set()
for key, entries in (installs or {}).items():
    if not (isinstance(key, str) and key.endswith("@ycc") and isinstance(entries, list)):
        continue
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        if key == removed and entry.get("scope") == "project" and entry.get("projectPath") == project:
            continue
        where = entry.get("projectPath") or entry.get("scope") or "unknown scope"
        elsewhere.add(f"{key} ({where})")
if elsewhere:
    print("keep:other ycc installs still use it: " + ", ".join(sorted(elsewhere)))
    sys.exit(0)
for scope, config in configs.items():
    marketplaces = config.get("extraKnownMarketplaces")
    declaration = marketplaces.get("ycc") if isinstance(marketplaces, dict) else None
    # Owned only on the exact shape the installer writes (via the CLI): a
    # local directory declaration pointing at this checkout, or the upstream
    # github repo — unpinned, or pinned exactly as the user declaration that
    # repo mode copies. Other pins, paths, urls and forks are the user's.
    if scope == "local":
        owned = declaration == {"source": {"source": "directory", "path": checkout}}
    else:
        upstream = {"source": "github", "repo": "yandy-r/ystack"}
        try:
            user = json.loads(pathlib.Path(sys.argv[6]).read_text(encoding="utf-8"))
            user_source = user["extraKnownMarketplaces"]["ycc"]["source"]
        except (OSError, ValueError, KeyError, TypeError):
            user_source = None
        copied = (isinstance(user_source, dict) and user_source.get("source") == "github"
                  and user_source.get("repo") == "yandy-r/ystack" and set(user_source) <= {"source", "repo", "ref"})
        owned = declaration == {"source": upstream} or (copied and declaration == {"source": user_source})
    if owned:
        print(f"remove:{scope}")
    elif declaration is not None:
        print(f"keep:{scope} ycc marketplace source does not match the installer source")
if not any(isinstance(config.get("extraKnownMarketplaces"), dict)
           and "ycc" in config["extraKnownMarketplaces"] for config in configs.values()):
    print("keep:no project or local ycc marketplace declaration")
PY
)"
    while IFS= read -r action; do
        if [[ "${action}" == remove:* ]]; then
            (
                cd "${root}" || exit 1
                run_claude_cli plugin marketplace remove ycc --scope "${action#remove:}"
            )
        else
            info "kept the ycc marketplace: ${action#keep:}"
        fi
    done <<< "${actions}"
}

# claude_step_selected <step> — whether the current selection runs <step>,
# without letting intent/package mapping leak out of preflight.
claude_step_selected() {
    (
        if [[ -n "${PACKAGE:-}" ]]; then
            package_configure_steps "$(package_steps_csv claude)"
        elif [[ ${#INTENTS[@]} -gt 0 ]]; then
            configure_intents_for_target claude >/dev/null
        fi
        step_enabled "$1"
    )
}

# claude_plugin_unavailable_reason <step> — why the plugin behind <step>
# (base → ycc, mcp → ycc-mcp, hooks → ycc-hooks) cannot run at its scope. Project
# scope needs a project directory; ycc-hooks also needs Claude Code 2.1.300+.
# Empty means the step can run.
claude_plugin_unavailable_reason() {
    local step="$1" reason
    if [[ "$(step_scope claude "${step}")" == "project" ]]; then
        reason="$(project_home_conflict "claude project scope")"
        if [[ -n "${reason}" ]]; then
            echo "${reason}"
            return
        fi
    fi
    if ! command -v claude >/dev/null 2>&1; then
        echo "'claude' CLI is required but not found in PATH"
        return
    fi
    [[ "${step}" == hooks && "${DRY_RUN:-0}" != "1" ]] || return 0
    local version major minor patch
    version="$(claude --version 2>/dev/null)" || version=""
    version="${version%%[[:space:]]*}"
    if [[ "${version}" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
        major="${BASH_REMATCH[1]}"
        minor="${BASH_REMATCH[2]}"
        patch="${BASH_REMATCH[3]}"
        if ((10#${major} < 2 || (10#${major} == 2 && (10#${minor} < 1 || (10#${minor} == 1 && 10#${patch} < 300))))); then
            echo "ycc-hooks needs Claude Code 2.1.300 or later (found ${version})"
        fi
    fi
    return 0
}

# claude_preflight — reject an unavailable mcp/hooks plugin step, or a
# project-scope base, when Claude was explicitly selected (all-target runs skip
# the step with a warning).
claude_preflight() {
    [[ "${TARGET}" == "all" ]] && return 0
    local step reason
    for step in base mcp hooks; do
        claude_step_selected "${step}" || continue
        [[ "${step}" != base || "$(step_scope claude base)" == "project" ]] || continue
        reason="$(claude_plugin_unavailable_reason "${step}")"
        if [[ -n "${reason}" ]]; then
            err "${reason}"
            exit 1
        fi
    done
}

# ---------------------------------------------------------------------------
# Claude marketplace — registers ycc as a marketplace via the canonical CLI:
#
#   local mode:  claude plugin marketplace add <repo-path>            --scope user
#   repo  mode:  claude plugin marketplace add yandy-r/ystack --scope user
#                followed by:
#                claude plugin install ycc@ycc --scope user
#
# CLI source form (verified via `claude plugin marketplace add --help`):
#   "Add a marketplace from a URL, path, or GitHub repo" — the
#   <owner>/<repo> slug is accepted directly for repo mode.
# ---------------------------------------------------------------------------
register_claude_marketplace() {
    local mode="${1:-local}"
    if [[ ! "$mode" =~ ^(local|repo)$ ]]; then
        err "register_claude_marketplace: invalid mode '${mode}' (expected local|repo)"
        exit 1
    fi

    require_claude_cli
    command -v python3 >/dev/null 2>&1 || { err "python3 is required but not found"; exit 1; }
    command -v realpath >/dev/null 2>&1 || { err "realpath is required but not found"; exit 1; }

    local source_arg
    source_arg="$(claude_marketplace_source "${mode}")"

    local settings="${HOME}/.claude/settings.json"

    # Break the symlink safely if it points into this repo (or anywhere).
    # We materialize the current content before the CLI writes to it.
    if [[ -L "${settings}" ]]; then
        local link_target
        link_target="$(readlink -f "${settings}")"
        info "${settings} is a symlink to ${link_target}"
        info "Breaking the symlink before CLI write (protects the committed source file from pollution)"
        local tmp
        tmp="$(mktemp)"
        cat "${settings}" > "${tmp}"
        rm "${settings}"
        mv "${tmp}" "${settings}"
    fi

    # Ensure parent dir exists (fresh $HOME case)
    mkdir -p "$(dirname "${settings}")"

    info "Running: claude plugin marketplace add ${source_arg} --scope user  (mode=${mode})"
    claude plugin marketplace add "${source_arg}" --scope user

    # Cleanup orphans from earlier broken attempts of this installer
    cleanup_claude_local_orphans
}

# claude_user_install_plugin <plugin> — register the ycc marketplace at user
# scope and install <plugin>@ycc there.
claude_user_install_plugin() {
    local plugin="$1"
    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        dry_run_note "run:" "claude plugin marketplace add $(claude_marketplace_source "${MODE:-local}") --scope user"
        dry_run_note "run:" "claude plugin install ${plugin}@ycc --scope user"
        return 0
    fi
    register_claude_marketplace "${MODE:-local}"
    info "Running: claude plugin install ${plugin}@ycc --scope user"
    claude plugin install "${plugin}@ycc" --scope user \
        || warn "plugin install returned non-zero — check 'claude plugin list'"
}

# claude_user_plugin_installed <plugin> — true when Claude's plugin registry
# (~/.claude/plugins/installed_plugins.json) records <plugin>@ycc at user
# scope. Read-only; an unreadable registry counts as not installed.
claude_user_plugin_installed() {
    python3 - "${HOME}/.claude/plugins/installed_plugins.json" "$1@ycc" <<'PY'
import json
import sys
from pathlib import Path

try:
    plugins = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8")).get("plugins")
except (OSError, ValueError, AttributeError):
    sys.exit(1)
entries = plugins.get(sys.argv[2]) if isinstance(plugins, dict) else None
users = [e for e in entries or [] if isinstance(e, dict) and e.get("scope") == "user"]
sys.exit(0 if isinstance(entries, list) and users else 1)
PY
}

# claude_other_ycc_installs — the @ycc installs Claude's plugin registry still
# records apart from the user-scope ycc@ycc, comma-separated (empty when none
# or unreadable). The global base remove keeps the user marketplace while any
# remain, because removing it uninstalls every plugin installed from it.
claude_other_ycc_installs() {
    python3 - "${HOME}/.claude/plugins/installed_plugins.json" <<'PY'
import json
import sys
from pathlib import Path

try:
    plugins = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8")).get("plugins")
except (OSError, ValueError, AttributeError):
    plugins = None
found = []
for key, entries in (plugins if isinstance(plugins, dict) else {}).items():
    if not (isinstance(key, str) and key.endswith("@ycc") and isinstance(entries, list)):
        continue
    for entry in entries:
        if not isinstance(entry, dict) or (key == "ycc@ycc" and entry.get("scope") == "user"):
            continue
        found.append(f"{key} ({entry.get('projectPath') or entry.get('scope') or 'unknown scope'})")
print(", ".join(sorted(set(found))))
PY
}

# claude_global_copy_hint <step> <plugin> — after a project-scope install of
# <plugin> (ycc-mcp for mcp, ycc for base), point at the copy an earlier --global
# (or pre-project-default) install left at user scope, which would load the
# same MCP servers or skills twice. Prints a hint only: user scope is never
# changed here. The project install may have been skipped, failed or only
# previewed, so the hint asks the user to confirm it first. The command names
# this installer's path unless the '${CLI_NAME}' shortcut is on PATH.
claude_global_copy_hint() {
    local step="$1" plugin="$2" what="its MCP servers"
    claude_user_plugin_installed "${plugin}" || return 0
    [[ "${step}" == base ]] && what="its skills and agents"
    local cli="${CLI_NAME:-ycc}"
    command -v "${cli}" >/dev/null 2>&1 || cli="$(printf '%q' "${SCRIPT_DIR}/install.sh")"
    warn "claude: ${plugin}@ycc is also installed at user scope. Once the project install works, remove the user-scope copy so ${what} do not load twice: ${cli} remove --target claude --only ${step} --global"
}

# claude_plugin_step <step> — install or remove the plugin behind <step>
# (base → ycc, mcp → ycc-mcp, hooks → ycc-hooks) at the step's scope: project
# through the guarded project declaration route, user (--global) through the
# user marketplace. An unavailable scope or CLI is warned about and skipped.
# The user-scope base keeps its own route in sync/remove_claude_target.
claude_plugin_step() {
    local step="$1" plugin="ycc-$1" reason
    [[ "${step}" == base ]] && plugin=ycc
    reason="$(claude_plugin_unavailable_reason "${step}")"
    if [[ -n "${reason}" ]]; then
        warn "Skipping Claude ${step}: ${reason}"
        return 0
    fi
    local verb=install
    [[ "${COMMAND}" == remove ]] && verb=uninstall
    if [[ "$(step_scope claude "${step}")" == "project" ]]; then
        printf '\n%sClaude: %s %s@ycc at project scope (%s)%s\n' "${BOLD}" "${verb}" "${plugin}" "$(project_root)" "${NC}"
        if [[ "${verb}" == install ]]; then
            claude_project_install_plugin "${plugin}"
            if [[ "${step}" == mcp || "${step}" == base ]]; then claude_global_copy_hint "${step}" "${plugin}"; fi
        else
            claude_project_remove_plugin "${plugin}"
        fi
    else
        printf '\n%sClaude: %s %s@ycc at user scope%s\n' "${BOLD}" "${verb}" "${plugin}" "${NC}"
        if [[ "${verb}" == install ]]; then
            claude_user_install_plugin "${plugin}"
        else
            run_claude_cli plugin uninstall "${plugin}@ycc" --scope user
        fi
    fi
}

# Remove 'local-ycc-plugins' detritus from earlier (broken) versions of the
# installer that wrote to the wrong files with the wrong schema.
# ponytail: the inline Python here (and in claude-mods.sh) stays inline;
# move it to a tested scripts/*.py helper if it grows or gains branches.
cleanup_claude_local_orphans() {
    local files=("${HOME}/.claude.json" "${HOME}/.claude/settings.local.json")
    local f
    for f in "${files[@]}"; do
        [[ -f "$f" ]] || continue
        python3 - "$f" <<'PY' || true
import json
import sys
from pathlib import Path

p = Path(sys.argv[1])
try:
    data = json.loads(p.read_text(encoding="utf-8"))
except (OSError, json.JSONDecodeError):
    sys.exit(0)
if not isinstance(data, dict):
    sys.exit(0)

changed = False
extras = data.get("extraKnownMarketplaces")
if isinstance(extras, dict) and "local-ycc-plugins" in extras:
    del extras["local-ycc-plugins"]
    if not extras:
        del data["extraKnownMarketplaces"]
    changed = True

enabled = data.get("enabledPlugins")
if isinstance(enabled, dict) and "ycc@local-ycc-plugins" in enabled:
    del enabled["ycc@local-ycc-plugins"]
    if not enabled:
        del data["enabledPlugins"]
    changed = True

if changed:
    # If the file is now empty after cleanup and it's settings.local.json,
    # just delete it rather than leaving an empty file.
    if not data and p.name == "settings.local.json":
        p.unlink()
        print(f"removed empty orphan file {p}")
    else:
        p.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"removed orphaned 'local-ycc-plugins' entries from {p}")
PY
    done
}

# ---------------------------------------------------------------------------
# Claude target
# ---------------------------------------------------------------------------
sync_claude_target() {
    validate_only_steps "claude"

    local ran=0
    local base_ran=0
    if step_enabled base && [[ "$(step_scope claude base)" == "project" ]]; then
        # Explicit --project: ycc@ycc for this project only, through the same
        # guarded declaration route as the mcp and hooks plugins.
        claude_plugin_step base
        ran=1
    elif step_enabled base; then
        if [[ "${MODE:-local}" == "repo" ]]; then
            printf '\n%sClaude: register github repo as marketplace (yandy-r/ystack)%s\n' "${BOLD}" "${NC}"
        else
            printf '\n%sClaude: register repo checkout as local marketplace%s\n' "${BOLD}" "${NC}"
        fi
        claude_user_install_plugin ycc
        ran=1
        base_ran=1
    fi
    if step_enabled settings; then
        local claude_settings_dest
        claude_settings_dest="$(claude_settings_file)"
        printf '\n%sClaude: merge settings into %s%s\n' "${BOLD}" "${claude_settings_dest}" "${NC}"
        # Structured merge keeps CLI-written marketplace entries and local
        # machine preferences while updating repo-managed model, hook and
        # plugin keys. This is safe even when 'base' ran in the same invocation.
        config_group_selection claude "$(config_groups_for_target claude)"
        if [[ -n "${CONFIG_GROUPS}" ]]; then
            merge_settings_config \
                "claude-settings" \
                "${SCRIPT_DIR}/ycc/settings/settings.json" \
                "${claude_settings_dest}" \
                "${CONFIG_GROUPS}" "${CONFIG_SELECT[@]}"
        fi
        settings_legacy_hint claude claude-settings "$(claude_settings_global_dest)"
        # The statusline script is installed globally only: a project settings
        # file must not point at a script ycc never placed in the project.
        if [[ "$(step_scope claude settings)" == "global" ]]; then
            if [[ ${#INTENTS[@]} -eq 0 ]] || intent_requested settings; then
                copy_settings_file "${SCRIPT_DIR}/ycc/settings/statusline-command.sh" "${HOME}/.claude/statusline-command.sh"
            fi
        fi
        ran=1
    fi
    if step_enabled rules; then
        printf '\n%sClaude: link rules (CLAUDE.md)%s\n' "${BOLD}" "${NC}"
        # Documented user memory filename; do not also install a pointer prompt.
        # Leave legacy AGENTS.md links intact; remove still unlinks owned links.
        # https://code.claude.com/docs/en/memory
        link_rules_file "${SCRIPT_DIR}/ycc/settings/rules/CLAUDE.md" "${HOME}/.claude/CLAUDE.md"
        ran=1
    fi
    local step
    for step in mcp hooks; do
        if step_enabled "${step}"; then
            claude_plugin_step "${step}"
            ran=1
        fi
    done
    if step_enabled mods; then
        printf '\n%sClaude: install mods from the ycc-mods marketplace%s\n' "${BOLD}" "${NC}"
        install_claude_mods
        ran=1
        warn "Run /reload-plugins or start a new Claude Code session to load the mods."
    fi
    if [[ $ran -eq 0 ]]; then
        warn "Claude target ran no steps (pass --settings, --rules, --mcp, --hooks, or --only ...)"
    fi
    printf '\n%sClaude %s complete.%s\n' "${BOLD}" "${COMMAND}" "${NC}"
    if [[ $base_ran -eq 1 && "${DRY_RUN:-0}" != "1" ]]; then
        if [[ "${MODE:-local}" == "repo" ]]; then
            warn "Run /reload-plugins or start a new Claude Code session. The 'ycc' marketplace in ~/.claude/settings.json now tracks the github source yandy-r/ystack."
            warn "Updates: rerun 'claude plugin install ycc@ycc --scope user' (or use the in-Claude /plugins UI) to pull the latest published commit."
            warn "The Claude settings file now contains the CLI-written marketplace entry. Re-running the settings step merges repo-managed keys and preserves that entry."
        else
            local claude_repo_root_msg
            claude_repo_root_msg="$(realpath "${SCRIPT_DIR}")"
            warn "Run /reload-plugins or start a new Claude Code session. The 'ycc' marketplace in ~/.claude/settings.json now points at ${claude_repo_root_msg} (directory source)."
            warn "Edits in ycc/ apply on plugin reload. No rsync, no cache clear."
            warn "The Claude settings file now contains the CLI-written marketplace entry. Re-running the settings step merges repo-managed keys and preserves that entry."
            warn "If you move or rename this repo, rerun ./install.sh install --target claude --only base."
        fi
    fi
}


# ---------------------------------------------------------------------------
# Claude remove
# ---------------------------------------------------------------------------
# run_claude_cli <args...> — a failed uninstall is reported, not fatal: the
# plugin or marketplace may simply not be registered.
run_claude_cli() {
    dry_run_note "run:" "claude $*" && return 0
    info "Running: claude $*"
    claude "$@" || warn "'claude $*' returned non-zero — check 'claude plugin list'"
}

require_claude_cli() {
    command -v claude >/dev/null 2>&1 || { err "'claude' CLI is required but not found in PATH"; exit 1; }
}

remove_claude_target() {
    validate_only_steps "claude"
    local claude_dir="${HOME}/.claude"

    if step_enabled mods; then
        printf '\n%sClaude: uninstall mods + the ycc-mods marketplace%s\n' "${BOLD}" "${NC}"
        remove_claude_mods
    fi
    local step
    for step in hooks mcp; do
        if step_enabled "${step}"; then claude_plugin_step "${step}"; fi
    done
    if step_enabled rules; then
        printf '\n%sClaude: unlink rules (CLAUDE.md + AGENTS.md)%s\n' "${BOLD}" "${NC}"
        unlink_owned_link "${SCRIPT_DIR}/ycc/settings/rules/CLAUDE.md" "${claude_dir}/CLAUDE.md"
        unlink_owned_link "${SCRIPT_DIR}/ycc/settings/rules/AGENTS.md" "${claude_dir}/AGENTS.md"
    fi
    if step_enabled settings; then
        local claude_settings_dest
        claude_settings_dest="$(claude_settings_file)"
        printf '\n%sClaude: remove managed settings from %s%s\n' "${BOLD}" "${claude_settings_dest}" "${NC}"
        config_group_selection claude "$(config_groups_for_target claude)"
        remove_settings "claude-settings" "${SCRIPT_DIR}/ycc/settings/settings.json" \
            "${claude_settings_dest}" "${CONFIG_GROUPS}" "${CONFIG_SELECT[@]}"
        settings_legacy_hint claude claude-settings "$(claude_settings_global_dest)"
        if [[ "$(step_scope claude settings)" == "global" ]]; then
            if [[ ${#INTENTS[@]} -eq 0 ]] || intent_requested settings; then
                remove_copied_file "${SCRIPT_DIR}/ycc/settings/statusline-command.sh" "${claude_dir}/statusline-command.sh"
            fi
        fi
    fi
    if step_enabled base && [[ "$(step_scope claude base)" == "project" ]]; then
        claude_plugin_step base
    elif step_enabled base; then
        printf '\n%sClaude: uninstall ycc + the ycc marketplace%s\n' "${BOLD}" "${NC}"
        require_claude_cli
        run_claude_cli plugin uninstall ycc@ycc --scope user
        local others
        others="$(claude_other_ycc_installs)"
        if [[ -n "${others}" && "${DRY_RUN:-0}" != "1" ]]; then
            # Removing the declaration drops the machine registration and with
            # it every install from it, such as a project ycc@ycc that reuses
            # this user declaration (YAN-221).
            info "kept the ycc marketplace: other ycc installs still use it: ${others}"
        else
            run_claude_cli plugin marketplace remove ycc --scope user
        fi
    fi
    printf '\n%sClaude remove complete.%s\n' "${BOLD}" "${NC}"
}
