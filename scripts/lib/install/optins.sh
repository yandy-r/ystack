# shellcheck shell=bash
# optins.sh — opt-in ledger for the optional ycc components (mcp, hooks) and
# the one-time retirement of the MCP package an older default base step
# bundled (codex, omp, antigravity and muse used to install ycc-mcp with ycc).
#
# Sourced by steps.sh (never run directly); reads COMMAND, PACKAGE, DRY_RUN
# and step_enabled at call time. scripts/install_optins.py owns the ledger
# file (~/.config/ycc/install-optins.json).

# optin_key <target> — the ledger key for this run's mcp/hooks install: the
# target at user scope; at project scope "omp@<project root>" (omp keeps one
# install per project) or "<target>@project" (muse keeps one owned copy and
# records only its scope). A named omp profile (OMP_PROFILE) adds ":<profile>"
# to the target, since each profile keeps its own installs. Removing one
# scope's or profile's opt-in never drops another's.
optin_key() {
    local name="$1"
    [[ "$1" == omp && -n "${OMP_PROFILE:-}" ]] && name="omp:${OMP_PROFILE}"
    if ! step_allows_project "$1" mcp || [[ "$(step_scope "$1" mcp)" != "project" ]]; then
        echo "${name}"
    elif [[ "$1" == omp ]]; then
        echo "${name}@$(project_root)"
    else
        echo "${name}@project"
    fi
}

# optin_ledger <has|record|drop> <target> <component> — run the ledger helper
# on <target>'s key for this run's scope (optin_key).
optin_ledger() {
    local action="$1" key
    key="$(optin_key "$2")"
    shift 2
    local -a command=(python3 "${SCRIPT_DIR}/scripts/install_optins.py" "${action}" "${key}" "$@")
    [[ "${action}" != has && "${DRY_RUN:-0}" == "1" ]] && command+=(--dry-run)
    "${command[@]}"
}

# optin_record_step <target> <component> — after the component's step ran on
# install/sync, remember that the user asked for it (a later base-only run then
# keeps it). Never fatal: the install itself already succeeded.
optin_record_step() {
    [[ "${COMMAND:-}" == "remove" ]] && return 0
    optin_ledger record "$1" "$2" || warn "could not record the $1 $2 opt-in; a later base-only run may retire it"
}

# optin_drop_step <target> <component> — after remove took the component back.
optin_drop_step() {
    optin_ledger drop "$1" "$2" || warn "could not drop the $1 $2 opt-in from the ledger"
}

# retire_default_mcp <target> — base step epilogue on install/sync. The MCP
# package is opt-in now; when this run did not ask for it, the user never
# opted in, and ycc owns an installed MCP package for <target> (placed by an
# older default base step), warn that the bundling is deprecated and remove
# it. <target>_owns_mcp_package and <target>_remove_mcp_package implement
# the target side. --package runs are left alone (the package list is exact).
retire_default_mcp() {
    local target="$1" rc=0
    [[ "${COMMAND:-}" != "remove" && -z "${PACKAGE:-}" ]] || return 0
    step_enabled mcp && return 0
    optin_ledger has "${target}" mcp || rc=$?
    # A "<target>@project" key shares one owned copy with the user scope (muse):
    # a user-scope opt-in protects it too, even if a project opt-in went unrecorded.
    if [[ "${rc}" == 1 && "$(optin_key "${target}")" == "${target}@project" ]]; then
        rc=0
        python3 "${SCRIPT_DIR}/scripts/install_optins.py" has "${target}" mcp || rc=$?
    fi
    case "${rc}" in
        0) return 0 ;;
        1) ;;
        *)
            warn "${target}: could not read the opt-in ledger; kept any installed ycc-mcp"
            return 0
            ;;
    esac
    "${target}_owns_mcp_package" || return 0
    warn "DEPRECATED: the ${target} base install no longer includes ycc-mcp; MCP servers are opt-in."
    warn "  Removing the ycc-mcp an earlier default install placed. To keep it, run: ${CLI_NAME:-./install.sh} install --target ${target} --mcp"
    "${target}_remove_mcp_package" || warn "${target}: could not remove the old default ycc-mcp (see above); remove it with: ${CLI_NAME:-./install.sh} remove --target ${target} --intent mcp"
}
