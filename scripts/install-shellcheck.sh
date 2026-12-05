#!/usr/bin/env bash
# Install the pinned shellcheck into this repo's tools/ (gitignored).
# Delegates to the ycc:formatters bundle, which owns the pin
# (ycc/skills/formatters/scripts/bundle/lib/shellcheck-version.sh).
set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUNDLE_INSTALLER="${REPO_ROOT}/ycc/skills/formatters/scripts/bundle/install-shellcheck.sh"

if [[ ! -f "$BUNDLE_INSTALLER" ]]; then
  echo "install-shellcheck: bundle installer not found: ${BUNDLE_INSTALLER}" >&2
  exit 1
fi

SHELLCHECK_INSTALL_ROOT="$REPO_ROOT" exec bash "$BUNDLE_INSTALLER" "$@"
