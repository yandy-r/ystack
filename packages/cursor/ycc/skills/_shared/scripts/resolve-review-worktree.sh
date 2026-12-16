#!/usr/bin/env bash
# resolve-review-worktree.sh — find or recreate the parent worktree a review
# artifact declares. The declared path is absolute on the machine that ran the
# review, so it may not exist here (YAN-3551).
#
# Usage:
#   resolve-review-worktree.sh <declared-path> <pr-branch> <feature-slug>
#                              [--head <sha>] [--fork] [--dry-run]
#
# Resolution order, always inside the current repository:
#   1. the declared path, when it is a worktree of this repository
#   2. --fork only: the current checkout, when its HEAD is <sha>; otherwise
#      fail, because origin has no branch for a fork's PR
#   3. the checkout that already has <pr-branch> checked out
#   4. a new worktree on <pr-branch> from setup-worktree.sh
#
# --head is the PR's current head commit. Outcomes 2-4 require it: a branch name
# alone may match a fork's, a stale or an unrelated branch. A checkout or branch
# that does not contain <sha> is an error, and is left as it is.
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
  echo "Usage: resolve-review-worktree.sh <declared-path> <pr-branch> <feature-slug> [--head <sha>] [--fork] [--dry-run]" >&2
}

# True when commit $2 is in the history of $1; false when git does not know it.
contains() { git merge-base --is-ancestor "$2" "$1" 2>/dev/null; }

git_common_dir() { git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null; }

# Print the registered worktree path that has branch $1 checked out, if any.
branch_checkout() {
  git worktree list --porcelain | awk -v ref="branch refs/heads/$1" '
    /^worktree / { path = substr($0, 10) }
    $0 == ref && !found { print path; found = 1 }
  '
}

main() {
  local dry_run=false fork=false head=""
  local -a args=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --help | -h) usage; exit 0 ;;
      --dry-run) dry_run=true; shift ;;
      --fork) fork=true; shift ;;
      --head)
        [[ "${2:-}" =~ ^[0-9a-f]{40,64}$ ]] || die "--head requires a full commit sha"
        head="$2"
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

  [[ -n "$head" ]] || die "${missing}, and the PR head commit is unknown, so no other checkout can be verified. Check that gh can read the PR, then retry"
  local at="with PR head ${head:0:12}"

  if [[ "$fork" == true ]]; then
    [[ "$(git rev-parse HEAD)" == "$head" ]] \
      || die "${missing}, and the PR comes from a fork, so origin has no branch to recreate it from. Run 'gh pr checkout <N>' here (HEAD must be ${head}), then retry"
    note "${missing}; using the current checkout ${repo_root}, ${at}."
    printf '%s\n' "$repo_root"
    return 0
  fi

  local existing
  existing="$(branch_checkout "$branch")"
  if [[ -n "$existing" && -d "$existing" ]]; then
    [[ "$(git_common_dir "$existing" || true)" == "$common_dir" ]] \
      || die "${missing}, and ${existing}, registered here for '${branch}', now belongs to another repository. Move that directory away, then retry"
    contains "refs/heads/${branch}" "$head" \
      || die "${missing}, and ${existing} has '${branch}' checked out without the PR head ${head}. Update it (git -C '${existing}' pull --ff-only origin '${branch}'), then retry"
    note "${missing}; using ${existing}, where '${branch}' is already checked out ${at}."
    printf '%s\n' "$existing"
    return 0
  fi

  local repo_name
  repo_name="$(basename "$repo_root")"
  if [[ "$dry_run" == true ]]; then
    note "${missing}; a real run would create one on '${branch}' ${at}."
    ycc_feature_worktree_path "$repo_root" "$repo_name" "$slug"
    return 0
  fi

  # A directory deleted by hand stays registered and blocks git worktree add.
  # Removing that one entry drops metadata only; git refuses if it is locked.
  if [[ -n "$existing" ]]; then
    git worktree remove "$existing" >&2 || die "could not clear the stale worktree entry ${existing}"
  fi
  # Create or fast-forward the local branch. Git refuses to drop local commits;
  # that is fine as long as the branch already contains the PR head.
  git fetch --quiet origin "refs/heads/${branch}:refs/heads/${branch}" 2>/dev/null || true
  contains "refs/heads/${branch}" "$head" \
    || die "${missing}, and branch '${branch}' is absent or does not contain the PR head ${head} after a fetch from origin. Update the branch, then retry"

  local created
  created="$(bash "${SCRIPT_DIR}/setup-worktree.sh" parent "$repo_name" "$slug" --base-ref "$branch")" \
    || die "${missing}, and it could not be recreated from '${branch}'"
  note "${missing}; using ${created} on '${branch}' ${at} instead."
  printf '%s\n' "$created"
}

main "$@"
