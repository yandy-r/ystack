#!/usr/bin/env bash
# Print the durable fingerprint of one finding for hound, scout, and warden.
# Usage: finding-fingerprint.sh <lens> <rule> <path> [anchor]
#   lens    hound | scout | warden
#   rule    short kebab-case finding class, e.g. sql-injection, unchecked-error
#   path    repository-relative file path ('-' for repository-wide findings)
#   anchor  stable locator inside the file: a symbol, route, or setting name.
#           Never a line number: lines drift between runs.
# Output: <lens>-<12 hex>, e.g. warden-3f2a9c1b7e4d. Same inputs, same output.
# See ../references/issue-tracker.md > Fingerprints.
set -euo pipefail

if [[ $# -lt 3 || $# -gt 4 ]]; then
  printf 'Usage: finding-fingerprint.sh <lens> <rule> <path> [anchor]\n' >&2
  exit 1
fi

lens="$1" rule="$2" path="$3" anchor="${4:-}"
case "$lens" in
  hound|scout|warden) ;;
  *) printf "ERROR: invalid lens '%s'; expected hound, scout or warden\n" "$lens" >&2; exit 1 ;;
esac
[[ -n "$rule" ]] || { printf 'ERROR: rule must not be empty\n' >&2; exit 1; }
[[ -n "$path" ]] || { printf 'ERROR: path must not be empty\n' >&2; exit 1; }

# Normalize: lowercase rule and anchor, trim spaces, drop a leading ./ and
# collapse backslashes so the same finding hashes the same on every platform.
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'; }
rule="$(lower "$rule")"
anchor="$(lower "$anchor")"
path="$(printf '%s' "$path" | tr '\134' '/' | sed -e 's#^\./##' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"

if command -v sha256sum >/dev/null 2>&1; then
  digest="$(printf '%s\n%s\n%s\n%s' "$lens" "$rule" "$path" "$anchor" | sha256sum)"
elif command -v shasum >/dev/null 2>&1; then
  digest="$(printf '%s\n%s\n%s\n%s' "$lens" "$rule" "$path" "$anchor" | shasum -a 256)"
else
  printf 'ERROR: need sha256sum or shasum\n' >&2
  exit 1
fi
printf '%s-%s\n' "$lens" "${digest:0:12}"
