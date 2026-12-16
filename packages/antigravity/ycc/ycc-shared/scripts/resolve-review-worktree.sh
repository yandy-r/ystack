#!/usr/bin/env bash
# resolve-review-worktree.sh — find or recreate the parent worktree a review
# artifact declares. The declared path is absolute on the machine that ran the
# review, so it may not exist here (YAN-3551).
#
# Usage:
#   resolve-review-worktree.sh <declared-path> <pr-branch> <feature-slug>
#                              [--fork-head <sha>] [--dry-run]
#
# Resolution order, always inside the current repository:
#   1. the declared path, when it is a worktree of this repository
#   2. --fork-head only: the current checkout, when its HEAD contains <sha>;
#      otherwise fail, because origin has no branch for a fork's PR
#   3. the checkout that already has <pr-branch> checked out
#   4. a new worktree on <pr-branch> from setup-worktree.sh
#
# Stdout is the resolved path only; every outcome but 1 prints a note on stderr.
# --dry-run prints the path a real run would use and changes nothing.
#
# Exit codes:
#   0  success (path on stdout)
#   1  invalid input, or no usable worktree (message on stderr)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=worktree-paths.sh
source "${SCRIPT_DIR}/worktree-paths.sh"

note() { echo "Note: $*" >&2; }
die() {
  echo "resolve-review-worktree.sh: error: $*" >&2
  exit 1
}
usage() {
  echo "Usage: resolve-review-worktree.sh <declared-path> <pr-branch> <feature-slug> [--fork-head <sha>] [--dry-run]" >&2
}

git_common_dir() { git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null; }

# Print the registered worktree path that has branch $1 checked out, if any.
branch_checkout() {
  git worktree list --porcelain | awk -v ref="branch refs/heads/$1" '
    /^worktree / { path = substr($0, 10) }
    $0 == ref && !found { print path; found = 1 }
  '
}

main() {
  local dry_run=false fork_head=""
  local -a args=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --help | -h) usage; exit 0 ;;
      --dry-run) dry_run=true; shift ;;
      --fork-head)
        [[ "${2:-}" =~ ^[0-9a-f]{40,64}$ ]] || die "--fork-head requires a full commit sha"
        fork_head="$2"
        shift 2
        ;;
      *) args+=("$1"); shift ;;
    esac
  done
  [[ ${#args[@]} -eq 3 ]] || { usage; exit 1; }
  local declared="${args[0]%/}" branch="${args[1]}" slug="${args[2]}"
  # The artifact is remote data: never pass an option or a traversal to git.
  git check-ref-format --branch "$branch" >/dev/null 2>&1 || die "invalid branch name '${branch}'"
  [[ "$slug" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "invalid feature slug '${slug}'"

  local repo_root common_dir
  repo_root="$(git rev-parse --show-toplevel 2>/dev/null)" || die "not inside a git repository"
  common_dir="$(git_common_dir "$repo_root")"

  if [[ -d "$declared" && "$(git_common_dir "$declared" || true)" == "$common_dir" ]]; then
    printf '%s\n' "$declared"
    return 0
  fi
  local missing="parent worktree ${declared} from the review is not a worktree of this repository on this machine"

  if [[ -n "$fork_head" ]]; then
    git merge-base --is-ancestor "$fork_head" HEAD 2>/dev/null \
      || die "${missing}, and the PR comes from a fork, so origin has no branch to recreate it from. Run 'gh pr checkout <N>' here, then retry"
    note "${missing}; using the current checkout ${repo_root}, which contains the fork PR head."
    printf '%s\n' "$repo_root"
    return 0
  fi

  local existing
  existing="$(branch_checkout "$branch")"
  if [[ -n "$existing" && -d "$existing" ]]; then
    note "${missing}; using ${existing}, where '${branch}' is already checked out."
    printf '%s\n' "$existing"
    return 0
  fi

  local repo_name
  repo_name="$(basename "$repo_root")"
  if [[ "$dry_run" == true ]]; then
    note "${missing}; a real run would create one on '${branch}'."
    ycc_feature_worktree_path "$repo_root" "$repo_name" "$slug"
    return 0
  fi

  # A directory deleted by hand stays registered and blocks git worktree add.
  # Removing that one entry drops metadata only; git refuses if it is locked.
  if [[ -n "$existing" ]]; then
    git worktree remove "$existing" >&2 || die "could not clear the stale worktree entry ${existing}"
  fi
  # Create or fast-forward the local branch; git refuses to drop local commits.
  if ! git fetch --quiet origin "refs/heads/${branch}:refs/heads/${branch}" 2>/dev/null \
    && git show-ref --verify --quiet "refs/heads/${branch}"; then
    note "local branch '${branch}' was not updated from origin (offline, deleted there, or it has local commits); using it as is."
  fi

  local created
  created="$(bash "${SCRIPT_DIR}/setup-worktree.sh" parent "$repo_name" "$slug" --base-ref "$branch")" \
    || die "${missing}, and it could not be recreated from '${branch}'"
  note "${missing}; using ${created} on '${branch}' instead."
  printf '%s\n' "$created"
}

main "$@"
