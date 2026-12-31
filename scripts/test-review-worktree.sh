#!/usr/bin/env bash
# test-review-worktree.sh — resolve-review-worktree.sh regressions (YAN-3551): a
# linear review Document names a parent worktree from another machine. Uses
# throwaway scratch repos only; no network, gh or Linear access.
set -euo pipefail
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd -P)"
HELPER="${SCRIPT_DIR}/../ycc/skills/_shared/scripts/resolve-review-worktree.sh"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/ycc-review-worktree.XXXXXX")"
SCRATCH="$(CDPATH='' cd -- "$SCRATCH" >/dev/null && pwd -P)"
trap 'rm -rf "$SCRATCH"' EXIT

# Git hooks export GIT_DIR and friends; clear them so scratch git calls never
# reach the caller's repository (same isolation as test-worktree-roots.sh).
while IFS= read -r git_var; do unset "$git_var"; done < <(git rev-parse --local-env-vars)
unset git_var YCC_WORKTREE_ROOT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="${SCRATCH}/gitconfig"
cat >"$GIT_CONFIG_GLOBAL" <<'EOF'
[user]
  name = ycc test
  email = ycc-test@example.invalid
[init]
  defaultBranch = main
[commit]
  gpgsign = false
EOF

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$1" >&2; }
assert_eq() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1: expected <$2>, got <$3>"; fi; }
assert_note() { if grep -qF -- "$2" "${SCRATCH}/err"; then ok "$1"; else bad "$1: <$2> not in <$(cat "${SCRATCH}/err")>"; fi; }

# run <checkout> <args...> — sets OUT and RC; stderr lands in $SCRATCH/err.
run() {
  local checkout="$1"
  shift
  RC=0
  OUT="$(cd "$checkout" && bash "$HELPER" "$@" 2>"${SCRATCH}/err")" || RC=$?
}

ORIGIN="${SCRATCH}/origin.git"
REVIEWER="${SCRATCH}/reviewer/app"
HEAD_BRANCH="feat/thing"
OTHER_MACHINE="/nonexistent/reviewer/app/.claude/worktrees/app-pr-7"
git init -q --bare "$ORIGIN"
git init -q "$REVIEWER"
git -C "$REVIEWER" remote add origin "$ORIGIN"
git -C "$REVIEWER" commit -q --allow-empty -m init
git -C "$REVIEWER" push -q origin main
git -C "$REVIEWER" branch "$HEAD_BRANCH"
git -C "$REVIEWER" worktree add -q "${REVIEWER}/.claude/worktrees/app-pr-7" "$HEAD_BRANCH"
DECLARED="${REVIEWER}/.claude/worktrees/app-pr-7"
git -C "$DECLARED" commit -q --allow-empty -m 'PR work'
git -C "$DECLARED" push -q origin "$HEAD_BRANCH"
PR_SHA="$(git -C "$DECLARED" rev-parse HEAD)"

new_clone() { # <name> -> prints the clone path ("app" keeps the repo name stable)
  git clone -q "$ORIGIN" "${SCRATCH}/$1/app" 2>/dev/null
  printf '%s\n' "${SCRATCH}/$1/app"
}

# Phase 1 runs before either declared or forced worktree setup.
check_head="${HELPER%/*}/check-review-head.sh"
review="${SCRATCH}/pr-7-review.md"
printf '**Branch**: feat/thing → main\n## Summary\n**Reviewed head**: %s\n' "$PR_SHA" >"$review"
bash "$check_head" "$review" "" 2>"${SCRATCH}/err"
assert_eq 'legacy review ignores body metadata' '' "$(cat "${SCRATCH}/err")"
printf '**Reviewed head**: %s\n' "$PR_SHA" >"$review"
bash "$check_head" "$review" "$PR_SHA" 2>"${SCRATCH}/err"
assert_eq 'unchanged head is quiet' '' "$(cat "${SCRATCH}/err")"
git -C "$DECLARED" commit -q --allow-empty -m 'review fix'
pushed=$(git -C "$DECLARED" rev-parse HEAD)
bash "$check_head" "$review" "$pushed" 2>"${SCRATCH}/err"
assert_note 'moved head warns without blocking resume' "PR head moved since review (reviewed $PR_SHA, current $pushed)"
bash "$check_head" "$review" "" 2>"${SCRATCH}/err"
assert_note 'unavailable head is explicit' 'cannot verify'

# The declared worktree exists in this repository: unchanged, returned as is.
run "$REVIEWER" "$DECLARED/" "$HEAD_BRANCH" pr-7
assert_eq 'declared worktree: exit' 0 "$RC"
assert_eq 'declared worktree: path' "$DECLARED" "$OUT"
assert_eq 'declared worktree: silent' '' "$(cat "${SCRATCH}/err")"

# Another machine: the path is absent, so recreate it from the PR head.
clone="$(new_clone 'with space')"
want="${clone}/.claude/worktrees/app-pr-7"
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH" pr-7 --head "$PR_SHA" --dry-run
assert_eq 'dry run: planned path' "$want" "$OUT"
assert_note 'dry run: says it would create' 'would create'
assert_eq 'dry run: no worktree' 1 "$(git -C "$clone" worktree list | wc -l | tr -d ' ')"
assert_eq 'dry run: no branch' '' "$(git -C "$clone" branch --list "$HEAD_BRANCH")"
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH" pr-7 --head "$PR_SHA"
assert_eq 'missing path: exit' 0 "$RC"
assert_eq 'missing path: recreated locally' "$want" "$OUT"
assert_eq 'missing path: at the PR head' "$PR_SHA" "$(git -C "$want" rev-parse HEAD)"
assert_eq 'missing path: on the PR branch' "$HEAD_BRANCH" "$(git -C "$want" branch --show-current)"
assert_note 'missing path: note names the declared path' "$OTHER_MACHINE"
assert_note 'missing path: note names the commit' "${PR_SHA:0:12}"
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH" pr-7 --head "$PR_SHA"
assert_eq 're-run: reuses the worktree' "$want" "$OUT"

# A directory deleted without `git worktree remove` is recreated too.
rm -rf "$want"
run "$clone" "$want" "$HEAD_BRANCH" pr-7 --head "$PR_SHA"
assert_eq 'deleted directory: recreated' "$want" "$OUT"
assert_eq 'deleted directory: at the PR head' "$PR_SHA" "$(git -C "$want" rev-parse HEAD 2>/dev/null)"

# The path exists on this machine but belongs to another clone.
clone="$(new_clone foreign)"
run "$clone" "$DECLARED" "$HEAD_BRANCH" pr-7 --head "$PR_SHA"
assert_eq "another clone's worktree: not used" "${clone}/.claude/worktrees/app-pr-7" "$OUT"

# The PR branch is already checked out here: fall back to that checkout.
clone="$(new_clone current)"
git -C "$clone" switch -q "$HEAD_BRANCH" 2>/dev/null
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH" pr-7 --head "$PR_SHA"
assert_eq 'branch checked out: uses the checkout' "$clone" "$OUT"
assert_note 'branch checked out: note' 'already checked out'

# That checkout is behind the PR head: stop, and leave it alone.
git -C "$clone" reset -q --hard origin/main
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH" pr-7 --head "$PR_SHA"
assert_eq 'checkout behind the PR head: exit' 1 "$RC"
assert_note 'checkout behind the PR head: remedy' 'pull --ff-only'
assert_eq 'checkout behind the PR head: untouched' "$(git -C "$clone" rev-parse origin/main)" "$(git -C "$clone" rev-parse HEAD)"

# The PR head is unknown (no gh): a branch name alone proves nothing.
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH" pr-7
assert_eq 'unknown PR head: exit' 1 "$RC"
assert_note 'unknown PR head: reason' 'PR head commit is unknown'

# Another clone now sits where this repository's branch worktree used to be.
clone="$(new_clone replaced)"
git -C "$clone" worktree add -q "${SCRATCH}/moved" "$HEAD_BRANCH" 2>/dev/null
rm -rf "${SCRATCH}/moved"
git clone -q "$ORIGIN" "${SCRATCH}/moved" 2>/dev/null
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH" pr-7 --head "$PR_SHA"
assert_eq 'replaced worktree: exit' 1 "$RC"
assert_note 'replaced worktree: reason' 'another repository'
assert_eq 'replaced worktree: kept' yes "$([[ -d "${SCRATCH}/moved/.git" ]] && echo yes)"

# A local branch behind origin is fast-forwarded; local-only commits are kept.
clone="$(new_clone stale)"
git -C "$clone" branch -q "$HEAD_BRANCH" origin/main
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH" pr-7 --head "$PR_SHA"
assert_eq 'stale branch: fast-forwarded' "$PR_SHA" "$(git -C "$OUT" rev-parse HEAD)"
clone="$(new_clone ahead)"
git -C "$clone" switch -q "$HEAD_BRANCH" 2>/dev/null
git -C "$clone" commit -q --allow-empty -m local
ahead="$(git -C "$clone" rev-parse HEAD)"
git -C "$clone" switch -q main
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH" pr-7 --head "$PR_SHA"
assert_eq 'local commits: kept' "$ahead" "$(git -C "$OUT" rev-parse HEAD)"

# Local history that lacks the PR head (diverged) is neither used nor changed.
clone="$(new_clone diverged)"
git -C "$clone" switch -q --no-track -c "$HEAD_BRANCH" origin/main
git -C "$clone" commit -q --allow-empty -m diverged
diverged="$(git -C "$clone" rev-parse HEAD)"
git -C "$clone" switch -q main
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH" pr-7 --head "$PR_SHA"
assert_eq 'diverged branch: exit' 1 "$RC"
assert_note 'diverged branch: reason' 'does not contain the PR head'
assert_eq 'diverged branch: kept' "$diverged" "$(git -C "$clone" rev-parse "$HEAD_BRANCH")"
assert_eq 'diverged branch: no worktree' 1 "$(git -C "$clone" worktree list | wc -l | tr -d ' ')"

# Fork PR: its branch name may match an unrelated local branch (here main).
clone="$(new_clone fork)"
run "$clone" "$OTHER_MACHINE" main pr-7 --fork --head "$PR_SHA"
assert_eq 'fork, head not here: exit' 1 "$RC"
assert_eq 'fork, head not here: no path' '' "$OUT"
assert_note 'fork, head not here: remedy' 'gh pr checkout'
git -C "$clone" switch -q -c fork-work "$PR_SHA"
run "$clone" "$OTHER_MACHINE" main pr-7 --fork --head "$PR_SHA"
assert_eq 'fork, head checked out: current checkout' "$clone" "$OUT"
assert_note 'fork, head checked out: note' 'current checkout'
git -C "$clone" commit -q --allow-empty -m 'integration work'
run "$clone" "$OTHER_MACHINE" main pr-7 --fork --head "$PR_SHA"
assert_eq 'fork, branch only contains the head: exit' 1 "$RC"

# Bad input and an unknown branch fail without creating anything.
run "$clone" "$OTHER_MACHINE" no-such-branch pr-7 --head "$PR_SHA"
assert_eq 'unknown branch: exit' 1 "$RC"
run "$clone" "$OTHER_MACHINE" --upload-pack=x pr-7 --head "$PR_SHA"
assert_eq 'option-like branch: exit' 1 "$RC"
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH" ../escape
assert_eq 'path-like slug: exit' 1 "$RC"
run "$clone" "$OTHER_MACHINE" "$HEAD_BRANCH"
assert_eq 'missing argument: exit' 1 "$RC"
assert_eq 'failures: no worktree' 1 "$(git -C "$clone" worktree list | wc -l | tr -d ' ')"

# A local commit is not evidence of publication. Use a separate branch and clone.
check_fix="${HELPER%/*}/check-review-fix.sh"
publisher="$(new_clone publisher)"
reader="$(new_clone reader)"
git -C "$publisher" switch -qc publish-test
git -C "$publisher" commit -q --allow-empty -m fix
fix="$(git -C "$publisher" rev-parse HEAD)"
check_publication() {
  local rc=0
  bash "$check_fix" "$2" "$3" "$4" || rc=$?
  assert_eq "$1" "$5" "$rc"
}
check_publication 'local commit only' "$publisher" "$fix" "$PR_SHA" 1
git -C "$publisher" push -q origin publish-test
check_publication 'reader lacks history' "$reader" "$fix" "$fix" 1
git -C "$reader" fetch -q origin publish-test
check_publication 'published fix' "$reader" "$fix" "$fix" 0
check_publication 'fetched but stale checkout' "$reader" "$fix" "$(git -C "$reader" rev-parse --verify HEAD)" 1
git -C "$reader" switch -q --detach "$fix"
check_publication 'synchronized checkout' "$reader" "$fix" "$(git -C "$reader" rev-parse --verify HEAD)" 0
git -C "$publisher" commit -q --allow-empty -m followup
git -C "$publisher" push -q origin publish-test
git -C "$reader" fetch -q origin publish-test
check_publication 'later PR head' "$reader" "$fix" "$(git -C "$reader" rev-parse FETCH_HEAD)" 0
check_publication 'unrelated PR head' "$reader" "$fix" "$PR_SHA" 1
check_publication 'missing PR head' "$reader" "$fix" '' 1
check_publication 'symbolic fix ref' "$reader" HEAD "$fix" 1

printf 'test-review-worktree.sh: %s passed, %s failed\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
