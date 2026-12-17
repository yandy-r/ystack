#!/usr/bin/env bash
# Regressions for the pr-evidence skill helpers: change classification, the
# benchmark report and capture-ui.mjs's Playwright lookup. Hermetic: builds
# throwaway git repos, JSON fixtures and stub Playwright packages.
set -euo pipefail
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd -P)"
HELPERS="${SCRIPT_DIR}/../ycc/skills/pr-evidence/scripts"
CLASSIFY="${HELPERS}/classify-change.sh"
REPORT="${HELPERS}/bench_report.py"
CAPTURE="${HELPERS}/capture-ui.mjs"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/ycc-pr-evidence.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
PASS=0 FAIL=0
pass() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$*"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$*" >&2; }
check() {
  local label="$1"
  shift
  if "$@"; then pass "$label"; else fail "$label"; fi
}
expect_line() {
  local label="$1" needle="$2" haystack="$3"
  if grep -qxF -- "$needle" <<<"$haystack"; then pass "$label"; else fail "$label: missing '$needle' in: $haystack"; fi
}

# Isolate from hook-provided git environment and user config.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

new_repo() {
  local dir="$1"
  git init -q -b main "$dir"
  echo base >"$dir/README.md"
  git -C "$dir" add -A && git -C "$dir" commit -qm "chore: init"
  git -C "$dir" switch -qc feature
}

commit_file() {
  local dir="$1" path="$2" msg="$3"
  mkdir -p "$dir/$(dirname "$path")"
  echo "change $RANDOM" >>"$dir/$path"
  git -C "$dir" add -A && git -C "$dir" commit -qm "$msg"
}

classify() { (cd "$1" && "$CLASSIFY" --base main); }

# --- classify-change.sh -------------------------------------------------------
repo="$SCRATCH/ui"
new_repo "$repo"
commit_file "$repo" src/components/Button.tsx "feat(ui): rounder buttons"
commit_file "$repo" src/components/Button.test.tsx "test: button"
out="$(classify "$repo")"
expect_line "ui: kind" "kind=ui" "$out"
expect_line "ui: tests excluded from count" "ui_files=1" "$out"

repo="$SCRATCH/perf"
new_repo "$repo"
commit_file "$repo" src/parser.rs "perf(parser): avoid reallocations"
out="$(classify "$repo")"
expect_line "perf: kind" "kind=perf" "$out"
expect_line "perf: reasons" "perf_reasons=commit-type,keyword" "$out"

repo="$SCRATCH/both"
new_repo "$repo"
commit_file "$repo" styles/app.css "feat: new theme"
commit_file "$repo" benches/render.rs "chore: add render bench"
out="$(classify "$repo")"
expect_line "ui+perf: kind" "kind=ui+perf" "$out"
expect_line "ui+perf: bench files" "perf_reasons=bench-files" "$out"

repo="$SCRATCH/deleted"
new_repo "$repo"
mkdir -p "$repo/src" && echo "a{}" >"$repo/src/banner.css"
git -C "$repo" switch -q main && git -C "$repo" add -A && git -C "$repo" commit -qm "feat: banner"
git -C "$repo" switch -q feature && git -C "$repo" rebase -q main
git -C "$repo" rm -q src/banner.css && git -C "$repo" commit -qm "fix: drop banner"
out="$(classify "$repo")"
expect_line "deleted UI file: kind" "kind=ui" "$out"
expect_line "deleted UI file: counted" "ui_files=1" "$out"

repo="$SCRATCH/none"
new_repo "$repo"
commit_file "$repo" docs/guide.md "docs: perfect the guide"
commit_file "$repo" src/lib.swift "fix: handle nil"
out="$(classify "$repo")"
expect_line "behavior: non-UI native source is not UI" "kind=behavior" "$out"
expect_line "behavior: docs not counted as code" "code_files=1" "$out"

repo="$SCRATCH/docs-only"
new_repo "$repo"
commit_file "$repo" docs/guide.md "docs: perfect the guide"
commit_file "$repo" .github/workflows/ci.yml "ci: cache deps"
commit_file "$repo" package-lock.json "chore(deps): bump"
out="$(classify "$repo")"
expect_line "none: docs, CI and lockfile only" "kind=none" "$out"
expect_line "none: behavior off" "behavior=0" "$out"

repo="$SCRATCH/txt"
new_repo "$repo"
commit_file "$repo" CMakeLists.txt "build: add target"
out="$(classify "$repo")"
expect_line "behavior: build .txt is code" "kind=behavior" "$out"

repo="$SCRATCH/readme-txt"
new_repo "$repo"
commit_file "$repo" README.txt "docs: readme"
out="$(classify "$repo")"
expect_line "none: README.txt is docs" "kind=none" "$out"

repo="$SCRATCH/skill-md"
new_repo "$repo"
commit_file "$repo" ycc/skills/demo/SKILL.md "feat(demo): new trigger"
out="$(classify "$repo")"
expect_line "behavior: skill Markdown is agent behavior" "kind=behavior" "$out"
expect_line "none: 'perfect' is not a perf keyword" "perf=0" "$out"

if (cd "$repo" && "$CLASSIFY" --base no-such-ref) >/dev/null 2>"$SCRATCH/err"; then
  fail "unknown base ref should fail"
elif [[ -s "$SCRATCH/err" ]]; then pass "unknown base ref fails with a diagnostic"; else fail "unknown base ref: no diagnostic"; fi

# --- bench_report.py ----------------------------------------------------------
cat >"$SCRATCH/samples.json" <<'JSON'
{"benchmarks": [
  {"name": "fast", "unit": "s", "lower_is_better": true,
   "base": [1.00, 1.01, 0.99, 1.00, 1.02, 0.98, 1.00, 1.01, 0.99, 1.00],
   "head": [0.80, 0.81, 0.79, 0.80, 0.82, 0.78, 0.80, 0.81, 0.79, 0.80]},
  {"name": "slow", "unit": "s", "lower_is_better": true,
   "base": [1.00, 1.01, 0.99, 1.00, 1.02, 0.98, 1.00, 1.01, 0.99, 1.00],
   "head": [1.30, 1.31, 1.29, 1.30, 1.32, 1.28, 1.30, 1.31, 1.29, 1.30]},
  {"name": "flat", "unit": "s", "lower_is_better": true,
   "base": [1.00, 1.01, 0.99, 1.00, 1.02, 0.98, 1.00, 1.01, 0.99, 1.00],
   "head": [1.00, 1.01, 0.99, 1.00, 1.02, 0.98, 1.00, 1.01, 0.99, 1.00]},
  {"name": "throughput", "unit": "req/s", "lower_is_better": false,
   "base": [100, 101, 99, 100, 102], "head": [150, 151, 149, 150, 152]}
]}
JSON
python3 "$REPORT" --samples "$SCRATCH/samples.json" --json "$SCRATCH/r.json" --svg "$SCRATCH/c.svg" --md "$SCRATCH/t.md"
verdicts="$(python3 -c 'import json,sys; print(" ".join(r["name"]+"="+r["verdict"] for r in json.load(open(sys.argv[1]))["results"]))' "$SCRATCH/r.json")"
check "samples verdicts ($verdicts)" test "$verdicts" = "fast=improved slow=regressed flat=no change throughput=improved"
check "svg chart written" grep -q 'regressed' "$SCRATCH/c.svg"
check "markdown table written" grep -q '| fast |' "$SCRATCH/t.md"

# hyperfine 1.x layout ("command" + "times") and 2.x layout ("name" + "measurements").
cat >"$SCRATCH/hf1.json" <<'JSON'
{"results": [
  {"command": "base:cli", "times": [0.20, 0.21, 0.19, 0.20, 0.20]},
  {"command": "head:cli", "times": [0.10, 0.11, 0.09, 0.10, 0.10]}
]}
JSON
cat >"$SCRATCH/hf2.json" <<'JSON'
{"results": [
  {"name": "base:cli2", "command": "x", "measurements": [
    {"time_wall_clock": {"value": 0.1}, "memory_peak_resident": {"value": 1000}},
    {"time_wall_clock": {"value": 0.1}, "memory_peak_resident": {"value": 1000}},
    {"time_wall_clock": {"value": 0.1}, "memory_peak_resident": {"value": 1000}}]},
  {"name": "head:cli2", "command": "y", "measurements": [
    {"time_wall_clock": {"value": 0.1}, "memory_peak_resident": {"value": 2000}},
    {"time_wall_clock": {"value": 0.1}, "memory_peak_resident": {"value": 2000}},
    {"time_wall_clock": {"value": 0.1}, "memory_peak_resident": {"value": 2000}}]}
]}
JSON
python3 "$REPORT" --hyperfine "$SCRATCH/hf1.json" --hyperfine "$SCRATCH/hf2.json" --json "$SCRATCH/h.json" >/dev/null
verdicts="$(python3 -c 'import json,sys; print(" ".join(r["name"]+"="+r["verdict"] for r in json.load(open(sys.argv[1]))["results"]))' "$SCRATCH/h.json")"
check "hyperfine 1.x and 2.x parsing ($verdicts)" test "$verdicts" = "cli=improved cli2=no change cli2 (peak memory)=regressed"

echo '{"results": [{"command": "unnamed", "times": [1, 2]}]}' >"$SCRATCH/bad.json"
if python3 "$REPORT" --hyperfine "$SCRATCH/bad.json" >/dev/null 2>"$SCRATCH/err"; then
  fail "unnamed hyperfine command should fail"
elif grep -q 'base:<bench>' "$SCRATCH/err"; then pass "unnamed hyperfine command explains naming"; else fail "unnamed command: wrong diagnostic"; fi

# --- capture-ui.mjs Playwright lookup -----------------------------------------
# A stub package whose chromium.launch() prints a marker and exits, so `render`
# proves which package loaded without a real browser.
stub_playwright() {
  local dir="$1/node_modules/$2"
  mkdir -p "$dir"
  printf '{"name":"%s","version":"0.0.0","main":"index.js"}\n' "$2" >"$dir/package.json"
  printf 'module.exports = { chromium: { launch: async () => { console.log("STUB:%s"); process.exit(0); } } };\n' "$2" >"$dir/index.js"
}
render_in() { (cd "$1" && node "$2" render --input in.svg --out out.png 2>&1); }

if command -v node >/dev/null 2>&1; then
  proj="$SCRATCH/pw-project"
  mkdir -p "$proj" && echo '<svg xmlns="http://www.w3.org/2000/svg"/>' >"$proj/in.svg"
  stub_playwright "$proj" playwright
  out="$(render_in "$proj" "$CAPTURE" || true)"
  expect_line "capture-ui: loads cwd-local playwright" "STUB:playwright" "$out"

  proj="$SCRATCH/pw-test-only"
  mkdir -p "$proj" && echo '<svg xmlns="http://www.w3.org/2000/svg"/>' >"$proj/in.svg"
  stub_playwright "$proj" @playwright/test
  out="$(render_in "$proj" "$CAPTURE" || true)"
  expect_line "capture-ui: loads cwd-local @playwright/test" "STUB:@playwright/test" "$out"

  # Playwright next to the script but not in the project must not be used.
  tool="$SCRATCH/pw-tool"
  mkdir -p "$tool" && cp "$CAPTURE" "$tool/capture-ui.mjs"
  stub_playwright "$tool" playwright
  proj="$SCRATCH/pw-none"
  mkdir -p "$proj" && echo '<svg xmlns="http://www.w3.org/2000/svg"/>' >"$proj/in.svg"
  if out="$(render_in "$proj" "$tool/capture-ui.mjs")"; then
    fail "capture-ui: script-relative-only Playwright should be rejected: $out"
  elif grep -qF 'Playwright not found in this project. Install it here' <<<"$out"; then
    pass "capture-ui: rejects script-relative-only Playwright with install message"
  else fail "capture-ui: script-relative-only: wrong diagnostic: $out"; fi
else
  printf 'SKIP: capture-ui Playwright lookup (node not on PATH)\n'
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
