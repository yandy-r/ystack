# shellcheck shell=bash
# target-select.sh — target resolution: known-target checks, --target
# expansion ('all', --mode repo skips) and agents-before-omp ordering.
#
# Sourced by steps.sh (never run directly); reads ALL_TARGETS, MODE and
# COMMAND at call time and writes TARGETS. Per-target hooks (<t>_in_all,
# <t>_supports_repo_mode, ...) come from scripts/lib/install/targets/<t>.sh.

# ---------------------------------------------------------------------------
# Target selection
# ---------------------------------------------------------------------------

# is_known_target <target>
is_known_target() {
    local known
    for known in "${ALL_TARGETS[@]}"; do
        [[ "${known}" == "$1" ]] && return 0
    done
    return 1
}

# supports_repo_mode <target>
# Whether <target> can install from the GitHub repo (--mode repo).
supports_repo_mode() {
    is_known_target "$1" && "${1}_supports_repo_mode"
}

# resolve_targets <csv>
# Populate TARGETS from a comma-separated --target value. 'all' expands to
# every target (minus repo-incapable ones under --mode repo) and must stand
# alone. Duplicates are dropped; order is preserved.
resolve_targets() {
    local csv="$1"
    local -a requested=()
    local target existing seen
    IFS=',' read -r -a requested <<< "${csv// /}"
    TARGETS=()

    if [[ ${#requested[@]} -eq 0 ]]; then
        err "--target requires at least one target"
        exit 1
    fi

    if [[ " ${requested[*]} " == *" all "* ]]; then
        if [[ ${#requested[@]} -ne 1 ]]; then
            err "--target 'all' cannot be combined with other targets"
            exit 1
        fi
        local reason
        local -a skipped=()
        for target in "${ALL_TARGETS[@]}"; do
            # Optional <t>_in_all: a target that cannot install here yet is
            # skipped; install/sync/remove say why (on stderr). Queries such as
            # 'list' run before COMMAND is set and skip silently.
            if declare -F "${target}_in_all" >/dev/null && ! "${target}_in_all"; then
                if [[ -n "${COMMAND:-}" ]]; then
                    reason="not available here"
                    declare -F "${target}_all_skip_reason" >/dev/null && reason="$("${target}_all_skip_reason")"
                    info "--target all: skipping ${target} (${reason})" >&2
                fi
                continue
            fi
            if [[ "${MODE}" == "repo" ]] && ! supports_repo_mode "${target}"; then
                skipped+=("${target}")
                continue
            fi
            TARGETS+=("${target}")
        done
        if [[ ${#skipped[@]} -gt 0 ]]; then
            local n=${#skipped[@]} list="${skipped[0]}" slashed="${skipped[0]}" i
            for ((i = 1; i < n; i++)); do
                if ((i == n - 1)); then list+=" and ${skipped[i]}"; else list+=", ${skipped[i]}"; fi
                slashed+=" / ${skipped[i]}"
            done
            local noun="targets"
            [[ ${n} -eq 1 ]] && noun="target"
            warn "--mode repo: skipping ${list} ${noun} (no remote-source concept)."
            warn "  use --target ${slashed} (default --mode local) to install those bundles."
        fi
        return 0
    fi

    for target in "${requested[@]}"; do
        if [[ -z "${target}" ]]; then
            err "--target contains an empty value"
            exit 1
        fi
        if ! is_known_target "${target}"; then
            err "Unknown target: ${target} (supported: ${ALL_TARGETS[*]}, all)"
            exit 1
        fi
        seen=0
        for existing in "${TARGETS[@]:-}"; do
            [[ "${existing}" == "${target}" ]] && { seen=1; break; }
        done
        if [[ ${seen} -eq 0 ]]; then
            TARGETS+=("${target}")
        fi
    done
}

# order_targets
# When both agents and omp are in TARGETS, move agents to just before omp
# (other targets keep their relative order) so omp's dedupe step sees the
# ~/.agents/skills copies this run installs. agents_omp_hint relies on this.
order_targets() {
    [[ " ${TARGETS[*]:-} " == *" agents "* && " ${TARGETS[*]:-} " == *" omp "* ]] || return 0
    local target
    local -a ordered=()
    for target in "${TARGETS[@]}"; do
	case "${target}" in
	    agents) ;;
	    omp) ordered+=(agents omp) ;;
	    *) ordered+=("${target}") ;;
	esac
    done
    TARGETS=("${ordered[@]}")
}
