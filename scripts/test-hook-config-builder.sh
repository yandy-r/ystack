#!/usr/bin/env bash
# test-hook-config-builder.sh — regression tests for hooks-workflow's
# build-hook-config.sh (YAN-3442). Commands come from the single
# ```json hook-commands block in each ycc/rules/*/hooks.md.
#   - every language renders parseable Claude JSON and Codex TOML
#   - each language with a block yields at least one hook command
#   - a malformed block or entry fails with exit 2
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILDER="${REPO_ROOT}/ycc/skills/hooks-workflow/scripts/build-hook-config.sh"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/ycc-hook-config.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT

[[ -x "$BUILDER" ]] || { echo "FAIL: builder not executable: $BUILDER" >&2; exit 1; }

FAILED=0
pass() { printf 'PASS: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; FAILED=1; }

build() { # <repo-root> <language> <target> — writes stdout to $SCRATCH/out
  env -u CLAUDE_PLUGIN_ROOT "$BUILDER" --repo-root="$1" --language="$2" --target="$3" \
    --dry-run >"${SCRATCH}/out" 2>"${SCRATCH}/err"
}

count_claude() {
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(sum(len(v) for v in d["hooks"].values()))' "$1"
}

count_codex() {
  python3 -c '
import sys, tomllib
d = tomllib.load(open(sys.argv[1], "rb"))
print(sum(len(v) for v in d.get("hooks", {}).values()))' "$1"
}

# Minimal source tree for command-free and malformed inputs.
MIN="${SCRATCH}/min"
mkdir -p "${MIN}/ycc/rules/python" \
  "${MIN}/ycc/skills/_shared/references" "${MIN}/ycc/skills/hooks-workflow/references"
cp "${REPO_ROOT}/ycc/skills/_shared/references/target-capability-matrix.md" \
  "${MIN}/ycc/skills/_shared/references/"
cp -R "${REPO_ROOT}/ycc/skills/hooks-workflow/references/templates" \
  "${MIN}/ycc/skills/hooks-workflow/references/templates"

mkdir -p "${MIN}/ycc/rules/empty"
printf '# No commands\n' >"${MIN}/ycc/rules/empty/hooks.md"

rc=0
build "$REPO_ROOT" common claude || rc=$?
if [[ "$rc" -eq 2 ]] && grep -qF 'unknown language "common"' "${SCRATCH}/err"; then
  pass "common is no longer a hook language"
else
  fail "expected unknown language for common"
fi

for lang in empty golang python rust typescript web; do
  root="$REPO_ROOT"
  [[ "$lang" == "empty" ]] && root="$MIN"

  if build "$root" "$lang" claude && n="$(count_claude "${SCRATCH}/out" 2>/dev/null)"; then
    if [[ ( "$lang" == "empty" && "$n" -eq 0 ) || ( "$lang" != "empty" && "$n" -gt 0 ) ]]; then
      pass "$lang/claude: valid JSON with $n hook command(s)"
    else
      fail "$lang/claude: valid JSON but unexpected hook count $n"
    fi
  else
    fail "$lang/claude: build failed or output is not valid JSON: $(head -c 300 "${SCRATCH}/out" "${SCRATCH}/err" | tr '\n' ' ')"
  fi

  if build "$root" "$lang" codex && n="$(count_codex "${SCRATCH}/out" 2>/dev/null)"; then
    if [[ ( "$lang" == "empty" && "$n" -eq 0 ) || ( "$lang" != "empty" && "$n" -gt 0 ) ]]; then
      pass "$lang/codex: valid TOML with $n hook command(s)"
    else
      fail "$lang/codex: valid TOML but unexpected hook count $n"
    fi
  else
    fail "$lang/codex: build failed or output is not valid TOML: $(head -c 300 "${SCRATCH}/out" "${SCRATCH}/err" | tr '\n' ' ')"
  fi

  if build "$root" "$lang" cursor && grep -qF "<!-- Event: PostToolUse -->" "${SCRATCH}/out"; then
    pass "$lang/cursor: advisory output"
  else
    fail "$lang/cursor: missing advisory output"
  fi
done

expect_exit2() { # <label> <hooks.md body>
  printf '%s\n' "$2" >"${MIN}/ycc/rules/python/hooks.md"
  local rc=0
  build "$MIN" python claude || rc=$?
  if [[ "$rc" -eq 2 ]] && grep -q "hook-commands" "${SCRATCH}/err"; then
    pass "$1: exit 2 with an actionable message"
  else
    fail "$1: expected exit 2 naming hook-commands, got $rc: $(tr '\n' ' ' <"${SCRATCH}/err" | cut -c1-300)"
  fi
}

FENCE='```'
expect_exit2 "invalid JSON" "${FENCE}json hook-commands
[ { \"event\": \"Stop\", ]
${FENCE}"
expect_exit2 "unknown event" "${FENCE}json hook-commands
[ { \"event\": \"Start\", \"matcher\": \"\", \"command\": \"true\" } ]
${FENCE}"
expect_exit2 "missing command" "${FENCE}json hook-commands
[ { \"event\": \"Stop\", \"matcher\": \"\" } ]
${FENCE}"
expect_exit2 "two blocks" "${FENCE}json hook-commands
[]
${FENCE}
${FENCE}json hook-commands
[]
${FENCE}"

# Quotes and backslashes in a command survive into the JSON output unchanged.
CMD='printf "%s\n" "a\b" | grep -c x'
python3 -c '
import json, sys
print("```json hook-commands\n" + json.dumps([{"event": "Stop", "matcher": "", "command": sys.argv[1]}]) + "\n```")' \
  "$CMD" >"${MIN}/ycc/rules/python/hooks.md"
if build "$MIN" python claude && got="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["hooks"]["Stop"][0]["hooks"][0]["command"])' "${SCRATCH}/out")" \
  && [[ "$got" == "$CMD" ]]; then
  pass "special characters round-trip into Claude JSON"
else
  fail "special characters did not round-trip: $(head -c 300 "${SCRATCH}/out" | tr '\n' ' ')"
fi

if [[ "$FAILED" -ne 0 ]]; then
  echo "test-hook-config-builder.sh: FAILED" >&2
  exit 1
fi
echo "test-hook-config-builder.sh: all checks passed"
