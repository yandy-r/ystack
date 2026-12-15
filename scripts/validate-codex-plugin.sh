#!/usr/bin/env bash
# Check the generated Codex packages and catalog without writing.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

if (($#)); then
    echo "Usage: $0" >&2
    exit 2
fi

echo "== Sync check (generator --check) =="
python3 "${REPO_ROOT}/scripts/generate_codex_plugin.py" --check

echo "== JSON, component ownership, version and local-files MCP policies =="
python3 "${REPO_ROOT}/scripts/validate_codex_native.py"

echo "== Local-files skill policy =="
LOCAL_PLAN_DOCS=(
    "${REPO_ROOT}/ycc/skills/visual-plan/SKILL.md"
    "${REPO_ROOT}/ycc/skills/visual-recap/SKILL.md"
    "${REPO_ROOT}/ycc/skills/_shared/references/agent-native-setup.md"
    "${REPO_ROOT}"/ycc/skills/visual-plan/references/*.md
    "${REPO_ROOT}"/ycc/skills/visual-recap/references/*.md
)
if grep -En 'Bash\(plan:\*\)|(^|`)plan (blocks|local (check|serve|verify|preview))' "${LOCAL_PLAN_DOCS[@]}"; then
    echo "Local-files visual planning must use the pinned Agent-Native npx command." >&2
    exit 1
fi
if grep -En 'Connected:.*get-plan-blocks|call `get-plan-blocks`' \
    "${REPO_ROOT}/ycc/skills/visual-recap/SKILL.md"; then
    echo "Local-only visual recap must not depend on the Plan MCP connector." >&2
    exit 1
fi

echo "OK: Codex plugin metadata is in sync and satisfies package policies."
