# shellcheck shell=bash
# owned-copy.sh — the steps shared by the targets whose plugins a Python helper
# delivers as ycc-owned copies (antigravity, muse): intent mapping, package
# selection, the opt-in rules link, and the sync and remove bodies.
#
# Sourced by targets/antigravity.sh and targets/muse.sh (never run directly,
# and not itself a target: install.sh only sources the ALL_TARGETS files).
# Inherits SCRIPT_DIR and the shared helpers from core.sh / steps.sh.
#
# A target <t> that uses these functions defines:
#   <t>_label         display name in progress lines (Antigravity, Muse)
#   <t>_config_dir    folder that receives the rules link (AGENTS.md)
# and may define:
#   <t>_helper_args   extra arguments (one per line) for every install/remove
#                     helper call
# Its helper is scripts/<t>_install.py, which takes
#   <install|remove> [--packages <csv>] [--force] [--dry-run]

OWNED_COPY_RULES_SRC="${SCRIPT_DIR}/ycc/settings/rules/AGENTS.md"

# owned_copy_helper <t> — the target's install helper.
owned_copy_helper() { echo "${SCRIPT_DIR}/scripts/${1}_install.py"; }

# owned_copy_valid_steps — comma-separated steps these targets accept for --only.
# mcp (opt-in) installs the ycc-mcp plugin; base installs ycc and ycc-rules.
owned_copy_valid_steps() { echo "base,rules,mcp"; }

# owned_copy_intent_steps <intent> — steps <intent> maps to; empty means no-op.
owned_copy_intent_steps() {
    case "$1" in
        # The ycc, ycc-mcp and ycc-rules plugins carry skills, agents, MCP
        # servers and rules; installing them is the install itself.
        base|skills|agents|commands|plugins) echo "base" ;;
        # The ycc-mcp plugin is opt-in (base installs ycc and ycc-rules).
        rules|mcp) echo "$1" ;;
        *) echo "" ;;
    esac
}

# owned_copy_run_install <t> <install|remove> [packages] — dispatch to the
# target's helper with the run's package selection and dry-run/force flags.
# The optional third argument names the packages (default: the --package
# list, else every plugin).
owned_copy_run_install() {
    local target="$1"
    local -a argv=(python3 "$(owned_copy_helper "${target}")" "$2")
    local packages="${3:-${PACKAGE:-}}"
    [[ -n "${packages}" ]] && argv+=(--packages "${packages}")
    [[ "${FORCE:-0}" == "1" ]] && argv+=(--force)
    [[ "${DRY_RUN:-0}" == "1" ]] && argv+=(--dry-run)
    if declare -F "${target}_helper_args" >/dev/null; then
        local arg
        while IFS= read -r arg; do
            [[ -n "${arg}" ]] && argv+=("${arg}")
        done < <("${target}_helper_args")
    fi
    "${argv[@]}"
}

# owned_copy_run_packages — the plugins this run's base/mcp steps install: the
# --package list as given, else ycc + ycc-rules for base and ycc-mcp for mcp.
owned_copy_run_packages() {
    if [[ -n "${PACKAGE:-}" ]]; then
        echo "${PACKAGE}"
        return 0
    fi
    local -a packages=()
    step_enabled base && packages+=(ycc ycc-rules)
    step_enabled mcp && packages+=(ycc-mcp)
    local IFS=','
    echo "${packages[*]}"
}

# owned_copy_rules_dest <t> — where the rules link lives.
owned_copy_rules_dest() { echo "$("${1}_config_dir")/AGENTS.md"; }

# owned_copy_rules_step <t> — link the shared ycc AGENTS.md into the config dir.
owned_copy_rules_step() {
    local target="$1" dest config_dir
    dest="$(owned_copy_rules_dest "${target}")"
    config_dir="$("${target}_config_dir")"
    printf '\n%s%s: link rules (AGENTS.md) into %s%s\n' "${BOLD}" "$("${target}_label")" "${config_dir}" "${NC}"
    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        info "[dry-run] would link ${dest} -> ${OWNED_COPY_RULES_SRC}"
        return 0
    fi
    mkdir -p "${config_dir}"
    link_rules_file "${OWNED_COPY_RULES_SRC}" "${dest}"
}

# owned_copy_sync <t> — sync body (base/mcp: the native plugins; rules: the
# AGENTS.md link).
owned_copy_sync() {
    local target="$1" label
    label="$("${target}_label")"
    validate_only_steps "${target}"
    local ran=0
    if step_enabled base || step_enabled mcp; then
        command -v python3 >/dev/null 2>&1 || { err "python3 is required but not found"; exit 1; }
        local packages
        packages="$(owned_copy_run_packages)"
        printf '\n%s%s: install the ycc plugins (%s)%s\n' "${BOLD}" "${label}" "${packages}" "${NC}"
        owned_copy_run_install "${target}" install "${packages}" || {
            err "${label} plugin install failed (see above)"
            exit 1
        }
        step_enabled mcp && optin_record_step "${target}" mcp
        step_enabled base && retire_default_mcp "${target}"
        ran=1
    fi
    if step_enabled rules; then
        owned_copy_rules_step "${target}"
        ran=1
    fi
    [[ ${ran} -eq 1 ]] || warn "${target} target ran no steps"
    printf '\n%s%s %s complete.%s\n' "${BOLD}" "${label}" "${COMMAND}" "${NC}"
}

# owned_copy_remove <t> — remove body (base/mcp: ycc-owned plugins only;
# rules: our link only).
owned_copy_remove() {
    local target="$1" label
    label="$("${target}_label")"
    validate_only_steps "${target}"
    local ran=0
    if step_enabled base || step_enabled mcp; then
        command -v python3 >/dev/null 2>&1 || { err "python3 is required but not found"; exit 1; }
        local packages=""
        step_enabled base || packages="ycc-mcp"
        printf '\n%s%s: remove the ycc plugins (%s)%s\n' "${BOLD}" "${label}" "${packages:-all}" "${NC}"
        owned_copy_run_install "${target}" remove "${packages}" || {
            err "${label} plugin removal failed (see above)"
            exit 1
        }
        [[ "${DRY_RUN:-0}" == "1" ]] || optin_drop_step "${target}" mcp
        ran=1
    fi
    if step_enabled rules; then
        local dest
        dest="$(owned_copy_rules_dest "${target}")"
        printf '\n%s%s: unlink rules (AGENTS.md)%s\n' "${BOLD}" "${label}" "${NC}"
        if [[ "${DRY_RUN:-0}" == "1" ]]; then
            info "[dry-run] would unlink ${dest} if it links to ${OWNED_COPY_RULES_SRC}"
        else
            unlink_owned_link "${OWNED_COPY_RULES_SRC}" "${dest}"
        fi
        ran=1
    fi
    [[ ${ran} -eq 1 ]] || warn "${target} target ran no steps"
    printf '\n%s%s remove complete.%s\n' "${BOLD}" "${label}" "${NC}"
}
