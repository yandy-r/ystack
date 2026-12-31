#!/usr/bin/env bash
# Warn before review-fix runs project commands. A resume can include pushed fixes.
set -euo pipefail

if [[ $# != 2 || ! -f "$1" ]]; then
  echo "Usage: check-review-head.sh <review-file> <current-pr-head-or-empty>" >&2
  exit 1
fi

reviewed=$(awk '
  /^## / { exit }
  /^\*\*Reviewed head\*\*:/ { sub(/^[^:]*:[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); print; exit }
' <"$1")
[[ -n "$reviewed" ]] || exit 0 # Legacy review.

sha='^[0-9a-f]{40}([0-9a-f]{24})?$'
if [[ ! "$reviewed" =~ $sha || ! "$2" =~ $sha ]]; then
  echo "Warning: cannot verify the reviewed commit against the current PR head." >&2
elif [[ "$reviewed" != "$2" ]]; then
  echo "Warning: PR head moved since review (reviewed $reviewed, current $2). Changes may include pushed fixes or unreviewed code." >&2
fi
