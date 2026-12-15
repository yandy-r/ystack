#!/usr/bin/env bash
# build-hook-config.sh — Produce a target-appropriate hook configuration by reading
# repo guidance under ycc/rules/<language>/hooks.md (and ycc/rules/common/hooks.md)
# and applying target-specific templates.
#
# Template files are referenced by path (not inlined):
#   ${REPO_ROOT}/ycc/skills/hooks-workflow/references/templates/claude-settings.json.tmpl
#   ${REPO_ROOT}/ycc/skills/hooks-workflow/references/templates/cursor-rule-fragment.mdc.tmpl
#   ${REPO_ROOT}/ycc/skills/hooks-workflow/references/templates/codex-config-fragment.toml.tmpl
#
# Commands come from the single ```json hook-commands block in each hooks.md:
# a JSON array of {"event", "matcher", "command"} objects. A file with no block
# contributes no commands.
#
# Templates use these placeholders:
#   {{LANGUAGE}}  — the resolved language name (e.g. python, golang, typescript)
#   {{EVENT}}     — the hook event name (PreToolUse, PostToolUse, Stop)
#   {{COMMAND}}   — the command (JSON/TOML string-escaped for claude and codex)
#   {{MATCHER}}   — the tool matcher pattern (empty string if none)
#
# Exit codes: 0 success, 1 unsupported event/target, 2 usage error.

set -euo pipefail

# ---------------------------------------------------------------------------
# Usage
# ---------------------------------------------------------------------------

usage() {
  cat <<'EOF'
Usage: build-hook-config.sh --language=<lang>
                             [--target=claude|cursor|codex]
                             [--event=PreToolUse|PostToolUse|Stop|all]
                             [--out=<path>]
                             [--repo-root=<path>]
                             [--dry-run]
                             [--force]
                             [--help]

Produces a target-appropriate hook configuration from ycc/rules/<language>/hooks.md
(and ycc/rules/common/hooks.md). Requires a ycc/ystack source checkout
containing canonical ycc/rules/*/hooks.md, the capability matrix, and the
hooks-workflow templates (installed Cursor .mdc rules are not hook inputs).

  --language=<lang>    Required. Language under ycc/rules/. Use "common" for common only.
  --target=<t>         Output target: claude (default), cursor, or codex.
  --event=<e>          Hook event: PreToolUse, PostToolUse, Stop, or all (default).
  --out=<path>         Write output to this path (atomic). Prints to stdout if absent.
  --repo-root=<path>   Source checkout (or subdirectory) to search; authoritative if given.
  --dry-run            Print to stdout; never write even if --out is set.
  --force              Required when --target=codex and writing to disk (not dry-run).
  --help               Show this message and exit 0.

Exit codes: 0 success, 1 unsupported event/target, 2 usage error.
EOF
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------

LANGUAGE=""
TARGET="claude"
EVENT="all"
OUT_PATH=""
DRY_RUN=false
FORCE=false
REPO_ROOT_INPUT=""

for arg in "$@"; do
  case "$arg" in
    --language=*)  LANGUAGE="${arg#--language=}" ;;
    --target=*)    TARGET="${arg#--target=}" ;;
    --event=*)     EVENT="${arg#--event=}" ;;
    --out=*)       OUT_PATH="${arg#--out=}" ;;
    --repo-root=*) REPO_ROOT_INPUT="${arg#--repo-root=}" ;;
    --dry-run)     DRY_RUN=true ;;
    --force)       FORCE=true ;;
    --help|-h)     usage; exit 0 ;;
    *)
      echo "build-hook-config.sh: unknown flag: $arg" >&2
      usage >&2
      exit 2
      ;;
  esac
done

# ---------------------------------------------------------------------------
# Validate flags
# ---------------------------------------------------------------------------

if [[ -z "$LANGUAGE" ]]; then
  echo "build-hook-config.sh: --language is required" >&2
  usage >&2
  exit 2
fi

case "$TARGET" in
  claude|cursor|codex) ;;
  *)
    echo "build-hook-config.sh: --target must be claude, cursor, or codex (got: $TARGET)" >&2
    usage >&2; exit 2 ;;
esac

case "$EVENT" in
  PreToolUse|PostToolUse|Stop|all) ;;
  *)
    echo "build-hook-config.sh: --event must be PreToolUse, PostToolUse, Stop, or all (got: $EVENT)" >&2
    usage >&2; exit 2 ;;
esac

# ---------------------------------------------------------------------------
# Resolve REPO_ROOT — must be a ycc source checkout with canonical hook rules,
# the capability matrix, and the hooks-workflow templates. Order:
#   1. explicit --repo-root=PATH (authoritative: no fallthrough if unsuitable)
#   2. CURSOR_PLUGIN_ROOT and its ancestors (when set)
#   3. the script's own directory and its ancestors
#   4. PWD and its ancestors
# ---------------------------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
REPO_ROOT=""

is_source_root() {
  local dir="$1"
  [[ -f "${dir}/ycc/rules/common/hooks.md" && \
     -f "${dir}/ycc/skills/_shared/references/target-capability-matrix.md" && \
     -d "${dir}/ycc/skills/hooks-workflow/references/templates" ]]
}

resolve_repo_root_from() {
  local candidate="${1%/}"
  [[ -z "$candidate" ]] && candidate="/"
  while [[ "$candidate" != "/" ]]; do
    if is_source_root "$candidate"; then
      REPO_ROOT="$candidate"
      return 0
    fi
    candidate="$(dirname "$candidate")"
  done
  is_source_root "/" && REPO_ROOT="/"
}

die_no_source_root() {
  echo "build-hook-config.sh: no ycc/ystack source checkout found${1:+ (searched from $1)}." >&2
  echo "This helper needs canonical ycc/rules/*/hooks.md, ycc/skills/_shared/references/target-capability-matrix.md," >&2
  echo "and ycc/skills/hooks-workflow/references/templates/ (installed Cursor .mdc rules are not hook inputs)." >&2
  echo "Run it from a source checkout or pass --repo-root=/path/to/checkout." >&2
  exit 2
}

if [[ -n "$REPO_ROOT_INPUT" ]]; then
  if [[ ! -d "$REPO_ROOT_INPUT" ]]; then
    echo "build-hook-config.sh: --repo-root path is not a directory: $REPO_ROOT_INPUT" >&2
    exit 2
  fi
  resolve_repo_root_from "$(cd "$REPO_ROOT_INPUT" && pwd)" || die_no_source_root "$REPO_ROOT_INPUT"
fi

if [[ -z "$REPO_ROOT" && -n "${CURSOR_PLUGIN_ROOT:-}" && -d "${CURSOR_PLUGIN_ROOT}" ]]; then
  resolve_repo_root_from "$(cd "$CURSOR_PLUGIN_ROOT" && pwd)" || true
fi

if [[ -z "$REPO_ROOT" ]]; then
  resolve_repo_root_from "$SCRIPT_DIR" || true
fi

if [[ -z "$REPO_ROOT" ]]; then
  resolve_repo_root_from "$PWD" || true
fi

if [[ -z "$REPO_ROOT" ]]; then
  die_no_source_root "$SCRIPT_DIR"
fi
echo "build-hook-config.sh: repo root is $REPO_ROOT" >&2

RULES_DIR="${REPO_ROOT}/ycc/rules"
MATRIX_FILE="${REPO_ROOT}/ycc/skills/_shared/references/target-capability-matrix.md"
TMPL_DIR="${REPO_ROOT}/ycc/skills/hooks-workflow/references/templates"
CLAUDE_TMPL="${TMPL_DIR}/claude-settings.json.tmpl"
CURSOR_TMPL="${TMPL_DIR}/cursor-rule-fragment.mdc.tmpl"
CODEX_TMPL="${TMPL_DIR}/codex-config-fragment.toml.tmpl"

# ---------------------------------------------------------------------------
# Validate language
# ---------------------------------------------------------------------------

if [[ "$LANGUAGE" != "common" && ! -f "${RULES_DIR}/${LANGUAGE}/hooks.md" ]]; then
  valid=""
  if [[ -d "$RULES_DIR" ]]; then
    while IFS= read -r p; do
      n="$(basename "$(dirname "$p")")"
      [[ "$n" != "common" ]] && valid="${valid:+$valid, }$n"
    done < <(find "$RULES_DIR" -name "hooks.md" | sort)
  fi
  echo "build-hook-config.sh: unknown language \"${LANGUAGE}\". Valid values: ${valid:-none found}" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Resolve source files
# ---------------------------------------------------------------------------

LANG_HOOKS_FILE=""
COMMON_HOOKS_FILE=""
[[ "$LANGUAGE" != "common" && -f "${RULES_DIR}/${LANGUAGE}/hooks.md" ]] && \
  LANG_HOOKS_FILE="${RULES_DIR}/${LANGUAGE}/hooks.md"
[[ -f "${RULES_DIR}/common/hooks.md" ]] && COMMON_HOOKS_FILE="${RULES_DIR}/common/hooks.md"

if [[ -z "$LANG_HOOKS_FILE" && -z "$COMMON_HOOKS_FILE" ]]; then
  echo "build-hook-config.sh: no hooks.md found under ycc/rules/${LANGUAGE}/ or ycc/rules/common/" >&2
  exit 2
fi

echo "build-hook-config.sh: lang=${LANG_HOOKS_FILE:-<none>} common=${COMMON_HOOKS_FILE:-<none>}" >&2

# ---------------------------------------------------------------------------
# Matrix lookup — returns supported|partial|unsupported for capability+target
# ---------------------------------------------------------------------------

matrix_cell() {
  local capability="$1" tgt="$2" col
  case "$tgt" in
    claude) col=2 ;; cursor) col=3 ;; codex) col=4 ;;
  esac
  local raw
  # Tolerate variable column-alignment whitespace in the matrix table
  # (e.g. "| HOOKS.PreToolUse  |" padded for the widest row).
  raw="$(grep -m1 -E "^\| *${capability} +\|" "$MATRIX_FILE" 2>/dev/null || true)"
  [[ -z "$raw" ]] && { echo ""; return; }
  echo "$raw" | awk -F'|' -v c="$((col + 1))" '{ gsub(/^[[:space:]]+|[[:space:]]+$/, "", $c); print $c }'
}

# Determine event set
if [[ "$EVENT" == "all" ]]; then
  EVENTS=(PreToolUse PostToolUse Stop)
else
  EVENTS=("$EVENT")
fi

# Collect matrix verdicts
declare -A EVENT_VERDICT
unsupported_events=()

for ev in "${EVENTS[@]}"; do
  verdict="$(matrix_cell "HOOKS.${ev}" "$TARGET")"
  if [[ -z "$verdict" ]]; then
    echo "build-hook-config.sh: could not find HOOKS.${ev} in capability matrix" >&2
    exit 1
  fi
  EVENT_VERDICT["$ev"]="$verdict"
  [[ "$verdict" == "unsupported" ]] && unsupported_events+=("$ev")
done

# For codex, output is always advisory-only regardless of verdict — skip hard stop.
if [[ ${#unsupported_events[@]} -gt 0 && "$TARGET" != "codex" ]]; then
  matrix_date="$(grep -m1 "^As of " "$MATRIX_FILE" | sed 's/As of //' | tr -d '\r' || echo "2026-04-16")"
  for ev in "${unsupported_events[@]}"; do
    echo "HOOKS.${ev} is unsupported on target ${TARGET} as of ${matrix_date}."
    echo "See ycc/skills/_shared/references/target-capability-matrix.md for the supported set."
  done
  [[ "$DRY_RUN" == "true" ]] && exit 0
  exit 1
fi

# ---------------------------------------------------------------------------
# Parse the `json hook-commands` block of each rules file and render the
# target output. Python does both so the Claude JSON and Codex TOML are built
# by real serializers and validated before they are printed.
# ---------------------------------------------------------------------------

case "$TARGET" in
  claude) TMPL_FILE="$CLAUDE_TMPL" ;;
  cursor) TMPL_FILE="$CURSOR_TMPL" ;;
  codex)  TMPL_FILE="$CODEX_TMPL" ;;
esac
if [[ ! -f "$TMPL_FILE" ]]; then
  echo "build-hook-config.sh: template missing: $TMPL_FILE" >&2
  exit 2
fi

VERDICT_ARGS=()
for ev in "${EVENTS[@]}"; do
  VERDICT_ARGS+=("${ev}=${EVENT_VERDICT[$ev]}")
done

render_hook_config() {
  python3 - "$TARGET" "$LANGUAGE" "$TMPL_FILE" "$COMMON_HOOKS_FILE" "$LANG_HOOKS_FILE" \
    "${VERDICT_ARGS[@]}" <<'PYEOF'
import json
import re
import sys

target, language, tmpl_file, common_file, lang_file = sys.argv[1:6]
verdicts = dict(arg.split("=", 1) for arg in sys.argv[6:])
events = list(verdicts)
VALID_EVENTS = ("PreToolUse", "PostToolUse", "Stop")
FENCE = re.compile(r"^```json hook-commands[ \t]*\n(.*?)^```[ \t]*$", re.M | re.S)


def die(msg):
    print(f"build-hook-config.sh: {msg}", file=sys.stderr)
    sys.exit(2)


def load_entries(path):
    with open(path, encoding="utf-8") as fh:
        blocks = FENCE.findall(fh.read())
    if not blocks:
        return []
    if len(blocks) > 1:
        die(f"{path}: more than one json hook-commands block")
    try:
        data = json.loads(blocks[0])
    except json.JSONDecodeError as exc:
        die(f"{path}: json hook-commands block is not valid JSON: {exc}")
    if not isinstance(data, list):
        die(f"{path}: json hook-commands block must be a JSON array")
    for i, entry in enumerate(data):
        if not isinstance(entry, dict) or set(entry) != {"event", "matcher", "command"}:
            die(f"{path}: json hook-commands entry {i} must have exactly event, matcher and command")
        if entry["event"] not in VALID_EVENTS:
            die(f"{path}: json hook-commands entry {i} has unknown event {entry['event']!r}")
        if not isinstance(entry["matcher"], str) or not isinstance(entry["command"], str) \
                or not entry["command"].strip():
            die(f"{path}: json hook-commands entry {i} needs a string matcher and a non-empty command")
    return data


entries = []
for src in (common_file, lang_file):
    if src:
        entries.extend(load_entries(src))
entries = [e for e in entries if e["event"] in verdicts]
print(f"build-hook-config.sh: extracted {len(entries)} hook command(s)", file=sys.stderr)

with open(tmpl_file, encoding="utf-8") as fh:
    template = fh.read()


def render(ev, cmd, matcher, escape):
    text = template.replace("{{LANGUAGE}}", language).replace("{{EVENT}}", ev)
    return text.replace("{{COMMAND}}", escape(cmd)).replace("{{MATCHER}}", escape(matcher))


def quoted_body(value):
    # A JSON string body is also a valid TOML basic-string body.
    return json.dumps(value)[1:-1]


out = []
if target == "claude":
    hooks = {}
    for ev in events:
        if verdicts[ev] == "unsupported":
            continue
        hooks[ev] = [json.loads(render(ev, e["command"], e["matcher"], quoted_body))
                     for e in entries if e["event"] == ev]
    out.append(json.dumps({"hooks": hooks}, indent=2))
elif target == "cursor":
    out.append("<!-- hooks-workflow: advisory — Cursor does not execute hooks natively. "
               "See target-capability-matrix.md -->")
    for ev in events:
        if verdicts[ev] == "unsupported":
            out.append(f"<!-- HOOKS.{ev} is unsupported on cursor. No config emitted. -->")
            continue
        evs = [e for e in entries if e["event"] == ev]
        cmds = "\n".join(e["command"] for e in evs) or f"# No {ev} hook commands for {language}."
        matchers = ", ".join(sorted({e["matcher"] for e in evs if e["matcher"]}))
        out.append(render(ev, cmds, matchers, str).rstrip("\n"))
else:
    out.append("# Advisory only — Codex hooks are under development; "
               "verify support in the installed CLI.\n")
    for ev in events:
        evs = [e for e in entries if e["event"] == ev]
        if not evs:
            out.append(f"# No {ev} hook commands for {language}.\n")
        for e in evs:
            out.append(render(ev, e["command"], e["matcher"], quoted_body))
    try:
        import tomllib
    except ModuleNotFoundError:
        tomllib = None
    if tomllib is not None:
        try:
            tomllib.loads("\n".join(out))
        except tomllib.TOMLDecodeError as exc:
            die(f"rendered Codex TOML does not parse: {exc}")

sys.stdout.write("\n".join(out).rstrip("\n") + "\n")
PYEOF
}

# ---------------------------------------------------------------------------
# Generate output
# ---------------------------------------------------------------------------

GENERATED_OUTPUT="$(render_hook_config)"

# ---------------------------------------------------------------------------
# Force guard for codex writes
# ---------------------------------------------------------------------------

if [[ "$TARGET" == "codex" && "$DRY_RUN" == "false" && -n "$OUT_PATH" && "$FORCE" == "false" ]]; then
  echo "Codex output requires --force to write to disk. Re-run with --force to confirm. Output printed to stdout:" >&2
  printf '%s\n' "$GENERATED_OUTPUT"
  exit 1
fi

# ---------------------------------------------------------------------------
# Output dispatch
# ---------------------------------------------------------------------------

if [[ "$DRY_RUN" == "true" || -z "$OUT_PATH" ]]; then
  printf '%s\n' "$GENERATED_OUTPUT"
  exit 0
fi

# Atomic write via mktemp + mv
TMP_FILE="$(mktemp)"
trap 'rm -f "$TMP_FILE"' EXIT

printf '%s\n' "$GENERATED_OUTPUT" > "$TMP_FILE"
mv "$TMP_FILE" "$OUT_PATH"

echo "build-hook-config.sh: wrote output to $OUT_PATH" >&2
exit 0
