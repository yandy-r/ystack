#!/usr/bin/env bash
# test-helper-root-discovery.sh — source-checkout discovery for the helper that
# needs canonical repo sources (YAN-1199 / GH #334):
#   - build-hook-config.sh    (needs ycc/rules/*/hooks.md, capability matrix, templates)
#
# Runs every generated copy of the helper (claude, cursor, codex, opencode,
# agents, omp, opencode npm package) from throwaway scratch directories and asserts:
#   - unrelated cwd, no args: resolves the checkout that holds the helper
#   - explicit --repo-root=<repo> and a nested path inside it
#   - a detached copy (simulating a native or file-copy install) outside any
#     checkout fails with exit 2 and an actionable --repo-root message
#   - the same detached copy run from inside the checkout succeeds
#   - a marketplace-only fake root and an unsuitable explicit root are rejected
#     (explicit input is authoritative: no fallthrough to PWD)
#   - a minimal source tree whose path contains spaces is accepted
set -euo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "$(dirname "$SELF")/.." && pwd)"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/ycc-helper-roots.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT

FAILED=0
pass() { printf 'PASS: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; FAILED=1; }

CLEAN_ENV=(env -u CLAUDE_PLUGIN_ROOT -u CURSOR_PLUGIN_ROOT)

OUT_F="${SCRATCH}/stdout"
ERR_F="${SCRATCH}/stderr"
RC=0

# run <cwd> <cmd...> — sets RC and fills OUT_F / ERR_F.
run() {
  local cwd="$1"
  shift
  RC=0
  (cd "$cwd" && "${CLEAN_ENV[@]}" "$@") >"$OUT_F" 2>"$ERR_F" || RC=$?
}

assert_rc_in() { # <label> <allowed-rc-regex> — checks RC
  local label="$1" allowed="$2"
  if [[ "$RC" =~ ^(${allowed})$ ]]; then
    pass "$label (exit $RC)"
  else
    fail "$label: expected exit ${allowed}, got ${RC}: $(tr '\n' ' ' <"$ERR_F" | cut -c1-300)"
  fi
}

assert_builder_ok() { # <label> [expected-root]
  local label="$1" root="${2:-$REPO_ROOT}"
  assert_rc_in "$label" "0"
  if grep -qF "hooks-workflow: advisory — Cursor does not execute hooks natively" "$OUT_F" \
    && grep -qF "<!-- Event: PostToolUse -->" "$OUT_F"; then
    pass "$label: cursor advisory output for PostToolUse"
  else
    fail "$label: missing cursor advisory/PostToolUse marker: $(tr '\n' ' ' <"$OUT_F" | cut -c1-300)"
  fi
  if grep -qF "repo root is ${root}" "$ERR_F"; then
    pass "$label: resolved ${root}"
  else
    fail "$label: stderr does not name ${root}: $(tr '\n' ' ' <"$ERR_F" | cut -c1-300)"
  fi
}

assert_exit2_actionable() { # <label>
  local label="$1"
  assert_rc_in "$label" "2"
  if grep -qF -- "--repo-root" "$ERR_F"; then
    pass "$label: message mentions --repo-root"
  else
    fail "$label: message lacks --repo-root: $(tr '\n' ' ' <"$ERR_F" | cut -c1-300)"
  fi
}

# label | bundle dir to detach | builder (relative to bundle dir)
BUNDLE_SPECS=(
  "claude|ycc/skills|hooks-workflow/scripts/build-hook-config.sh"
  "cursor|packages/cursor/ycc|skills/hooks-workflow/scripts/build-hook-config.sh"
  "codex|.codex-plugin/ycc|skills/hooks-workflow/scripts/build-hook-config.sh"
  "opencode|.opencode-plugin|skills/hooks-workflow/scripts/build-hook-config.sh"
  "agents|.agents-plugin|skills/hooks-workflow/scripts/build-hook-config.sh"
  "omp|packages/omp/ycc|skills/hooks-workflow/scripts/build-hook-config.sh"
  "opencode-npm|packages/opencode/ycc-opencode|skills/hooks-workflow/scripts/build-hook-config.sh"
)

BUILDER_ARGS=(--language=python --target=cursor --event=PostToolUse --dry-run)

UNRELATED="${SCRATCH}/unrelated cwd"
mkdir -p "$UNRELATED"

# Marketplace-only lookalike root: both manifests, no ycc sources.
FAKE_MARKET="${SCRATCH}/fake-marketplace"
mkdir -p "${FAKE_MARKET}/.claude-plugin" "${FAKE_MARKET}/.cursor-plugin"
printf '{}\n' >"${FAKE_MARKET}/.claude-plugin/marketplace.json"
printf '{}\n' >"${FAKE_MARKET}/.cursor-plugin/marketplace.json"

# Existing directory that is not a checkout (and has no checkout ancestor).
UNSUITABLE="${SCRATCH}/unsuitable root"
mkdir -p "$UNSUITABLE"

for spec in "${BUNDLE_SPECS[@]}"; do
  IFS='|' read -r label bundle_rel builder_rel <<<"$spec"
  bundle_dir="${REPO_ROOT}/${bundle_rel}"
  builder="${bundle_dir}/${builder_rel}"

  if [[ ! -f "$builder" ]]; then fail "${label}: builder missing: ${builder}"; continue; fi

  # --- In-checkout copy, unrelated cwd, no args -----------------------------
  run "$UNRELATED" bash "$builder" "${BUILDER_ARGS[@]}"
  assert_builder_ok "${label} builder: unrelated cwd"

  # --- Explicit --repo-root / nested path ----------------------------------
  run "$UNRELATED" bash "$builder" "${BUILDER_ARGS[@]}" "--repo-root=${REPO_ROOT}"
  assert_builder_ok "${label} builder: --repo-root"
  run "$UNRELATED" bash "$builder" "${BUILDER_ARGS[@]}" "--repo-root=${REPO_ROOT}/docs"
  assert_builder_ok "${label} builder: nested --repo-root"

  # --- Detached copy (native / file-copy install simulation) -----------------
  detached="${SCRATCH}/home/${label}/.${label}/skills"
  mkdir -p "$(dirname "$detached")"
  cp -a "$bundle_dir" "$detached"
  d_builder="${detached}/${builder_rel}"

  run "$UNRELATED" bash "$d_builder" "${BUILDER_ARGS[@]}"
  assert_exit2_actionable "${label} detached builder: unrelated cwd"

  run "$REPO_ROOT" bash "$d_builder" "${BUILDER_ARGS[@]}"
  assert_builder_ok "${label} detached builder: cwd = checkout"

  run "$UNRELATED" bash "$d_builder" "${BUILDER_ARGS[@]}" "--repo-root=${REPO_ROOT}"
  assert_builder_ok "${label} detached builder: --repo-root"

  # --- Rejections ------------------------------------------------------------
  run "$UNRELATED" bash "$builder" "${BUILDER_ARGS[@]}" "--repo-root=${FAKE_MARKET}"
  assert_exit2_actionable "${label} builder: marketplace-only root"

  # Explicit input is authoritative: running from the checkout must not rescue it.
  run "$REPO_ROOT" bash "$builder" "${BUILDER_ARGS[@]}" "--repo-root=${UNSUITABLE}"
  assert_exit2_actionable "${label} builder: unsuitable explicit root from checkout cwd"
  run "$REPO_ROOT" bash "$builder" "${BUILDER_ARGS[@]}" "--repo-root=${SCRATCH}/does-not-exist"
  assert_rc_in "${label} builder: nonexistent explicit root from checkout cwd" "2"
done

# --- Minimal source tree whose path contains spaces ---------------------------
MIN="${SCRATCH}/with space/min checkout"
mkdir -p "${MIN}/ycc/skills" "${MIN}/ycc/rules/common" \
  "${MIN}/ycc/skills/_shared/references" "${MIN}/ycc/skills/hooks-workflow/references"
cp "${REPO_ROOT}/ycc/rules/common/hooks.md" "${MIN}/ycc/rules/common/hooks.md"
cp "${REPO_ROOT}/ycc/skills/_shared/references/target-capability-matrix.md" \
  "${MIN}/ycc/skills/_shared/references/target-capability-matrix.md"
cp -R "${REPO_ROOT}/ycc/skills/hooks-workflow/references/templates" \
  "${MIN}/ycc/skills/hooks-workflow/references/templates"

for spec in "${BUNDLE_SPECS[@]}"; do
  IFS='|' read -r label bundle_rel builder_rel <<<"$spec"
  bundle_dir="${REPO_ROOT}/${bundle_rel}"
  run "$UNRELATED" bash "${bundle_dir}/${builder_rel}" --language=common --target=cursor --event=PostToolUse --dry-run "--repo-root=${MIN}"
  assert_builder_ok "${label} builder: spaced minimal checkout" "$MIN"
done

if [[ "$FAILED" -ne 0 ]]; then
  echo "test-helper-root-discovery.sh: FAILED" >&2
  exit 1
fi
echo "test-helper-root-discovery.sh: all checks passed"
