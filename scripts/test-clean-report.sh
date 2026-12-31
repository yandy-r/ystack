#!/usr/bin/env bash
# test-clean-report.sh — clean skill report generation regressions (YAN-1290 / GH #464).
#
# Runs ycc/skills/clean/scripts/generate-report.sh against throwaway scratch
# targets and verifies:
#   - an empty findings file (no `###` entries) counts as 0 and does not abort
#     the category loop (the old `grep -c ... || echo 0` printed "0\n0")
#   - populated and mixed (empty + populated) categories sum into the total
#   - per-category rows and the executive-summary total in the report
#   - a missing category file is skipped
#   - a failed findings read (grep exit > 1) fails with exit 2, no success banner, no report left behind
#   - a failed placeholder rewrite (sed failure) fails with exit 2, no success banner, no report or .tmp left behind
#   - an inaccessible target dir exits 1 ("Cannot access directory")
#   - usage errors keep exit 1
set -euo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "$(dirname "$SELF")/.." && pwd)"
SCRIPT="${REPO_ROOT}/ycc/skills/clean/scripts/generate-report.sh"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/ycc-clean-report.XXXXXX")"
# Restore permissions first: the inaccessible-dir scenario chmods a scratch dir to 000.
trap 'chmod -R u+rwx "$SCRATCH" 2>/dev/null || true; rm -rf "$SCRATCH"' EXIT

FAILED=0
pass() { printf 'PASS: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; FAILED=1; }

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then pass "$label"; else fail "$label: expected '$expected' got '$actual'"; fi
}

assert_contains() {
  local label="$1" needle="$2" haystack="$3"
  if [[ "$haystack" == *"$needle"* ]]; then pass "$label"; else fail "$label: missing '$needle'"; fi
}

assert_not_contains() {
  local label="$1" needle="$2" haystack="$3"
  if [[ "$haystack" != *"$needle"* ]]; then pass "$label"; else fail "$label: unexpected '$needle'"; fi
}

[[ -x "$SCRIPT" ]] || { printf 'FAIL: %s is not executable\n' "$SCRIPT" >&2; exit 1; }

# new_target <name> -> echoes the scratch target dir with an empty findings dir
new_target() {
  local dir="${SCRATCH}/$1"
  mkdir -p "${dir}/.cleanup-analysis/findings"
  printf '%s' "$dir"
}

EMPTY_FINDINGS=$'# Code\n\n## x\n'
ONE_FINDING=$'# B\n\n## x\n### junk.tmp\n- **Total Size**: 1 B\n'
TWO_FINDINGS=$'# A\n\n## x\n### a.png\n### b.png\n- **Total Size**: 2 KB\n'

# run <target> -> sets RC, OUT, ERR. When SHIM_BIN is set it is prepended to
# PATH for this invocation only.
run() {
  RC=0
  OUT="$(PATH="${SHIM_BIN:+${SHIM_BIN}:}${PATH}" "$SCRIPT" "$1" 2>"${SCRATCH}/stderr")" || RC=$?
  ERR="$(cat "${SCRATCH}/stderr" 2>/dev/null || true)"
}

# make_shim <bin-dir> <name> <fail-pattern> <exit-code> <message>
# Writes <bin-dir>/<name>: exits <exit-code> with <message> on stderr when any
# argument matches the shell glob <fail-pattern>; otherwise execs the real tool
# (resolved before any PATH change).
make_shim() {
  local bin="$1" name="$2" pattern="$3" code="$4" message="$5" real
  real="$(command -v "$name")"
  mkdir -p "$bin"
  cat >"${bin}/${name}" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  case "\$arg" in
    ${pattern}) echo "${message}" >&2; exit ${code} ;;
  esac
done
exec "${real}" "\$@"
EOF
  chmod +x "${bin}/${name}"
}

exists() { if [[ -e "$1" ]]; then echo yes; else echo no; fi; }

# --- 1. empty and populated categories (issue repro) -------------------------
# Categories are visited in associative-array order, not a fixed order, so the
# empty file may be counted before or after the populated one.
t="$(new_target repro)"
printf '%s' "$EMPTY_FINDINGS" >"${t}/.cleanup-analysis/findings/code-files.md"
printf '%s' "$ONE_FINDING" >"${t}/.cleanup-analysis/findings/binaries.md"
run "$t"
report="$(cat "${t}/.cleanup-analysis/cleanup-report.md" 2>/dev/null || true)"
assert_eq "repro: exit 0" "0" "$RC"
assert_contains "repro: stdout total is 1" "Total files identified: 1" "$OUT"
assert_contains "repro: code-files counted as 0" "code-files: 0 files" "$OUT"
assert_contains "repro: binaries counted as 1" "binaries: 1 files" "$OUT"
assert_contains "repro: report header total" "**Total Files Analyzed**: 1" "$report"
assert_contains "repro: report summary total" "identified **1** unnecessary files" "$report"
assert_contains "repro: binaries row in stats table" "| Binaries       | 1     |" "$report"
assert_contains "repro: code-files row in stats table" "| Code Files     | 0     |" "$report"
assert_contains "repro: binaries section included" "### junk.tmp" "$report"

# --- 2. only empty findings --------------------------------------------------
t="$(new_target all-empty)"
printf '%s' "$EMPTY_FINDINGS" >"${t}/.cleanup-analysis/findings/code-files.md"
printf '%s' "$EMPTY_FINDINGS" >"${t}/.cleanup-analysis/findings/docker.md"
run "$t"
assert_eq "all-empty: exit 0" "0" "$RC"
assert_contains "all-empty: total is 0" "Total files identified: 0" "$OUT"
assert_contains "all-empty: success banner" "Report generated successfully" "$OUT"
RC=0
OUT="$("${REPO_ROOT}/ycc/skills/clean/scripts/validate-safety.sh" "${t}/.cleanup-analysis/cleanup-report.md")" || RC=$?
assert_eq "all-empty: safety passes" 0 "$RC"
assert_contains "all-empty: no paths" "File count reasonable: 0 files" "$OUT"

# --- 3. populated categories sum --------------------------------------------
t="$(new_target populated)"
printf '%s' "$TWO_FINDINGS" >"${t}/.cleanup-analysis/findings/assets.md"
printf '%s' "$ONE_FINDING" >"${t}/.cleanup-analysis/findings/binaries.md"
printf '%s' "$EMPTY_FINDINGS" >"${t}/.cleanup-analysis/findings/config.md"
printf '%s' "$TWO_FINDINGS" >"${t}/.cleanup-analysis/findings/documentation.md"
run "$t"
report="$(cat "${t}/.cleanup-analysis/cleanup-report.md" 2>/dev/null || true)"
assert_eq "populated: exit 0" "0" "$RC"
assert_contains "populated: total is 5" "Total files identified: 5" "$OUT"
assert_contains "populated: report header total" "**Total Files Analyzed**: 5" "$report"
assert_contains "populated: assets row" "| Assets         | 2     | 2 KB  |" "$report"
assert_contains "populated: config row (empty)" "| Config         | 0     | 0 B   |" "$report"

# --- 4. missing categories are skipped --------------------------------------
t="$(new_target missing)"
printf '%s' "$ONE_FINDING" >"${t}/.cleanup-analysis/findings/binaries.md"
run "$t"
assert_eq "missing: exit 0" "0" "$RC"
assert_contains "missing: total is 1" "Total files identified: 1" "$OUT"
assert_not_contains "missing: absent category not listed" "docker:" "$OUT"

# --- 5. failed findings read fails with exit 2 ------------------------------
# A grep shim exits 2 (the read-error status) for binaries.md only. A stale
# report from an earlier run must not survive the failure.
t="$(new_target unreadable)"
printf '%s' "$ONE_FINDING" >"${t}/.cleanup-analysis/findings/binaries.md"
printf 'stale\n' >"${t}/.cleanup-analysis/cleanup-report.md"
make_shim "${SCRATCH}/shim-grep" grep '*findings/binaries.md' 2 'grep: shim: simulated read error'
SHIM_BIN="${SCRATCH}/shim-grep" run "$t"
assert_eq "unreadable: exit 2" "2" "$RC"
assert_not_contains "unreadable: no success banner" "Report generated successfully" "$OUT"
assert_contains "unreadable: findings read error reported" "Failed to read findings file" "$ERR"
assert_contains "unreadable: stderr explains failure" "Failed to generate report" "$ERR"
assert_eq "unreadable: no report left behind" "no" "$(exists "${t}/.cleanup-analysis/cleanup-report.md")"
assert_eq "unreadable: no .tmp left behind" "no" "$(exists "${t}/.cleanup-analysis/cleanup-report.md.tmp")"

# --- 6. failed placeholder rewrite fails with exit 2 -------------------------
# A sed shim exits 4 for the TIMESTAMP_PLACEHOLDER rewrite in replace_in_file
# (the redirect has already created the .tmp file by then).
t="$(new_target rewrite-fail)"
printf '%s' "$ONE_FINDING" >"${t}/.cleanup-analysis/findings/binaries.md"
make_shim "${SCRATCH}/shim-sed" sed '*TIMESTAMP_PLACEHOLDER*' 4 'sed: shim: simulated write error'
SHIM_BIN="${SCRATCH}/shim-sed" run "$t"
assert_eq "rewrite-fail: exit 2" "2" "$RC"
assert_not_contains "rewrite-fail: no success banner" "Report generated successfully" "$OUT"
assert_contains "rewrite-fail: stderr explains failure" "Failed to generate report" "$ERR"
assert_eq "rewrite-fail: no report left behind" "no" "$(exists "${t}/.cleanup-analysis/cleanup-report.md")"
assert_eq "rewrite-fail: no .tmp left behind" "no" "$(exists "${t}/.cleanup-analysis/cleanup-report.md.tmp")"

# --- 7. inaccessible target dir exits 1 --------------------------------------
# Needs real permissions; skipped when they are not enforced (running as root).
mkdir -p "${SCRATCH}/locked"
chmod 000 "${SCRATCH}/locked"
if (cd "${SCRATCH}/locked") 2>/dev/null; then
  printf 'SKIP: inaccessible target dir (permissions not enforced, running as root?)\n'
else
  run "${SCRATCH}/locked"
  assert_eq "inaccessible: exit 1" "1" "$RC"
  assert_contains "inaccessible: stderr explains failure" "Cannot access directory" "$ERR"
  assert_not_contains "inaccessible: no success banner" "Report generated successfully" "$OUT"
fi
chmod 755 "${SCRATCH}/locked"

# --- 8. usage errors keep exit 1 --------------------------------------------
run "${SCRATCH}/does-not-exist"
assert_eq "usage: missing target dir exits 1" "1" "$RC"
mkdir -p "${SCRATCH}/no-findings"
run "${SCRATCH}/no-findings"
assert_eq "usage: missing findings dir exits 1" "1" "$RC"

# --- 9. validate generated findings, excluding category and summary headings (YAN-3605) ---
validate_findings() {
  local target
  target="$(new_target "$1")"
  if [[ $# -eq 3 ]]; then
    printf '%s' "$3" >"$target/.cleanupignore"
  fi
  printf '# Code\nGenerated today\nTarget directory\n\n## Findings\n### %s\n\n## Summary\n### README.md\n' "$2" \
    >"${target}/.cleanup-analysis/findings/code-files.md"
  run "$target"
  assert_eq "$1: report generated" 0 "$RC"
  RC=0
  OUT="$("${REPO_ROOT}/ycc/skills/clean/scripts/validate-safety.sh" "${target}/.cleanup-analysis/cleanup-report.md")" || RC=$?
}

validate_findings protected $'package.json\n### node_modules/x/y.js\n### certs/server.key'
assert_eq "protected: rejected" 1 "$RC"
assert_contains "protected: manifest" "Protected file found in removal list: package.json" "$OUT"
assert_contains "protected: dependency" "Protected directory found in removal list: node_modules" "$OUT"
assert_contains "protected: key" "VIOLATION: Security-sensitive file" "$OUT"
validate_findings key 'certs/server.key'
assert_eq "key alone: rejected" 1 "$RC"
validate_findings safe 'old files/monkey.tmp'
assert_eq "safe: accepted" 0 "$RC"
assert_contains "safe: only the finding counted" "File count reasonable: 1 files" "$OUT"

# --- 10. match .cleanupignore globs against report paths (YAN-3849) ----------
rules=$'# ignored\n\n*.log\n/archive/*.bak\n/keep/\nnotes?.txt'
validate_findings ignored $'old files/app.log\n### archive/old.bak\n### keep/sub/file.txt\n### notes1.txt' "$rules"
assert_eq "ignored: cleanup blocked" 1 "$RC"
for pattern in '*.log' '/archive/*.bak' '/keep/' 'notes?.txt'; do
  assert_contains "ignored: $pattern" "Custom protected item found in removal list: $pattern" "$OUT"
done
validate_findings unmatched $'app.log.bak\n### archive/sub/old.bak\n### sub/keep/file.txt\n### notes12.txt\n### notes1Xtxt\n### keep' "$rules"
assert_eq "unmatched: cleanup allowed" 0 "$RC"

# The default invocation uses a relative report even for absolute findings.
t="$(new_target absolute)"
printf '/keep/\n' >"$t/.cleanupignore"
printf '## Findings\n### %s/keep/file.txt\n' "$t" >"$t/.cleanup-analysis/cleanup-report.md"
RC=0
OUT="$(cd "$t" && "${REPO_ROOT}/ycc/skills/clean/scripts/validate-safety.sh" ./.cleanup-analysis/cleanup-report.md)" || RC=$?
assert_eq "absolute finding: cleanup blocked" 1 "$RC"
assert_contains "absolute finding: rooted rule" "Custom protected item found in removal list: /keep/" "$OUT"

# --- 11. enforce the safety reference independently of .cleanupignore (YAN-3850) ---
for candidate in .env app/.env.local .envrc Gemfile lib/composer.json poetry.lock \
  src/vite.config.ts .github/workflows/build.yml app/.cache/item bin certs/server.pem \
  db/archive.sqlite3 app/credentials.yml; do
  validate_findings "policy-${candidate//\//-}" "$candidate"
  assert_eq "$candidate alone: blocked" 1 "$RC"
done
validate_findings lookalikes $'some.env.txt\n### Gemfile.old\n### composerXjson\n### xcache/file\n### bin-old/a\n### docs/build.yml\n### .github/workflows/sub/test.yml'
assert_eq "policy: near misses allowed" 0 "$RC"

# A broken bundle must never silently fall back to an empty policy.
mkdir -p "$SCRATCH/skill/scripts" "$SCRATCH/skill/references"
cp "$REPO_ROOT/ycc/skills/clean/scripts/validate-safety.sh" "$SCRATCH/skill/scripts/"
printf '%s\n' '```text' 'directory tmp/' 'file Gemfile' '```' >"$SCRATCH/skill/references/safety-config.md"
RC=0
OUT="$("$SCRATCH/skill/scripts/validate-safety.sh" "$SCRATCH/lookalikes/.cleanup-analysis/cleanup-report.md")" || RC=$?
assert_eq "policy: incomplete list blocks cleanup" 1 "$RC"
assert_contains "policy: explains invalid configuration" "Invalid cleanup safety policy" "$OUT"

if [[ "$FAILED" -ne 0 ]]; then
  echo "test-clean-report.sh: FAILED" >&2
  exit 1
fi
echo "test-clean-report.sh: all checks passed"
