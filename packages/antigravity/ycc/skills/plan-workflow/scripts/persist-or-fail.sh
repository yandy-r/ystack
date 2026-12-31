#!/usr/bin/env bash
# Stage complete agent replies in a fresh directory, publish them, then
# compare the canonical reports with those replies before plan generation.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
RESOLVER="${SCRIPT_DIR}/../../../ycc-shared/scripts/resolve-artifact-store.sh"

# Source resolver to get PLANS_ROOT/ARTIFACT_ROOT for path resolution
if [[ -f "$RESOLVER" ]]; then
    # shellcheck source=../../../ycc-shared/scripts/resolve-artifact-store.sh
    source "$RESOLVER"
fi

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

if [[ $# -lt 1 ]]; then
    echo "Usage: $0 <feature-dir> [--begin | --run=ID [--publish] | --optimized --resume] [--optimized] [--store=linear|local]"
    echo ""
    echo "Pre-generation gate: ensures all analysis files exist before plan generation."
    echo "  default      Standard 3-file set (analysis-context/code/tasks)"
    echo "  --optimized  5-file unified-analyst set (architecture/patterns/integration/docs/tasks)"
    echo "Exit 0 = proceed to plan generation"
    echo "Exit 1 = analysis files missing, plan generation blocked"
    exit 1
fi

run=""
action=verify
feature_dir=""
optimized="false"
store_flag=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --begin|--publish|--resume)
            [[ "$action" == verify ]] || exit 1
            action="${1#--}"
            shift
            ;;
        --run=*)
            run="${1#--run=}"
            shift
            ;;
        --optimized)
            optimized="true"
            shift
            ;;
        --store=*)
            store_flag="$1"
            shift
            ;;
        *)
            if [[ -z "$feature_dir" ]]; then
                feature_dir="$1"
            else
                echo -e "${RED}ERROR${NC}: unexpected argument: $1" >&2
                exit 1
            fi
            shift
            ;;
    esac
done

if [[ -z "$feature_dir" ]]; then
    echo -e "${RED}ERROR${NC}: feature-dir required" >&2
    exit 1
fi

if [[ -n "$store_flag" ]]; then
    # shellcheck disable=SC2086
    resolve_artifact_store "$PWD" "$store_flag" || {
        echo -e "${RED}ERROR${NC}: invalid ${store_flag#--}" >&2
        exit 1
    }
fi

# Resolve relative paths against the active artifact root: PLANS_ROOT in local
# mode, ARTIFACT_ROOT in linear mode.
if [[ "$feature_dir" != /* && -n "${ARTIFACT_ROOT:-${PLANS_ROOT:-}}" ]]; then
    feature_dir="${ARTIFACT_ROOT:-$PLANS_ROOT}/${feature_dir}"
fi

if [[ ! -d "$feature_dir" ]]; then
    echo -e "${RED}GATE FAILED${NC}: Feature directory not found: $feature_dir"
    exit 1
fi

declare -a required_files
if [[ "$optimized" == "true" ]]; then
    required_files=(
        "analysis-architecture.md"
        "analysis-patterns.md"
        "analysis-integration.md"
        "analysis-docs.md"
        "analysis-tasks.md"
    )
else
    required_files=(
        "analysis-context.md"
        "analysis-code.md"
        "analysis-tasks.md"
    )
fi

# Bound scratch space to one batch per feature. Rotate the ID before dispatch
# so neither a prior reply nor a prior gate command can satisfy a fresh run.
batch="$feature_dir/.analysis-replies"
[[ ! -L "$batch" ]] || exit 1
if [[ "$action" == begin ]]; then
    mkdir -p "$batch"
    marker=$(mktemp "$batch/run-XXXXXXXXXXXX")
    run=${marker##*/}
    echo "$run" >"$marker"
    mv -f "$marker" "$batch/current"
    echo "$run"
    exit 0
fi

if [[ "$action" == resume ]]; then
    [[ "$optimized" == true && -z "$run" ]] || exit 1
    run=$(cat "$batch/current")
fi

if [[ ! "$run" =~ ^run-[[:alnum:]]{12}$ || ! -f "$batch/current" || "$run" != "$(<"$batch/current")" ]]; then
    echo "ACTION_REQUIRED: supply the current --run ID from --begin" >&2
    exit 1
fi

declare -a missing_files=()
for file in "${required_files[@]}"; do
    reply="$batch/$file"
    path="$feature_dir/$file"
    if [[ ! -f "$reply" || -L "$reply" || "$reply" -ef "$path" || "$(tail -n 1 "$reply")" != "<!-- $file $run complete -->" ]]; then
        missing_files+=("$file (missing or incomplete reply)")
    elif ! awk '/^## / { sections++ } END { exit (sections < 4) }' "$reply"; then
        missing_files+=("$file (summary only)")
    elif [[ -L "$path" || ( -e "$path" && ! -f "$path" ) ]]; then
        missing_files+=("$file (invalid destination)")
    elif [[ "$action" != publish ]] && ! cmp -s "$reply" "$path"; then
        missing_files+=("$file (missing or differs from reply)")
    fi
done

mode_label="standard"
if [[ "$optimized" == "true" ]]; then
    mode_label="optimized"
fi

if [[ ${#missing_files[@]} -eq 0 ]]; then
    args=()
    if [[ "$optimized" == true ]]; then
        args+=(--optimized)
    fi
    "$SCRIPT_DIR/validate-analysis-artifacts.sh" "$batch" "${args[@]}"
    if [[ "$action" == publish ]]; then
        for file in "${required_files[@]}"; do
            cp "$batch/$file" "$feature_dir/$file"
        done
    fi
    echo -e "${GREEN}GATE PASSED${NC} (${mode_label}): All analysis files present in ${feature_dir}"
    for file in "${required_files[@]}"; do
        size=$(wc -c < "${feature_dir}/${file}" | tr -d ' ')
        echo -e "  ${GREEN}OK${NC}: ${file} (${size} bytes)"
    done
    exit 0
else
    echo -e "${RED}GATE FAILED${NC} (${mode_label}): Analysis files missing — plan generation BLOCKED"
    echo ""
    echo "MISSING_FILES:"
    for file in "${missing_files[@]}"; do
        echo -e "  ${RED}-${NC} ${file}"
    done
    echo ""
    echo -e "${YELLOW}ACTION_REQUIRED${NC}: Request complete marked replies from failing analysts and republish."
    echo "Do NOT have the orchestrator write these files itself from captured agent summaries — that bypasses the contract."
    echo "Do NOT proceed to plan generation until this gate passes (exit 0)."
    exit 1
fi
