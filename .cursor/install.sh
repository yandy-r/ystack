#!/usr/bin/env bash
# Cloud Agent repository bootstrap for the ycc ystack repo.
# Idempotent: safe to re-run against cached or partially prepared state.
#
# Mirrors the verification loop documented in CLAUDE.md / AGENTS.md:
#   - npm dev deps + git hooks (commitlint, lefthook)  -> `prepare`
#   - Python deps for generators/validators + linters  -> same pins as CI (validate.yml)
#   - pinned shellcheck (0.10.0) into repo-local tools/ -> shell linting
set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

echo "== install: node dev dependencies + git hooks =="
npm ci

echo "== install: Python tooling (CI pins: pyyaml, black, ruff, jsonschema, mypy) =="
# Same pinned set as .github/workflows/validate.yml: generators and validators import
# pyyaml and jsonschema; ruff/black/mypy back `npm run lint` and the type checks.
# Install for the user so the packages are importable by the same python3 the scripts invoke.
PY_PINS=(pyyaml==6.0.3 black==26.3.1 ruff==0.16.8 jsonschema==4.19.2)
if ! python3 -m pip install --user "${PY_PINS[@]}" -r "${REPO_ROOT}/scripts/requirements-mypy.txt" 2>/dev/null; then
  # Newer Debian/Ubuntu images mark the system interpreter externally managed.
  python3 -m pip install --user --break-system-packages "${PY_PINS[@]}" -r "${REPO_ROOT}/scripts/requirements-mypy.txt"
fi

# Ensure user-installed console scripts (ruff, black, mypy) are on PATH for
# interactive and non-login shells started by the agent.
LOCAL_BIN="${HOME}/.local/bin"
if ! grep -qs 'HOME/.local/bin' "${HOME}/.bashrc" 2>/dev/null; then
  printf '\n# Added by ycc .cursor/install.sh\nexport PATH="$HOME/.local/bin:$PATH"\n' >>"${HOME}/.bashrc"
fi
export PATH="${LOCAL_BIN}:${PATH}"

echo "== install: pinned shellcheck =="
./scripts/install-shellcheck.sh

echo "== install: done =="
