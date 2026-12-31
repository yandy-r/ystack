#!/usr/bin/env bash
# Exit 0 only when the supplied PR head contains the fix. Missing history
# (including a shallow checkout) is inconclusive and must never certify Fixed.
set -euo pipefail

[[ $# == 3 && -d $1 ]] || exit 1
[[ $2 =~ ^[[:xdigit:]]{40}$ && $3 =~ ^[[:xdigit:]]{40}$ ]] || exit 1
git --no-replace-objects -C "$1" merge-base --is-ancestor "$2" "$3" 2>/dev/null || exit 1
