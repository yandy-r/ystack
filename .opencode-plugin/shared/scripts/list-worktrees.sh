#!/usr/bin/env bash
# List surviving worktrees for a given repo/feature combination
# Usage: list-worktrees.sh <repo-name> <feature-slug>
#
# Runs `git worktree list --porcelain` and filters results to worktrees whose
# path equals <repo-root>/.opencode/worktrees/<repo-name>-<feature-slug>
# (generated bundles rewrite the root for their runtime).
#
# Output:
#   A markdown table of matching worktrees (path, branch) followed by
#   a "Cleanup commands" block with `git worktree remove <path>` for each row.
#   If no matching worktrees are found, prints a short message and exits 0.
#
# Exit codes:
#   0 - Success (including zero results)
#   1 - Input validation error

set -euo pipefail

usage() {
  cat >&2 <<EOF
Usage: list-worktrees.sh <repo-name> <feature-slug>

Arguments:
  repo-name     Name of the repository (e.g., my-repo)
  feature-slug  Feature branch slug (e.g., add-jwt-refresh)

Examples:
  list-worktrees.sh my-repo add-jwt-refresh
  list-worktrees.sh ystack worktree-flag

Output:
  Markdown table of the worktree at <repo-root>/.opencode/worktrees/<repo>-<feature>
  followed by cleanup commands. Legacy roots are not migrated or deleted.
EOF
  exit 1
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=worktree-paths.sh
source "${SCRIPT_DIR}/worktree-paths.sh"

# Collapse $HOME prefix back to ~ for human-readable display
_collapse_home() {
  local path="$1"
  echo "${path/#$HOME/\~}"
}

main() {
  # ── Input validation ──────────────────────────────────────────────────────
  if [[ $# -lt 2 ]]; then
    echo "ERROR: two positional arguments required." >&2
    usage
  fi

  local repo_name="$1"
  local feature_slug="$2"

  if [[ -z "$repo_name" ]]; then
    echo "ERROR: repo-name must not be empty." >&2
    usage
  fi

  if [[ -z "$feature_slug" ]]; then
    echo "ERROR: feature-slug must not be empty." >&2
    usage
  fi

  local repo_root target_path
  repo_root="$(ycc_repo_root)"
  target_path="$(ycc_feature_worktree_path "$repo_root" "$repo_name" "$feature_slug")"

  # Git registers at most one worktree at this path. Read only its stanza.
  local field matched=false branch=detached
  while IFS= read -r -d '' field; do
    if [[ "$field" == "worktree $target_path" ]]; then
      matched=true
    elif [[ "$matched" == true ]]; then
      [[ -n "$field" ]] || break
      if [[ "$field" == branch\ * ]]; then
        branch="${field#branch refs/heads/}"
        break
      fi
    fi
  done < <(git worktree list --porcelain -z 2>/dev/null)

  if [[ "$matched" == false ]]; then
    echo "No active worktrees for ${repo_name}-${feature_slug}."
    return 0
  fi

  printf '| Path | Branch |\n'
  printf '| ---- | ------ |\n'
  printf '| %s | %s |\n' "$(_collapse_home "$target_path")" "$branch"
  echo ""
  echo "Cleanup commands:"
  echo ""
  echo '```bash'
  printf 'git worktree remove %q\n' "$target_path"
  echo '```'
}

main "$@"
