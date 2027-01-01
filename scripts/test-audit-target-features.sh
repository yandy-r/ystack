#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture/.claude-plugin" "$fixture/ycc/skills/example" "$fixture/ycc/agents"
touch "$fixture/.claude-plugin/marketplace.json"
cp "$root/ycc/skills/compatibility-audit/scripts/audit-target-features.sh" "$fixture/"

audit() {
  CLAUDE_PLUGIN_ROOT="$root/ycc" "$fixture/audit-target-features.sh" --target=codex
}

skill="$fixture/ycc/skills/example/SKILL.md"
echo 'Stop here. Do not stop, restart, or mention PreToolUse and PostToolUse.' > "$skill"
echo '"Stop"' >> "$skill"
echo 'Stop: check the output before continuing.' > "$fixture/ycc/agents/example.md"
report="$(audit)"
if grep -F 'capability=HOOKS.' <<< "$report"; then
  echo 'Unexpected hook finding for prose' >&2
  exit 1
fi

echo '{"hooks":{"Stop": [], "PreToolUse" : []}}' > "$skill"
cat > "$fixture/ycc/agents/example.md" <<'YAML'
---
hooks:
  PostToolUse:
    - matcher: Bash
  Stop: []
---
YAML
report="$(audit)"
for finding in skills/example:Stop skills/example:PreToolUse agents/example.md:PostToolUse agents/example.md:Stop; do
  grep -F "surface=ycc/${finding%:*} capability=HOOKS.${finding#*:} " <<< "$report"
done

# JSON permits whitespace, including blank lines, before the colon.
cat > "$skill" <<'JSON'
{"hooks": {
  "Stop"

  : []
}}
JSON
report="$(audit)"
grep -F 'surface=ycc/skills/example capability=HOOKS.Stop ' <<< "$report"

# Compare JSON with the complete human report for the same mixed fixture.
CLAUDE_PLUGIN_ROOT="$root/ycc" "$fixture/audit-target-features.sh" > "$fixture/report"
CLAUDE_PLUGIN_ROOT="$root/ycc" "$fixture/audit-target-features.sh" --format=json > "$fixture/report.json"
python3 - "$fixture" <<'PY'
import json
import sys
from collections import Counter
from pathlib import Path

fixture = Path(sys.argv[1])
rows = [
    dict(field.split("=", 1) for field in line.split())
    for line in (fixture / "report").read_text().splitlines()
    if line.startswith("surface=")
]
counts = Counter(row["verdict"] for row in rows)
assert counts["supported"] and counts["partial"] and counts["unsupported"], counts
report = json.loads((fixture / "report.json").read_text())


def key(row: dict) -> list:
    return sorted(row.items())


gaps = [row for row in rows if row["verdict"] != "supported"]
assert sorted(report["findings"], key=key) == sorted(gaps, key=key)
assert report["summary"] == {"total": len(rows), **counts}
PY
