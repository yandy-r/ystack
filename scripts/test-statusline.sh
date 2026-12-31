#!/usr/bin/env bash
# The statusline process and the session can be in different repositories.
set -euo pipefail

script="$(cd "$(dirname "$0")/.." && pwd)/ycc/settings/statusline-command.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp"
while IFS= read -r git_var; do unset "$git_var"; done < <(git rev-parse --local-env-vars)
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
repo="$tmp/session repo"
git init -q -b session "$repo"
echo initial > "$repo/tracked"
git -C "$repo" add tracked
git -C "$repo" -c user.name=Test -c user.email=test@example.org commit -qm initial

cd "$tmp"
input=$(jq -n --arg cwd "$repo" '{cwd: $cwd}')
line=$("$script" <<< "$input")
[[ "$line" == *"🌱 session"* ]] || { echo "Missing session branch" >&2; exit 1; }

git init -q -b process process
cd process
git -c user.name=Test -c user.email=test@example.org commit -q --allow-empty -m initial
mkdir "$repo/src"
touch "$repo/untracked"
line=$("$script" <<< "$(jq -n --arg cwd "$repo/src" '{cwd: $cwd}')")
[[ "$line" == *"🌱 session ?"* ]] || { echo "Missing untracked file outside session subtree" >&2; exit 1; }

echo changed >> "$repo/tracked"
git -C "$repo" add tracked
line=$("$script" <<< "$(jq -n --arg dir "$repo/src" '{workspace: {current_dir: $dir}, cwd: "."}')")
[[ "$line" == *"🌱 session !?+"* ]] || { echo "Wrong session status" >&2; exit 1; }

git -C "$repo" checkout -q --detach
sha=$(git -C "$repo" rev-parse --short HEAD)
line=$("$script" <<< "$input")
[[ "$line" == *"🌱 $sha !?+"* ]] || { echo "Wrong detached HEAD" >&2; exit 1; }

line=$("$script" <<< '{"cwd":".."}')
[[ "$line" != *"🌱"* ]] || { echo "Unexpected process branch" >&2; exit 1; }
echo "Statusline session Git checks passed"
