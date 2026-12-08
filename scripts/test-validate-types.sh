#!/usr/bin/env bash
# test-validate-types.sh — regressions for the mypy runner selection in
# scripts/validate-types.sh (ITC-2229). Stubs stand in for python3 and uvx, so no
# real mypy runs: a broken uvx (a mise shim with no uv version set) must fail
# cleanly with a hint, a working uvx must be used, and no uvx must fail with the
# install hint.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCRIPT="${REPO_ROOT}/scripts/validate-types.sh"
SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT

pass=0
failures=0
ok() { printf 'ok   %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

# A python3 without mypy, so the local runner is never selected.
mkdir -p "${SCRATCH}/base"
printf '#!/bin/sh\nexit 1\n' >"${SCRATCH}/base/python3"
# A PATH with the tools validate-types.sh needs, but no real python3 or uvx.
for tool in bash sed awk dirname; do ln -s "$(command -v "$tool")" "${SCRATCH}/base/${tool}"; done
chmod +x "${SCRATCH}/base/python3"

# make_uvx DIR BODY: write a uvx stub running BODY.
make_uvx() {
  mkdir -p "$1"
  printf '#!/bin/sh\n%s\n' "$2" >"$1/uvx"
  chmod +x "$1/uvx"
}

# run_types DIR...: run validate-types.sh with the stub dirs as PATH; prints its output.
run_types() {
  local path
  path=$(IFS=:; printf '%s' "$*")
  PATH="$path" "${SCRATCH}/base/bash" "$SCRIPT" 2>&1
}

make_uvx "${SCRATCH}/broken" 'echo "mise ERROR No version is set for shim: uvx" >&2; exit 1'
rc=0
out=$(run_types "${SCRATCH}/broken" "${SCRATCH}/base") || rc=$?
if ((rc == 1)) && [[ "$out" == *"uvx is on PATH but 'uvx --version' fails"* &&
  "$out" == *'mise use uv@'* && "$out" == *'pip install -r'* && "$out" != *'uvx mypy'* ]]; then
  ok 'broken uvx shim fails cleanly with a hint'
else
  bad "broken uvx shim: rc=$rc: $out"
fi

make_uvx "${SCRATCH}/working" '[ "$1" = --version ] && exit 0; echo "stub-uvx $*"; exit 0'
rc=0
out=$(run_types "${SCRATCH}/working" "${SCRATCH}/base") || rc=$?
if ((rc == 0)) && [[ "$out" == *'uvx mypy'* && "$out" == *'stub-uvx --from mypy=='* ]]; then
  ok 'working uvx runs mypy'
else
  bad "working uvx: rc=$rc: $out"
fi

rc=0
out=$(run_types "${SCRATCH}/base") || rc=$?
if ((rc == 1)) && [[ "$out" == *'uvx is unavailable'* && "$out" == *'pip install -r'* &&
  "$out" != *'mise use'* ]]; then
  ok 'no uvx fails with the install hint'
else
  bad "no uvx: rc=$rc: $out"
fi

printf '%d passed, %d failed\n' "$pass" "$failures"
((failures == 0))
