#!/usr/bin/env bash
# Sourced by bundle-release scripts to locate the checkout.
set -euo pipefail

resolve_repo_root() {
    local caller="${1:?script name required}"
    local script_dir="${2:?script directory required}"
    local root
    if [[ -n "${YCC_REPO_ROOT:-}" ]]; then
        root="$(cd "${YCC_REPO_ROOT}" && pwd)"
        if [[ -f "${root}/ycc/.claude-plugin/plugin.json" ]]; then
            printf '%s\n' "${root}"
            return 0
        fi
        echo "${caller}: FAIL: YCC_REPO_ROOT does not point at ystack: ${YCC_REPO_ROOT}" >&2
        exit 1
    fi

    if root="$(git rev-parse --show-toplevel 2>/dev/null)"; then
        if [[ -f "${root}/ycc/.claude-plugin/plugin.json" ]]; then
            printf '%s\n' "${root}"
            return 0
        fi
    fi

    root="$(cd "${script_dir}/../../../.." && pwd)"
    if [[ -f "${root}/ycc/.claude-plugin/plugin.json" ]]; then
        printf '%s\n' "${root}"
        return 0
    fi

    echo "${caller}: FAIL: could not resolve ystack repo root" >&2
    echo "  run from the repository checkout or use the source-tree script" >&2
    exit 1
}
