#!/usr/bin/env bash
set -euo pipefail

scripts="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/lib/test-assert.sh
source "$scripts/lib/test-assert.sh"

# Keep even a regression from starting a paid run.
claude() { return 99; }
export -f claude

status=0
output=$("$scripts/eval.sh" --quarantine 2>&1) || status=$?
assert_exit "$status" 1 'reject the retired flag'
assert_contains "$output" 'unknown option: --quarantine' 'identify the rejected flag'

status=0
help=$("$scripts/eval.sh" --help) || status=$?
assert_exit "$status" 0 'print help'
assert_contains "$help" 'Usage: scripts/eval.sh' 'show usage'
if [[ "$help" == *--quarantine* ]]; then
  ko 'help advertises the retired flag' "$help"
fi

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
((FAIL == 0))
