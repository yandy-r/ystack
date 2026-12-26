#!/usr/bin/env bash
# Exercise the PR monitor offline with a stale failure first in branch history.
set -euo pipefail

monitor="$(cd "$(dirname "$0")/.." && pwd)/ycc/skills/_shared/scripts/ci-monitor.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
while IFS= read -r git_var; do unset "$git_var"; done < <(git rev-parse --local-env-vars)
cd "$tmp"
git init -q
git remote add origin https://github.com/example/project.git
export PATH="$tmp:$PATH"

cat > gh <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
  "repo view") echo main ;;
  "pr view")
    case "$*" in
      *statusCheckRollup*) echo 1 ;;
      *headRefOid*) cat head.sha ;;
      *) echo OPEN ;;
    esac ;;
  "pr checks")
    if [[ -n "${PUSH_SHA:-}" ]]; then echo "$PUSH_SHA" > head.sha; fi
    exit "$WATCH_RC" ;;
  "run list")
    [[ "$*" == *"--branch topic"* ]] || exit 1
    commit=""
    while (( $# )); do
      case "$1" in
        --commit) commit="$2" ;;
        --jq) query="$2" ;;
      esac
      shift
    done
    jq -c --arg sha "$commit" '[.[] | select($sha == "" or .headSha == $sha)]' runs.json |
      jq -c "$query"
    ;;
  "run view") echo 'eslint error' ;;
  *) exit 1 ;;
esac
STUB
chmod +x gh

check_monitor() {
  local rc=0 output excerpt
  echo "${HEAD_OID-abc123}" > head.sha
  WATCH_RC="$1" "$monitor" --pr 7 --branch topic --base main --max-pushes 3 \
    --max-same-failure 2 --timeout-min 10 --log-file "$tmp/$2.jsonl" > result || rc=$?
  output="$(cat result)"
  excerpt="$(sed -n 's/^LOG_EXCERPT_FILE=//p' result)"
  if [[ -n "$excerpt" ]]; then rm -f "$excerpt"; fi
  printf '%s (exit %s)\n' "$output" "$rc"
  [[ "$rc" == "$2" && "$output" == *"RESULT=$3"* ]]
}

cat > runs.json <<'JSON'
[
  {"headSha":"old","databaseId":11,"workflowName":"old","conclusion":"failure"},
  {"headSha":"abc123","databaseId":22,"workflowName":"current","conclusion":"success"}
]
JSON
check_monitor 0 0 green
check_monitor 1 11 bail-nonfixable
HEAD_OID="" check_monitor 0 2 pr-not-found
PUSH_SHA=def456 check_monitor 0 11 bail-nonfixable
grep -q "PR head changed" result
sed 's/"success"/"failure"/' runs.json > mixed.json
mv mixed.json runs.json
check_monitor 1 20 handoff
grep -qx 'RUN_ID=22' result
grep -qx 'CATEGORY=lint' result
