#!/usr/bin/env bash
# Parse parallel-plan.md and extract task dependencies.
# Usage: parse-dependencies.sh <path-to-parallel-plan.md>
#
# Output format (one task per line):
#   TASK_ID|TASK_TITLE|DEPENDENCIES
#
# Two header lines are emitted BEFORE the task rows when the plan has a
# "## Worktree Setup" section (its **Parent** line supplies the path):
#   WT_PARENT_PATH=<path>
#   WT_FEATURE_SLUG=<slug>
#
# Without a "## Worktree Setup" section, neither header line is emitted.
#
# Supports two task ID formats:
#   Format A (decimal):  #### Task 1.1: Title Depends on [none]
#   Format B (T-prefix): #### Task T0: Title
#                         - **Dependencies**: None
#
# Examples (no ## Worktree Setup section):
#   1.1|Create user model|none
#   T0|Create user model|none
#   T1|Add validation|T0
#   2.1|Setup routes|1.1,1.2
#
# Examples (with ## Worktree Setup section):
#   WT_PARENT_PATH=<repo-root>/.opencode/worktrees/myrepo-my-feature/
#   WT_FEATURE_SLUG=myrepo-my-feature
#   1.1|Create user model|none
#   1.2|Add validation|none
#

set -euo pipefail

PLAN_FILE="${1:-}"

# Strip identity frontmatter before either parsing pass.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED_DIR="${SCRIPT_DIR}/../../../shared/scripts"
# shellcheck source=../../../shared/scripts/artifact-body.sh
source "${SHARED_DIR}/artifact-body.sh"

if [[ -z "$PLAN_FILE" ]]; then
  echo "Usage: parse-dependencies.sh <path-to-parallel-plan.md>" >&2
  exit 1
fi

if [[ ! -f "$PLAN_FILE" ]]; then
  echo "ERROR: File not found: $PLAN_FILE" >&2
  exit 1
fi
if [[ ! -r "$PLAN_FILE" ]]; then
  echo "ERROR: Cannot read: $PLAN_FILE" >&2
  exit 1
fi


# ─────────────────────────────────────────────────────────────────────────────
# Pass 1 — Extract optional ## Worktree Setup header (parent path + slug).
# Emits WT_PARENT_PATH= and WT_FEATURE_SLUG= lines when the section is present.
# ─────────────────────────────────────────────────────────────────────────────
awk '
/^## Worktree Setup/ { in_wt_setup = 1; next }
# Stop at the next ## heading
in_wt_setup && /^## / { in_wt_setup = 0; next }
# Match: - **Parent**: <repo-root>/.opencode/worktrees/<repo>-<feature>/   (branch: ...)
in_wt_setup && /^\- \*\*Parent\*\*:/ {
  line = $0
  sub(/.*\*\*Parent\*\*: */, "", line)
  # Strip trailing "  (branch: ...)" annotation if present
  sub(/ *(branch:.*|\(branch:.*)?$/, "", line)
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
  parent_path = line
  # Derive feature slug from the last path component, stripping trailing slash
  slug = parent_path
  gsub(/\/$/, "", slug)
  n = split(slug, parts, "/")
  slug = parts[n]
  # Strip leading "<repo>-" prefix: everything up to and including the first "-"
  # The convention is <repo>-<feature>; we want just <feature>.
  # Use the last component directly as the slug — callers can derive repo separately.
  print "WT_PARENT_PATH=" parent_path
  print "WT_FEATURE_SLUG=" slug
  found = 1
}
' < <(artifact_text "$PLAN_FILE")

# ─────────────────────────────────────────────────────────────────────────────
# Pass 2 — Extract tasks and their dependencies using a state machine.
# Handles both inline deps (Format A) and multi-line deps (Format B).
#
# State machine:
#   - On task header: flush any pending task, start new pending task
#   - On dependency line: attach deps to pending task, flush
#   - On EOF: flush any remaining pending task
# ─────────────────────────────────────────────────────────────────────────────
awk '
function flush_pending() {
  if (pending_id != "") {
    # Normalize "None" -> "none" (case-insensitive)
    if (tolower(pending_deps) == "none" || pending_deps == "") {
      pending_deps = "none"
    }
    gsub(/, */, ",", pending_deps)
    gsub(/ /, "", pending_deps)
    print pending_id "|" pending_title "|" pending_deps
    pending_id = ""
    pending_title = ""
    pending_deps = ""
  }
}

BEGIN {
  pending_id = ""
  pending_title = ""
  pending_deps = ""
  fence_len = 0
}

/^#### Task ([0-9]+\.[0-9]+|T[0-9]+):/ {
  # Flush any previous pending task (had no inline or multi-line deps)
  flush_pending()
  # A task header ends an unclosed fence.
  fence_len = 0

  line = $0

  # Extract task ID
  task_id = line
  task_pos = index(task_id, "Task ")
  if (task_pos > 0) {
    task_id = substr(task_id, task_pos + 5)
    colon_pos = index(task_id, ":")
    if (colon_pos > 0) {
      task_id = substr(task_id, 1, colon_pos - 1)
    }
  }
  gsub(/[[:space:]]/, "", task_id)

  # Extract title (between "Task ID: " and either "Depends on" or end of line)
  title = line
  sub(".*Task " task_id ": *", "", title)
  gsub(/ Depends on.*/, "", title)
  # Trim whitespace
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", title)

  # Check for inline dependencies (Format A)
  deps = "none"
  depends_pos = index(line, "Depends on [")
  if (depends_pos > 0) {
    deps = substr(line, depends_pos + 12)
    bracket_pos = index(deps, "]")
    if (bracket_pos > 0) {
      deps = substr(deps, 1, bracket_pos - 1)
    }
    if (deps == "") deps = "none"
    # Inline deps found — flush immediately via next task header or EOF
    gsub(/, */, ",", deps)
    if (tolower(deps) == "none") deps = "none"
    pending_id = task_id
    pending_title = title
    pending_deps = deps
    next
  }

  # No inline deps — store as pending for multi-line resolution
  pending_id = task_id
  pending_title = title
  pending_deps = ""
  next
}

# Track code fences so an example inside one cannot set dependencies. A fence
# closes on a bare run of the same character that is at least as long.
/^[[:space:]]*(```|~~~)/ {
  marker = $0
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", marker)
  fence_char = substr(marker, 1, 1)
  run = 0
  while (substr(marker, run + 1, 1) == fence_char) run++
  if (fence_len == 0) {
    open_char = fence_char
    fence_len = run
  } else if (fence_char == open_char && run >= fence_len && run == length(marker)) {
    fence_len = 0
  }
  next
}

# Multi-line dependency pattern: - **Dependencies**: T0, T1
pending_id != "" && fence_len == 0 && /^- \*\*Dependencies\*\*:/ {
  dep_line = $0
  sub(/.*\*\*Dependencies\*\*: */, "", dep_line)
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", dep_line)
  pending_deps = dep_line
  # Flush now — deps are the last field in the new contract
  flush_pending()
  next
}

# Next task header will flush the previous pending — but if a task with
# multi-line deps has no following header we flush in flush_pending() at EOF.
# Also flush when we see a new top-level heading that is NOT a task header.
/^## / || /^### / {
  flush_pending()
  next
}

END {
  flush_pending()
}
' < <(artifact_text "$PLAN_FILE") | while IFS='|' read -r task_id title deps; do
  task_id=$(echo "$task_id" | tr -d ' ')
  title=$(echo "$title" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
  deps=$(echo "$deps" | tr -d ' ')

  if [[ -n "$task_id" && "$task_id" =~ ^([0-9]+\.[0-9]+|T[0-9]+)$ ]]; then
    echo "${task_id}|${title}|${deps}"
  fi
done
