#!/usr/bin/env bash
set -euo pipefail

guard="$(cd "$(dirname "$0")/.." && pwd)/ycc/skills/_shared/scripts/visual-egress-guard.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
while IFS= read -r git_var; do unset "$git_var"; done < <(git rev-parse --local-env-vars)
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
cd "$tmp"
git init -q
echo "clean payload" > payload.mdx

check_remote() {
  local host="$1" expected="$2" actual=0
  git config remote.fixture.url "https://$host/org/repo.git"
  "$guard" --remote fixture --payload payload.mdx --consent plan.agent-native.com >/dev/null 2>&1 || actual=$?
  if [[ "$actual" != "$expected" ]]; then
    echo "Expected exit $expected for $host, got $actual" >&2
    exit 1
  fi
}

unset VISUAL_EGRESS_PRIVATE_HOST
check_remote git.example.com 0
check_remote git.example.ts.net 3
export VISUAL_EGRESS_PRIVATE_HOST=""
check_remote git.example.com 0
check_remote git.example.ts.net 3
export VISUAL_EGRESS_PRIVATE_HOST=git.example.com
check_remote git.example.com 3
check_remote other.example.com 0
check_remote git.example.ts.net 3
