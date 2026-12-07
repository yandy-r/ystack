#!/usr/bin/env bash
#
# classify-change.sh — classify a branch's diff for pull-request evidence.
#
# Prints key=value lines that tell the pr-evidence skill which evidence a PR
# needs. The result is a hint: the agent confirms it against the diff before
# skipping or capturing anything.
#
# Usage:
#   classify-change.sh [--base <ref>] [--head <ref>]
#
# Output (stdout):
#   base=<ref>              resolved comparison base (merge-base with head)
#   ui=0|1                  user-visible UI files changed
#   perf=0|1                performance intent or benchmark files changed
#   ui_files=<n>            count of UI files
#   perf_reasons=<a,b,...>  why perf=1 (commit-type, keyword, bench-files)
#   kind=ui|perf|ui+perf|none
#
# Exit codes:
#   0 - classified
#   1 - usage error, not a git repository, or unknown ref
#
set -euo pipefail

_die() {
  echo "classify-change.sh: error: $*" >&2
  exit 1
}

BASE=""
HEAD_REF="HEAD"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --base)
      [[ $# -ge 2 && -n "$2" ]] || _die "--base needs a ref"
      BASE="$2"
      shift 2
      ;;
    --head)
      [[ $# -ge 2 && -n "$2" ]] || _die "--head needs a ref"
      HEAD_REF="$2"
      shift 2
      ;;
    -h | --help)
      sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) _die "unknown argument: $1" ;;
  esac
done

git rev-parse --git-dir >/dev/null 2>&1 || _die "not inside a git repository"
git rev-parse --verify --quiet "${HEAD_REF}^{commit}" >/dev/null || _die "unknown head ref: ${HEAD_REF}"

if [[ -z "$BASE" ]]; then
  default_ref="$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  for candidate in "$default_ref" origin/main origin/master main master; do
    if [[ -n "$candidate" ]] && git rev-parse --verify --quiet "${candidate}^{commit}" >/dev/null; then
      BASE="$candidate"
      break
    fi
  done
  [[ -n "$BASE" ]] || _die "cannot find a base branch; pass --base <ref>"
fi
git rev-parse --verify --quiet "${BASE}^{commit}" >/dev/null || _die "unknown base ref: ${BASE}"

MERGE_BASE="$(git merge-base "$BASE" "$HEAD_REF")" || _die "no merge base between ${BASE} and ${HEAD_REF}"

FILES="$(git diff --name-only --diff-filter=ACDMR "$MERGE_BASE" "$HEAD_REF")"
SUBJECTS="$(git log --format='%s%n%b' "${MERGE_BASE}..${HEAD_REF}")"
BRANCH="$(git rev-parse --abbrev-ref "$HEAD_REF" 2>/dev/null || true)"

# UI: markup, styles, components and visual assets; tests and stories excluded.
UI_EXT_RE='\.(css|scss|sass|less|styl|pcss|tsx|jsx|vue|svelte|astro|html|htm|hbs|ejs|erb|liquid|twig|njk|razor|cshtml|xaml|swift|kt|dart)$'
UI_DIR_RE='(^|/)(components|pages|app|views|layouts|templates|ui|styles|theme|screens|widgets)/'
UI_CFG_RE='(^|/)(tailwind|postcss|uno|panda)\.config\.[a-z]+$'
UI_ASSET_RE='(^|/)(public|static|assets)/.*\.(svg|png|jpe?g|webp|gif|ico|woff2?)$'
TEST_RE='(^|/)(__tests__|tests?|e2e|spec|__snapshots__)/|\.(test|spec|stories|story)\.[a-z]+$'
NATIVE_RE='\.(swift|kt|dart|xaml)$'

ui_files=0
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  [[ "$f" =~ $TEST_RE ]] && continue
  if [[ "$f" =~ $UI_CFG_RE || "$f" =~ $UI_ASSET_RE ]]; then
    ui_files=$((ui_files + 1))
  elif [[ "$f" =~ $UI_EXT_RE ]]; then
    # Native-language sources count only inside a UI directory.
    if [[ "$f" =~ $NATIVE_RE && ! "$f" =~ $UI_DIR_RE ]]; then
      continue
    fi
    ui_files=$((ui_files + 1))
  fi
done <<<"$FILES"

perf_reasons=()
if grep -Eiq '^perf(\([^)]*\))?!?:' <<<"$SUBJECTS"; then
  perf_reasons+=("commit-type")
fi
if grep -Eiq '(^|[^[:alnum:]])(perf|performance|optimi[sz](e|ed|es|ing|ation)|faster|speed ?up|latency|throughput|benchmarks?|hot ?path|allocations?|memory usage)([^[:alnum:]]|$)' <<<"${SUBJECTS}"$'\n'"${BRANCH}"; then
  perf_reasons+=("keyword")
fi
if grep -Eiq '(^|/)(benches|benchmarks?|perf)/|(_bench|\.bench|_benchmark|bench_)[^/]*$' <<<"$FILES"; then
  perf_reasons+=("bench-files")
fi

ui=0
[[ "$ui_files" -gt 0 ]] && ui=1
perf=0
[[ ${#perf_reasons[@]} -gt 0 ]] && perf=1

kind="none"
if [[ "$ui" -eq 1 && "$perf" -eq 1 ]]; then
  kind="ui+perf"
elif [[ "$ui" -eq 1 ]]; then
  kind="ui"
elif [[ "$perf" -eq 1 ]]; then
  kind="perf"
fi

reasons=""
if [[ ${#perf_reasons[@]} -gt 0 ]]; then
  reasons="$(
    IFS=,
    echo "${perf_reasons[*]}"
  )"
fi

printf 'base=%s\n' "$BASE"
printf 'ui=%s\n' "$ui"
printf 'perf=%s\n' "$perf"
printf 'ui_files=%s\n' "$ui_files"
printf 'perf_reasons=%s\n' "$reasons"
printf 'kind=%s\n' "$kind"
