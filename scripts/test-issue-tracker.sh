#!/usr/bin/env bash
# Regressions for the finding-skill helpers: resolve-issue-tracker.sh and
# finding-fingerprint.sh (hound, scout, warden). No network, no tracker calls.
set -euo pipefail
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd -P)"
SHARED="${SCRIPT_DIR}/../ycc/skills/_shared/scripts"
RESOLVE="${SHARED}/resolve-issue-tracker.sh"
FP="${SHARED}/finding-fingerprint.sh"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/ycc-issue-tracker.XXXXXX")"
SCRATCH="$(CDPATH='' cd -- "$SCRATCH" >/dev/null && pwd -P)"
trap 'rm -rf "$SCRATCH"' EXIT
while IFS= read -r git_var; do unset "$git_var"; done < <(git rev-parse --local-env-vars)
unset git_var
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="${SCRATCH}/gitconfig"
export HOME="${SCRATCH}/home" XDG_CONFIG_HOME="${SCRATCH}/config"
export GIT_CEILING_DIRECTORIES="$SCRATCH"
unset GH_HOST GITHUB_HOST
mkdir -p "$HOME" "${XDG_CONFIG_HOME}/ycc"
printf '[user]\n  name = t\n  email = t@example.invalid\n[init]\n  defaultBranch = main\n' >"$GIT_CONFIG_GLOBAL"

PASS=0 FAIL=0
pass() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$*"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$*" >&2; }
assert_eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: expected '$2', got '$3'"; fi; }
# value <key> <output>
value() { sed -n "s/^$1=//p" <<<"$2" | sed "s/^''$//"; }

make_repo() {
  mkdir -p "$1"
  git -C "$1" init -q -b main
  git -C "$1" commit -q --allow-empty -m init
  [[ -z "${2:-}" ]] || git -C "$1" remote add origin "$2"
}

# 1. origin on github.com → github, slug parsed (ssh and https forms)
make_repo "$SCRATCH/gh" git@github.com:acme/widgets.git
out="$(bash "$RESOLVE" "$SCRATCH/gh")"
assert_eq 'origin github ssh' github "$(value TRACKER "$out")"
assert_eq 'origin source' origin "$(value TRACKER_SOURCE "$out")"
assert_eq 'ssh slug' acme/widgets "$(value TRACKER_REPO_SLUG "$out")"
make_repo "$SCRATCH/gh2" https://github.com/acme/gadgets.git
out="$(bash "$RESOLVE" "$SCRATCH/gh2")"
assert_eq 'https slug' acme/gadgets "$(value TRACKER_REPO_SLUG "$out")"

# 2. no remote, no config → unknown/none
make_repo "$SCRATCH/bare"
out="$(bash "$RESOLVE" "$SCRATCH/bare")"
assert_eq 'unknown tracker' unknown "$(value TRACKER "$out")"
assert_eq 'unknown source' none "$(value TRACKER_SOURCE "$out")"

# 3. flag wins over everything
printf 'tracker: linear\n' >"$SCRATCH/gh/.plans-config"
out="$(bash "$RESOLVE" --tracker=JIRA "$SCRATCH/gh")"
assert_eq 'flag wins (case-insensitive)' jira "$(value TRACKER "$out")"
assert_eq 'flag source' flag "$(value TRACKER_SOURCE "$out")"

# 4. .plans-config tracker beats origin
out="$(bash "$RESOLVE" "$SCRATCH/gh")"
assert_eq 'config tracker' linear "$(value TRACKER "$out")"
assert_eq 'config source' config "$(value TRACKER_SOURCE "$out")"

# 5. jira_project implies jira; linear_team implies linear; jira first
printf 'jira_project: ENG\njira_site: acme.atlassian.net\nlinear_team: YAN\n' >"$SCRATCH/gh/.plans-config"
out="$(bash "$RESOLVE" "$SCRATCH/gh")"
assert_eq 'jira_project implies jira' jira "$(value TRACKER "$out")"
assert_eq 'jira project exported' ENG "$(value TRACKER_JIRA_PROJECT "$out")"
assert_eq 'jira site exported' acme.atlassian.net "$(value TRACKER_JIRA_SITE "$out")"
printf 'linear_team: YAN\n' >"$SCRATCH/gh/.plans-config"
out="$(bash "$RESOLVE" "$SCRATCH/gh")"
assert_eq 'linear_team implies linear' linear "$(value TRACKER "$out")"
assert_eq 'linear team exported' YAN "$(value TRACKER_LINEAR_TEAM "$out")"
rm "$SCRATCH/gh/.plans-config"

# 6. global tracker, then explicit linear store; default store does not imply linear
printf 'tracker: gitlab\n' >"${XDG_CONFIG_HOME}/ycc/config"
out="$(bash "$RESOLVE" "$SCRATCH/gh")"
assert_eq 'global tracker' gitlab "$(value TRACKER "$out")"
assert_eq 'global source' global "$(value TRACKER_SOURCE "$out")"
printf 'store: linear\n' >"${XDG_CONFIG_HOME}/ycc/config"
out="$(bash "$RESOLVE" "$SCRATCH/gh")"
assert_eq 'explicit linear store' linear "$(value TRACKER "$out")"
assert_eq 'artifact-store source' artifact-store "$(value TRACKER_SOURCE "$out")"
rm "${XDG_CONFIG_HOME}/ycc/config"
out="$(bash "$RESOLVE" "$SCRATCH/gh")"
assert_eq 'default store falls to origin' github "$(value TRACKER "$out")"

# 7. invalid values fail with stderr
if bash "$RESOLVE" --tracker=trello "$SCRATCH/gh" >/dev/null 2>"$SCRATCH/err"; then fail 'invalid flag accepted'; else pass 'invalid flag rejected'; fi
if [[ -s "$SCRATCH/err" ]]; then pass 'invalid flag diagnosed'; else fail 'invalid flag silent'; fi
printf 'tracker: trello\n' >"$SCRATCH/gh/.plans-config"
if bash "$RESOLVE" "$SCRATCH/gh" >/dev/null 2>&1; then fail 'invalid config accepted'; else pass 'invalid config rejected'; fi
rm "$SCRATCH/gh/.plans-config"

# 8. config outside the repository never leaks in
printf 'tracker: jira\n' >"$SCRATCH/.plans-config"
out="$(bash "$RESOLVE" "$SCRATCH/gh")"
assert_eq 'outer config ignored' github "$(value TRACKER "$out")"
rm "$SCRATCH/.plans-config"

# 9. resolver writes nothing
before="$(find "$SCRATCH/gh" -not -path '*/.git/*' | sort)"
bash "$RESOLVE" "$SCRATCH/gh" >/dev/null
assert_eq 'resolver writes nothing' "$before" "$(find "$SCRATCH/gh" -not -path '*/.git/*' | sort)"

# 10. fingerprints: stable, normalized, distinct, validated
a="$("$FP" warden sql-injection ./src/db.ts getUser)"
b="$("$FP" warden SQL-Injection src/db.ts ' getUser ')"
c="$("$FP" warden sql-injection 'src\db.ts' getUser)"
assert_eq 'fingerprint normalized' "$a" "$b"
assert_eq 'fingerprint backslash path' "$a" "$c"
if [[ "$a" =~ ^warden-[0-9a-f]{12}$ ]]; then pass 'fingerprint format'; else fail "fingerprint format: $a"; fi
if [[ "$a" != "$("$FP" hound sql-injection src/db.ts getUser)" ]]; then pass 'lens changes fingerprint'; else fail 'lens ignored'; fi
if [[ "$a" != "$("$FP" warden sql-injection src/db.ts getOrder)" ]]; then pass 'anchor changes fingerprint'; else fail 'anchor ignored'; fi
if [[ "$("$FP" scout todo-feature -)" =~ ^scout-[0-9a-f]{12}$ ]]; then pass 'repo-wide fingerprint'; else fail 'repo-wide fingerprint'; fi
for bad in 'bogus r p' 'hound "" p' 'hound r'; do
  if eval "\"\$FP\" $bad" >/dev/null 2>&1; then fail "fingerprint accepted: $bad"; else pass "fingerprint rejects: $bad"; fi
done

# 11. issue-tracker.md contract for Gitea/Forgejo (`tea`) re-reads and closed-without-reason
ISSUE_TRACKER_DOC="${SCRIPT_DIR}/../ycc/skills/_shared/references/issue-tracker.md"
if grep -qF -- '--limit 1000' "$ISSUE_TRACKER_DOC"; then
  fail 'issue-tracker.md still uses --limit 1000 for tea issues list'
else
  pass 'issue-tracker.md drops --limit 1000 for tea issues list'
fi
list_row="$(grep -E '^\| List[[:space:]]+\|' "$ISSUE_TRACKER_DOC" || true)"
search_row="$(grep -E '^\| Search[[:space:]]+\|' "$ISSUE_TRACKER_DOC" || true)"
for pair in "List:${list_row}" "Search:${search_row}"; do
  name="${pair%%:*}"
  row="${pair#*:}"
  if grep -qF -- '--fields index,state,title,body --output json --page' <<<"$row"; then
    pass "issue-tracker.md ${name} row requests tea JSON body fields and --page"
  else
    fail "issue-tracker.md ${name} row missing tea --fields/--output json/--page"
  fi
done
if grep -qiE 'no close reason.*declined|declined.*no close reason' "$ISSUE_TRACKER_DOC"; then
  pass 'issue-tracker.md treats closed issues with no close reason as declined'
else
  fail 'issue-tracker.md missing closed-with-no-reason -> declined rule'
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[[ "$FAIL" == 0 ]]
