#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUNDLE_ROOT="${REPO_ROOT}/ycc/skills/formatters/scripts/bundle"
PROFILE_SCRIPT="${REPO_ROOT}/ycc/skills/formatters/scripts/profile-style.sh"
STYLE_SCRIPT="${BUNDLE_ROOT}/style.sh"

# Git hooks (pre-push) export GIT_DIR / GIT_WORK_TREE / GIT_INDEX_FILE. Every
# fixture below is a throwaway directory that must be judged on its own — with
# those inherited, git resolves them against the host repository instead, so the
# non-git fixtures look like work trees and enumerate the wrong file list.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX

assert_eq() {
  local actual="$1"
  local expected="$2"
  local message="$3"
  if [[ "$actual" != "$expected" ]]; then
    echo "validate-formatters-bundle: ${message}: expected '${expected}', got '${actual}'" >&2
    exit 1
  fi
}

read_profile_value() {
  local profile_file="$1"
  local key="$2"
  awk -F= -v target="$key" '$1 == target { print $2 }' "$profile_file"
}

assert_package_deps() {
  local package_json="$1"
  local expect_prettier="$2"
  python3 - "$package_json" "$expect_prettier" <<'PY'
import json, sys
path, expect_prettier = sys.argv[1], sys.argv[2] == "true"
data = json.load(open(path, encoding="utf-8"))
deps = data.get("devDependencies", {})

assert deps.get("@biomejs/biome") == "2.3.11", deps
assert deps.get("typescript") == "^5.6.3", deps

has_prettier = "prettier" in deps
has_markdownlint = "markdownlint-cli" in deps
if expect_prettier:
    assert has_prettier and has_markdownlint, deps
else:
    assert not has_prettier and not has_markdownlint, deps
PY
}

tmp_root="$(mktemp -d)"
cleanup() {
  rm -rf "$tmp_root"
}
trap cleanup EXIT

# The non-git fixtures below rely on tmp_root NOT living inside a git work tree
# (otherwise profile-style.sh would enumerate via the parent repo's git index).
# Fail loudly rather than silently mis-test if TMPDIR points inside a repo.
if git -C "$tmp_root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "validate-formatters-bundle: TMPDIR ($tmp_root) is inside a git work tree; set TMPDIR to a non-repo path." >&2
  exit 1
fi

# Managed aliases must leave project recipes and their phony status alone.
aliases="${REPO_ROOT}/ycc/skills/formatters/scripts/apply-aliases.sh"
for runner in Makefile justfile; do
  project="$tmp_root/$runner-project"
  mkdir "$project"
  file="$project/$runner"
  if [[ "$runner" == Makefile ]]; then
    printf 'define HELP\nlint-staged: check sources\nendef\n' > "$file"
    printf 'lint:\n\t@echo project\ncheck format :\n\t@echo project\n' >> "$file"
  else
    printf "help := '''\nlint-staged:\n'''\n" > "$file"
    printf 'lint:\n    echo project\n\nformat path="src":\n    echo {{path}}\n\nalias format-staged := lint\n' >> "$file"
  fi
  printf '\n# lint-staged:\nlint-fix:\n\t@echo custom\n' >> "$file"
  cp "$file" "$project/original"
  "$aliases" --target "$project" --dry-run >/dev/null
  cmp "$file" "$project/original"
  "$aliases" --target "$project" >/dev/null
  for pass in initial refresh; do
    if [[ "$pass" == refresh ]]; then
      "$aliases" --target "$project" --force >/dev/null
    fi
    head -n "$(wc -l < "$project/original")" "$file" | cmp - "$project/original"
    managed="$(sed -n '/^# --- ycc:formatters/,$p' "$file")"
    assert_eq "$(grep -Ec '^(lint|format|lint-fix):' <<<"$managed" || true)" 0 "$runner conflicts ($pass)"
    assert_eq "$(grep -c '^lint-staged:' <<<"$managed")" 1 "$runner missing alias ($pass)"
    assert_eq "$(grep -c '^lint-fix-modified:' <<<"$managed")" 1 "$runner prefix ($pass)"
    if [[ "$runner" == justfile ]]; then
      assert_eq "$(grep -c '^format-staged:' <<<"$managed" || true)" 0 "Just alias"
    else
      phony="$(sed -n '/^\.PHONY:/,/^$/p' "$file")"
      assert_eq "$(grep -Eoc '(^| )(lint|format|lint-fix)( |$)' <<<"$phony" || true)" 0 "project phony names"
      grep -q 'format-modified' <<<"$phony"
    fi
  done
  # Custom templates can use spaced Make headers or Just parameters.
  cp "$project/original" "$file"
  if [[ "$runner" == Makefile ]]; then
    printf 'format :\n\t@echo duplicate\nformat-modified :\n\t@echo missing\n' > "$project/makefile-snippet.mk.tmpl"
  else
    printf 'format path="src":\n    echo duplicate\nformat-modified path="src":\n    echo missing\n' > "$project/justfile-snippet.just.tmpl"
  fi
  "$aliases" --target "$project" --template-dir "$project" >/dev/null
  assert_eq "$(grep -c duplicate "$file" || true)" 0 "$runner custom conflict"
  assert_eq "$(grep -c missing "$file")" 1 "$runner custom alias"
done

# EOF at each prompt should keep the file and allow initialization to finish.
eof_dir="$tmp_root/eof"
mkdir "$eof_dir"
for file in .markdownlint.json .golangci.yml .gitignore; do
  printf 'keep me\n' > "$eof_dir/$file"
done
output="$("$BUNDLE_ROOT/init-formatters.sh" --md --go --shell "$eof_dir" </dev/null)"
for file in .markdownlint.json .golangci.yml .gitignore; do
  assert_eq "$(cat "$eof_dir/$file")" "keep me" "EOF at $file"
done
[[ -f "$eof_dir/.markdownlintignore" ]]
[[ "$output" == *"Summary:"* && "$output" == *"Failed: 0"* ]]

# A skipped collision must remain unmanaged across subsequent upgrades.
(
  mkdir -p "$tmp_root/sync/scripts"
  cd "$tmp_root/sync"
  "$STYLE_SCRIPT" init --copy --shell --yes --dry-run >/dev/null
  [[ ! -e scripts/.style-bundle-manifest ]]
  printf 'local\n' > scripts/lint.sh
  "$STYLE_SCRIPT" init --copy --shell --yes >/dev/null
  printf 'old\n' > scripts/style.sh
  touch scripts/stale.sh
  "$STYLE_SCRIPT" init --copy --shell --yes >/dev/null
  grep -qx old scripts/style.sh
  printf 'stale.sh\n' >> scripts/.style-bundle-manifest
  preview="$("$STYLE_SCRIPT" init --sync --shell --yes --dry-run)"
  [[ "$preview" == *"Would overwrite: $PWD/scripts/style.sh"* ]]
  grep -qx old scripts/style.sh
  for pass in 1 2; do
    "$STYLE_SCRIPT" init --sync --shell --yes >/dev/null
    cmp "$STYLE_SCRIPT" scripts/style.sh
    grep -qx local scripts/lint.sh
    assert_eq "$(grep -Fxc lint.sh scripts/.style-bundle-manifest || true)" 0 "unmanaged collision on pass $pass"
    [[ ! -e scripts/stale.sh ]]
  done
  "$STYLE_SCRIPT" init --sync --shell --yes --force >/dev/null
  cmp "$BUNDLE_ROOT/lint.sh" scripts/lint.sh
  grep -Fxq lint.sh scripts/.style-bundle-manifest
  ./scripts/style.sh init --copy --force --shell --yes >/dev/null
  mv scripts/lint.sh local-lint.sh
  printf 'custom\n' > local-lint.sh
  ln -s ../local-lint.sh scripts/lint.sh
  "$STYLE_SCRIPT" init --sync --shell --yes >/dev/null
  [[ -L scripts/lint.sh ]]
  grep -qx custom local-lint.sh
)

# An existing Python project must not stop the remaining setup phases.
python_dir="${tmp_root}/python-existing"
mkdir -p "$python_dir"
printf '[project]\nname = "example"\n' > "$tmp_root/original.toml"
cp "$tmp_root/original.toml" "$python_dir/pyproject.toml"
status=0
output="$("$STYLE_SCRIPT" init --copy --python --yes --target "$python_dir" 2>&1)" || status=$?
assert_eq "$status" 0 "init with existing pyproject.toml"
cmp "$tmp_root/original.toml" "$python_dir/pyproject.toml"
for expected in "Skipped: 1" "Failed: 0" "Merge the Ruff/Black settings from scripts/templates/python-pyproject.toml manually."; do
  [[ "$output" == *"$expected"* ]] || {
    echo "Missing '$expected' in Python init output: $output" >&2
    exit 1
  }
done

# Distinguish a missing PyYAML import from a failed merge without depending on host Python.
(
  mkdir "$tmp_root/lefthook"
  cd "$tmp_root/lefthook"
  echo 'has_git=true' > profile
  echo 'pre-push: {}' > original
  cp original lefthook.yml
  cat > python3 <<'EOF'
#!/bin/sh
if [ "$1" = "-c" ]; then
  exit "$import_status"
fi
echo partial > "$2"
exit 1
EOF
  chmod +x python3
  for import_status in 1 0; do
    PATH="$PWD:$PATH" import_status="$import_status" \
      "${BUNDLE_ROOT}/../apply-hooks.sh" --target . --profile-file profile --tool=lefthook 2> warnings
    cmp original lefthook.yml
    grep -q 'manual merge required' warnings
    expected='python merge failed'
    if [[ "$import_status" == 1 ]]; then
      expected='PyYAML not found'
    fi
    grep -q "$expected" warnings || { cat warnings >&2; exit 1; }
  done
)

# Run the installed Husky hook through Git with an unrelated tracked edit.
(
  git init -q "$tmp_root/husky"
  cd "$tmp_root/husky"
  git config user.name "Formatter test"
  git config user.email "formatter@example.invalid"
  git config commit.gpgsign false
  git config core.hooksPath .husky
  printf 'base\n' > unrelated
  git add unrelated
  git commit -qm base

  mkdir scripts
  printf 'has_git=true\nhas_husky=true\n' > profile
  "${BUNDLE_ROOT}/../apply-hooks.sh" --target . --profile-file profile >/dev/null
  if "${BUNDLE_ROOT}/../apply-hooks.sh" --target . --profile-file profile --tool native 2> warnings; then
    echo "unexpected native hook support" >&2
    exit 1
  fi
  grep -q 'unknown tool: native' warnings
  cat > scripts/style.sh <<'EOF'
#!/bin/sh
echo "$*" >> calls
echo "$1" >> "$fixture_path"
EOF
  chmod +x scripts/style.sh
  echo draft > unrelated
  export fixture_path
  for fixture_path in selected 'staged [1]'; do
    : > calls
    echo staged > "$fixture_path"
    git add -- "$fixture_path"
    git commit -qm formatted
    assert_eq "$(git show HEAD:unrelated)" base "Husky committed unrelated changes"
    assert_eq "$(cat unrelated)" draft "Husky changed unrelated worktree content"
    assert_eq "$(git show "HEAD:$fixture_path")" $'staged\nlint\nformat' "Husky staged fixes"
    assert_eq "$(cat calls)" $'lint --staged --fix\nformat --staged' "Husky scope"
  done

  : > calls
  git rm -q selected
  git commit -qm deletion
  assert_eq "$(cat calls)" "" "Husky ran fixers for a deletion-only commit"
)

# A formatter failure must survive the driver's "run_*_format || exit_code=1".
(
  git init -q "$tmp_root/scoped"
  cd "$tmp_root/scoped"
  unset PROJECT_ROOT PYTHON_PROJECT_DIR GO_PROJECT_DIR TS_PROJECT_DIR RUST_PROJECT_DIR
  touch example.{py,rs,ts,go} Cargo.toml
  echo '{}' > package.json
  git add example.*
  mkdir -p node_modules/.bin
  export PATH="$PWD/node_modules/.bin:$PATH"
  for tool in black cargo biome gofmt goimports; do
    cat > "node_modules/.bin/$tool" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
step="${0##*/}"
if [[ "$step" == biome ]]; then
  echo "$*" > biome-args
  step="biome-$1"
fi
if [[ "$step" == "$FAIL_STEP" ]]; then
  echo "failed $step"
  exit 2
fi
EOF
    chmod +x "node_modules/.bin/$tool"
  done

  for scope in "" --staged; do
    files="example.ts"
    if [[ -z "$scope" ]]; then files="package.json example.ts"; fi
    FAIL_STEP=none "$STYLE_SCRIPT" lint --ts ${scope:+"$scope"} >/dev/null
    assert_eq "$(<biome-args)" "ci $files" "lint --ts $scope"
    FAIL_STEP=none "$STYLE_SCRIPT" lint --fix --ts ${scope:+"$scope"} >/dev/null
    assert_eq "$(<biome-args)" "check --fix $files" "lint --fix --ts $scope"
  done

  tracks=(--python --rust --ts --go)
  output="$(FAIL_STEP=none "$STYLE_SCRIPT" format --modified "${tracks[@]}")"
  assert_eq "${output##*$'\n'}" "All formatting complete." "successful modified format"

  for step in black cargo biome-format biome-check gofmt goimports; do
    status=0
    output="$(FAIL_STEP="$step" "$STYLE_SCRIPT" format --staged "${tracks[@]}")" || status=$?
    assert_eq "$status" 1 "staged format with failing $step"
    [[ "$output" == *"failed $step"* && "$output" != *"All formatting complete."* ]] || {
      echo "Unexpected output for failing $step: $output" >&2
      exit 1
    }
  done
)

ts_auto_dir="${tmp_root}/ts-auto"
mkdir -p "${ts_auto_dir}/src"
cat > "${ts_auto_dir}/package.json" <<'EOF'
{
  "name": "ts-auto",
  "private": true
}
EOF
cat > "${ts_auto_dir}/tsconfig.json" <<'EOF'
{
  "compilerOptions": {
    "strict": true
  },
  "include": ["src"]
}
EOF
cat > "${ts_auto_dir}/src/main.ts" <<'EOF'
export const value = 1;
EOF

ts_auto_profile="${tmp_root}/ts-auto.profile"
"${PROFILE_SCRIPT}" "${ts_auto_dir}" > "${ts_auto_profile}"
assert_eq "$(read_profile_value "${ts_auto_profile}" detect_ts)" "true" "ts-auto detect_ts"
assert_eq "$(read_profile_value "${ts_auto_profile}" detect_docs)" "false" "ts-auto detect_docs"

pkg_docs_dir="${tmp_root}/pkg-docs"
mkdir -p "${pkg_docs_dir}"
cat > "${pkg_docs_dir}/package.json" <<'EOF'
{
  "name": "pkg-docs",
  "private": true
}
EOF
cat > "${pkg_docs_dir}/config.json" <<'EOF'
{
  "name": "pkg-docs"
}
EOF

pkg_docs_profile="${tmp_root}/pkg-docs.profile"
"${PROFILE_SCRIPT}" "${pkg_docs_dir}" > "${pkg_docs_profile}"
assert_eq "$(read_profile_value "${pkg_docs_profile}" detect_ts)" "false" "pkg-docs detect_ts"
assert_eq "$(read_profile_value "${pkg_docs_profile}" detect_docs)" "true" "pkg-docs detect_docs"

ts_scaffold_dir="${tmp_root}/ts-scaffold"
mkdir -p "${ts_scaffold_dir}"
"${STYLE_SCRIPT}" init --copy --yes --target "${ts_scaffold_dir}" --ts >/dev/null
assert_package_deps "${ts_scaffold_dir}/package.json" "false"
test ! -f "${ts_scaffold_dir}/.prettierrc" || {
  echo "validate-formatters-bundle: TS-only scaffold should not create .prettierrc" >&2
  exit 1
}

ts_docs_scaffold_dir="${tmp_root}/ts-docs-scaffold"
mkdir -p "${ts_docs_scaffold_dir}"
"${STYLE_SCRIPT}" init --copy --yes --target "${ts_docs_scaffold_dir}" --ts --docs >/dev/null
assert_package_deps "${ts_docs_scaffold_dir}/package.json" "true"
test -f "${ts_docs_scaffold_dir}/.prettierrc" || {
  echo "validate-formatters-bundle: TS+docs scaffold should create .prettierrc" >&2
  exit 1
}
test -f "${ts_docs_scaffold_dir}/.markdownlint.json" || {
  echo "validate-formatters-bundle: TS+docs scaffold should create .markdownlint.json" >&2
  exit 1
}

docs_json_dir="${tmp_root}/docs-json"
mkdir -p "${docs_json_dir}"
cat > "${docs_json_dir}/config.json" <<'EOF'
{
  "name": "docs-json"
}
EOF

docs_json_profile="${tmp_root}/docs-json.profile"
"${PROFILE_SCRIPT}" "${docs_json_dir}" > "${docs_json_profile}"
assert_eq "$(read_profile_value "${docs_json_profile}" detect_ts)" "false" "docs-json detect_ts"
assert_eq "$(read_profile_value "${docs_json_profile}" detect_docs)" "true" "docs-json detect_docs"

templates_dir="${tmp_root}/templates-docs"
mkdir -p "${templates_dir}/scripts/templates"
cat > "${templates_dir}/scripts/templates/readme.md" <<'EOF'
# Template docs
EOF

template_paths="$(
  PROJECT_ROOT="${templates_dir}" \
  bash -lc '. "'"${BUNDLE_ROOT}"'/lib/modified-files.sh"; list_repo_paths "" ".md"'
)"
if ! printf '%s\n' "${template_paths}" | grep -Fq "${templates_dir}/scripts/templates/readme.md"; then
  echo "validate-formatters-bundle: scripts/templates/readme.md should remain lintable when user-authored" >&2
  exit 1
fi

# --- git-mode detection is ignore-aware: stray source under gitignored / nested
#     vendored dirs must NOT flip detect_* (the reported false-positive bug). ---
git_vendored_dir="${tmp_root}/git-vendored"
mkdir -p "${git_vendored_dir}/src" \
  "${git_vendored_dir}/node_modules/pkg" \
  "${git_vendored_dir}/dist/dev" \
  "${git_vendored_dir}/packages/app/node_modules"
git -C "${git_vendored_dir}" init -q
printf 'node_modules/\ndist/\n' > "${git_vendored_dir}/.gitignore"
printf 'export const v = 1;\n' > "${git_vendored_dir}/src/main.ts"
printf 'fn main() {}\n' > "${git_vendored_dir}/node_modules/pkg/fixture.rs"
printf 'print(1)\n' > "${git_vendored_dir}/dist/dev/gen.py"
printf 'print(2)\n' > "${git_vendored_dir}/packages/app/node_modules/dep.py"
printf '{ "name": "git-vendored", "private": true }\n' > "${git_vendored_dir}/package.json"
git -C "${git_vendored_dir}" add -A >/dev/null 2>&1

git_vendored_profile="${tmp_root}/git-vendored.profile"
"${PROFILE_SCRIPT}" "${git_vendored_dir}" > "${git_vendored_profile}"
assert_eq "$(read_profile_value "${git_vendored_profile}" detect_ts)" "true" "git-vendored detect_ts"
assert_eq "$(read_profile_value "${git_vendored_profile}" detect_rust)" "false" "git-vendored detect_rust (node_modules/*.rs must not count)"
assert_eq "$(read_profile_value "${git_vendored_profile}" detect_python)" "false" "git-vendored detect_python (gitignored + nested node_modules/*.py must not count)"

# --- git-mode: generic-word dirs (env/) match root-relative only, so a tracked
#     NESTED env/ source dir is still detected (no over-exclusion regression). ---
git_env_dir="${tmp_root}/git-env"
mkdir -p "${git_env_dir}/src/env"
git -C "${git_env_dir}" init -q
printf 'ENV = 1\n' > "${git_env_dir}/src/env/settings.py"
git -C "${git_env_dir}" add -A >/dev/null 2>&1

git_env_profile="${tmp_root}/git-env.profile"
"${PROFILE_SCRIPT}" "${git_env_dir}" > "${git_env_profile}"
assert_eq "$(read_profile_value "${git_env_profile}" detect_python)" "true" "git-env detect_python (tracked nested env/*.py must still count)"

# --- user excludes: a COMMITTED, non-gitignored vendored tree is dropped from
#     detection and linting via .style-excludes / STYLE_EXTRA_EXCLUDES. ---
user_ex_dir="${tmp_root}/user-excludes"
mkdir -p "${user_ex_dir}/src" "${user_ex_dir}/config/data/trash" "${user_ex_dir}/third_party"
git -C "${user_ex_dir}" init -q
printf 'export const v = 1;\n' > "${user_ex_dir}/src/main.ts"
printf 'print(1)\n' > "${user_ex_dir}/config/data/trash/gen.py"
printf 'fn main() {}\n' > "${user_ex_dir}/third_party/lib.rs"
printf '# vendored reference data\n./config/data/trash/  # trailing comment\n\n' > "${user_ex_dir}/.style-excludes"
git -C "${user_ex_dir}" add -A >/dev/null 2>&1

user_ex_profile="${tmp_root}/user-excludes.profile"
STYLE_EXTRA_EXCLUDES="third_party:nope" "${PROFILE_SCRIPT}" "${user_ex_dir}" > "${user_ex_profile}"
assert_eq "$(read_profile_value "${user_ex_profile}" detect_python)" "false" "user-excludes detect_python (.style-excludes entry)"
assert_eq "$(read_profile_value "${user_ex_profile}" detect_rust)" "false" "user-excludes detect_rust (STYLE_EXTRA_EXCLUDES entry)"
assert_eq "$(read_profile_value "${user_ex_profile}" detect_ts)" "true" "user-excludes detect_ts"

# A '#' inside an entry is part of the path, not a comment.
printf 'print(3)\n' > "${user_ex_dir}/a#b.py"
printf 'a#b.py\n' > "${user_ex_dir}/.style-excludes"
user_ex_hash_paths="$(
  PROJECT_ROOT="${user_ex_dir}" \
  bash -c '. "'"${BUNDLE_ROOT}"'/lib/modified-files.sh"; style_load_extra_excludes "$PROJECT_ROOT"; list_repo_paths ""'
)"
assert_eq "$(printf '%s\n' "${user_ex_hash_paths}" | grep -c 'a#b.py' || true)" "0" "user-excludes keeps '#' inside entries"
printf '# vendored reference data\n./config/data/trash/  # trailing comment\n\n' > "${user_ex_dir}/.style-excludes"

user_ex_paths="$(
  PROJECT_ROOT="${user_ex_dir}" \
  bash -c '. "'"${BUNDLE_ROOT}"'/lib/modified-files.sh"; style_load_extra_excludes "$PROJECT_ROOT"; list_repo_paths ""'
)"
assert_eq "$(printf '%s\n' "${user_ex_paths}" | grep -c 'config/data/trash' || true)" "0" "user-excludes linting drops .style-excludes paths"
assert_eq "$(printf '%s\n' "${user_ex_paths}" | grep -c 'src/main.ts' || true)" "1" "user-excludes linting keeps project source"

# --- symlinks: tools (notably Prettier) reject explicitly named symlinks, so
#     they never reach a lint file list. The skip is silent only when the
#     resolved target is a tracked path this same filter includes; otherwise it
#     must warn on stderr so unlinted targets stay visible. ---
git_link_dir="${tmp_root}/git-symlink"
mkdir -p "${git_link_dir}"
git -C "${git_link_dir}" init -q
printf '# real\n' > "${git_link_dir}/real.md"
ln -s real.md "${git_link_dir}/link.md"
printf '# untracked\n' > "${git_link_dir}/untracked.md"
ln -s untracked.md "${git_link_dir}/link-untracked.md"
printf '# outside\n' > "${tmp_root}/outside-target.md"
ln -s ../outside-target.md "${git_link_dir}/link-outside.md"
git -C "${git_link_dir}" add real.md link.md link-untracked.md link-outside.md

git_link_stdout="${tmp_root}/git-symlink.stdout"
git_link_stderr="${tmp_root}/git-symlink.stderr"
PROJECT_ROOT="${git_link_dir}" \
  bash -c '. "'"${BUNDLE_ROOT}"'/lib/modified-files.sh"; list_repo_paths "" ".md"' \
  > "${git_link_stdout}" 2> "${git_link_stderr}"

if ! grep -Fq "${git_link_dir}/real.md" "${git_link_stdout}"; then
  echo "validate-formatters-bundle: symlinked repo should still list the real target" >&2
  exit 1
fi
if grep -Fq "${git_link_dir}/link.md" "${git_link_stdout}"; then
  echo "validate-formatters-bundle: tracked symlink must not appear on a lint file list" >&2
  exit 1
fi
if ! grep -Fq 'skipping symlink link-untracked.md' "${git_link_stderr}"; then
  echo "validate-formatters-bundle: symlink to untracked target should warn on stderr" >&2
  exit 1
fi
if ! grep -Fq 'skipping symlink link-outside.md' "${git_link_stderr}"; then
  echo "validate-formatters-bundle: symlink to out-of-repo target should warn on stderr" >&2
  exit 1
fi
if grep -Fq 'skipping symlink link.md' "${git_link_stderr}"; then
  echo "validate-formatters-bundle: tracked-and-linted symlink target should skip silently" >&2
  exit 1
fi

# --- In-place use: this repo calls the bundle instead of vendoring a copy. ---
# Without a vendored scripts/lib/shellcheck-version.sh, the resolver falls back
# to the pin next to itself.
inplace_dir="${tmp_root}/inplace"
mkdir -p "$inplace_dir"
inplace_pin="$(
  # shellcheck source=../ycc/skills/formatters/scripts/bundle/lib/shellcheck-resolve.sh
  source "${BUNDLE_ROOT}/lib/shellcheck-resolve.sh"
  read_shellcheck_pinned_version "$inplace_dir"
)"
bundle_pin="$(
  # shellcheck source=../ycc/skills/formatters/scripts/bundle/lib/shellcheck-version.sh
  source "${BUNDLE_ROOT}/lib/shellcheck-version.sh"
  shellcheck_pinned_version
)"
assert_eq "$inplace_pin" "$bundle_pin" "in-place shellcheck pin falls back to the bundle helper"

# SHELLCHECK_INSTALL_ROOT points the installer at the calling project's tools/.
# A fake binary at the pinned version keeps this offline (the installer exits early).
mkdir -p "${inplace_dir}/tools"
printf '#!/usr/bin/env bash\necho "version: %s"\n' "$bundle_pin" > "${inplace_dir}/tools/shellcheck"
chmod +x "${inplace_dir}/tools/shellcheck"
install_out="$(SHELLCHECK_INSTALL_ROOT="$inplace_dir" bash "${BUNDLE_ROOT}/install-shellcheck.sh")"
assert_eq "$install_out" "shellcheck ${bundle_pin} already installed at ${inplace_dir}/tools/shellcheck" \
  "SHELLCHECK_INSTALL_ROOT selects the install root"

# The repo's own extra excludes live in .style-excludes as configuration.
repo_excluded="$(
  # shellcheck source=../ycc/skills/formatters/scripts/bundle/lib/excludes.sh
  source "${BUNDLE_ROOT}/lib/excludes.sh"
  style_load_extra_excludes "$REPO_ROOT"
  for rel in .omp-plugin/x packages/opencode/x packages/omp/x packages/pi/x scripts/sync.sh; do
    if path_is_excluded "$rel"; then printf '%s ' "$rel"; fi
  done
)"
assert_eq "$repo_excluded" ".omp-plugin/x packages/opencode/x packages/omp/x packages/pi/x " \
  "repo .style-excludes drops the generated trees and nothing else"

# Keep the pre-install snapshot throughout, as the skill does. --profile=rust
# resolves to --rust even though detection found Python and docs.
appliers="$(dirname "$PROFILE_SCRIPT")"
project="$tmp_root/apply-order"
git init -q "$project"
touch "$project/pyproject.toml" "$project/README.md"
snapshot="$tmp_root/apply-order.profile"
"$PROFILE_SCRIPT" "$project" > "$snapshot"
assert_eq "$(read_profile_value "$snapshot" detect_python)" true "apply-order fixture"
args=(--target "$project" --profile-file "$snapshot")
"$appliers/apply-ci.sh" "${args[@]}" --rust
"$appliers/apply-hooks.sh" "${args[@]}"
"$appliers/apply-docs.sh" "${args[@]}" --rust
workflows="$project/.github/workflows"
assert_eq "$(grep '^  lint-' "$workflows/lint.yml")" "  lint-rust:" "CI stack override"
grep -q 'rust-toolchain' "$workflows/lint-autofix.yml"
grep -Fq '**Rust**' "$project/README.md"
grep -q 'Lint runs automatically' "$project/README.md"
grep -q 'lefthook install' "$project/README.md"
if grep -Eq 'ycc:formatters --(ci|hooks)|\*\*Python\*\*' "$project/README.md"; then
  echo "validate-formatters-bundle: README used stale detection" >&2
  exit 1
fi

# With no stack arguments both renderers must fall back to the profile,
# including under nounset on Bash versions before 4.4.
"$appliers/apply-ci.sh" "${args[@]}" --force
"$appliers/apply-docs.sh" "${args[@]}" --force
grep -q '^  lint-python:' "$workflows/lint.yml"
grep -Fq '**Python**' "$project/README.md"
grep -Fq '**/*.{md,mdx,json,jsonc,yaml,yml}' "$workflows/lint.yml"

# Docs-only CI still leaves JSON to TypeScript, just like local docs lint.
touch "$project/tsconfig.json"
"$PROFILE_SCRIPT" "$project" > "$snapshot"
"$appliers/apply-ci.sh" "${args[@]}" --force --docs
assert_eq "$(grep '^  lint-' "$workflows/lint.yml")" "  lint-docs:" "docs-only selection"
grep -Fq '**/*.{md,mdx,yaml,yml}' "$workflows/lint.yml"

# --- CI template contract: lint-autofix.yml keeps PR code away from the App token. ---
"${SCRIPT_DIR}/test-formatters-autofix-template.sh" >/dev/null || {
  echo "validate-formatters-bundle: test-formatters-autofix-template.sh failed" >&2
  exit 1
}

echo "OK: formatter bundle smoke checks passed."
