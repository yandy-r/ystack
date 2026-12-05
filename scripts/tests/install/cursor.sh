#!/usr/bin/env bash
# install.sh tests — cursor: native marketplace base step (stub 'agent' CLI),
# /plugins hint, and the global-only settings step.
#
# Runs alone (bash scripts/tests/install/cursor.sh) or from scripts/test-install-sync.sh.
# shellcheck source=scripts/tests/install/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CURSOR_URL="https://github.com/yandy-r/ystack"

# cursor_legacy_dirs_absent <home> — true when no file-copy carrier exists.
cursor_legacy_dirs_absent() {
    local d
    for d in skills agents rules commands hooks; do
        [[ ! -e "$1/.cursor/${d}" ]] || return 1
    done
    [[ ! -e "$1/.cursor/hooks.json" && ! -e "$1/.cursor/mcp.json" ]]
}

echo "== install.sh sync: cursor settings =="

home="$(new_home)"
install_must_succeed "${home}" sync --target cursor --intent settings
out="${INSTALL_OUT}"
assert_contains "${out}" "settings have no project scope" "cursor default settings explains the project-scope skip"
assert_contains "${out}" "carries permissions only" "cursor default settings prints the scope note"
assert_contains "${out}" "Pass --global to" "cursor default settings names the global recovery flag"
if [[ ! -e "${home}/.cursor/cli-config.json" && ! -e "${home}/.config/ycc/managed-config-state.json" ]]; then
    ok "cursor default settings writes nothing"
else
    ko "cursor default settings writes nothing" "${out}"
fi
assert_not_contains "$(cat "${home}/claude-calls.log" 2>/dev/null)" "agent plugin" "cursor settings-only runs no agent CLI"

install_must_succeed "${home}" sync --target cursor --intent settings --global
assert_contains "$(cat "${home}/.cursor/cli-config.json")" '"claude-fable-5-1"' "cursor CLI model applied with --global"

out="$(run_install "${home}" sync --target cursor --intent settings --project)" && rc=0 || rc=$?
if [[ ${rc} -ne 0 ]]; then ok "cursor explicit --project settings is rejected"; else ko "cursor explicit --project settings is rejected" "${out}"; fi
assert_contains "${out}" "--project is not supported by step 'settings' for target 'cursor'" "cursor --project settings reports the unsupported step"
assert_contains "${out}" "carries permissions only" "cursor --project settings prints the scope note"
before="$(cat "${home}/.cursor/cli-config.json")"
install_must_succeed "${home}" remove --target cursor --intent settings
assert_contains "${INSTALL_OUT}" "settings have no project scope" "cursor default remove explains the project-scope skip"
assert_contains "$(cat "${home}/.cursor/cli-config.json")" "${before}" "cursor default remove keeps the global settings"
install_must_succeed "${home}" remove --target cursor --intent settings --global
assert_not_contains "$(cat "${home}/.cursor/cli-config.json" 2>/dev/null)" '"claude-fable-5-1"' "cursor --global remove drops managed settings"

home="$(new_home)"
cat > "${home}/.cursor/cli-config.json" <<'JSON'
{ "privacyMode": 1, "permissions": { "allow": ["Shell(ls)"], "deny": [] } }
JSON
install_must_succeed "${home}" sync --target cursor --intent settings --global
install_must_succeed "${home}" remove --target cursor --intent settings --global
merged="$(cat "${home}/.cursor/cli-config.json")"
assert_contains "${merged}" '"privacyMode": 1' "cursor remove keeps unmanaged keys"
assert_contains "${merged}" '"Shell(ls)"' "cursor remove keeps user permission entries"
assert_not_contains "${merged}" '"modelId"' "cursor remove drops managed model"

echo
echo "== install.sh install: cursor native marketplace =="

home="$(new_home)"
install_must_succeed "${home}" install --target cursor
out="${INSTALL_OUT}"
log="$(cat "${home}/claude-calls.log" 2>/dev/null)"
assert_contains "${log}" "agent plugin marketplace add ${CURSOR_URL}" "cursor install registers the GitHub marketplace"
assert_contains "${out}" "Cursor rejects filesystem marketplaces" "cursor local mode notes it registers the published catalog"
assert_contains "${out}" "open /plugins" "cursor install prints the /plugins hint"
assert_contains "${out}" "select: ycc" "cursor install hint names the ycc package"
assert_not_contains "${out}" "ycc-mcp" "cursor base hint names only the requested packages"
if cursor_legacy_dirs_absent "${home}"; then ok "cursor install writes no file-copy carriers"; else ko "cursor install writes no file-copy carriers" "$(find "${home}/.cursor" -mindepth 1 -maxdepth 1)"; fi

# Already registered: the add is skipped.
home="$(new_home)"
AGENT_STUB_MARKETPLACES='[{"name":"ycc","source":"https://github.com/yandy-r/ystack"}]' \
    install_must_succeed "${home}" install --target cursor
log="$(cat "${home}/claude-calls.log" 2>/dev/null)"
assert_not_contains "${log}" "agent plugin marketplace add" "cursor install skips an already-registered marketplace"
assert_contains "${INSTALL_OUT}" "already registered" "cursor install says the marketplace is registered"

# Intents name their native packages; every content intent maps to the one base step.
home="$(new_home)"
install_must_succeed "${home}" sync --target cursor --intent skills,rules,mcp,hooks
out="${INSTALL_OUT}"
assert_contains "${out}" "select: ycc ycc-rules ycc-mcp ycc-hooks" "cursor intents name ycc, ycc-rules, ycc-mcp and ycc-hooks"
count="$(grep -c "agent plugin marketplace add" "${home}/claude-calls.log")"
if [[ "${count}" == "1" ]]; then ok "cursor intents run one marketplace step"; else ko "cursor intents run one marketplace step" "${count}"; fi
if cursor_legacy_dirs_absent "${home}"; then ok "cursor intents write no file-copy carriers"; else ko "cursor intents write no file-copy carriers"; fi

home="$(new_home)"
install_must_succeed "${home}" install --target cursor --package ycc-hooks
assert_contains "${INSTALL_OUT}" "select: ycc-hooks" "cursor --package names that package in the hint"
assert_contains "$(cat "${home}/claude-calls.log")" "agent plugin marketplace add ${CURSOR_URL}" "cursor --package registers the marketplace"

home="$(new_home)"
install_must_succeed "${home}" install --target cursor --mode repo
assert_contains "$(cat "${home}/claude-calls.log")" "agent plugin marketplace add ${CURSOR_URL}" "cursor --mode repo registers the GitHub marketplace"
assert_not_contains "${INSTALL_OUT}" "Cursor rejects filesystem marketplaces" "cursor --mode repo needs no local-mode note"

home="$(new_home)"
install_must_succeed "${home}" install --target cursor --dry-run
assert_contains "${INSTALL_OUT}" "[dry-run] would run: agent plugin marketplace add ${CURSOR_URL}" "cursor dry-run prints the planned command"
assert_not_contains "$(cat "${home}/claude-calls.log" 2>/dev/null)" "agent plugin marketplace add" "cursor dry-run runs no agent CLI mutation"

echo
echo "== install.sh install: cursor without the agent CLI =="

home="$(new_home)"
# Hide 'agent': the stub dir minus agent, then PATH minus any dir holding an agent binary.
filtered_stub="${SANDBOX_ROOT}/stub-no-agent"
mkdir -p "${filtered_stub}"
for f in "${STUB_BIN}"/*; do [[ "$(basename "${f}")" == agent ]] || ln -sf "${f}" "${filtered_stub}/"; done
system_path=""
IFS=':' read -r -a path_parts <<< "${PATH}"
for part in "${path_parts[@]}"; do
    [[ -x "${part}/agent" ]] && continue
    system_path+="${system_path:+:}${part}"
done
out="$(
    cd "${home}/project" && HOME="${home}" PATH="${filtered_stub}:${system_path}" \
        CLAUDE_STUB_LOG="${home}/claude-calls.log" YCC_INSTALL_SKIP_BUILD=1 \
        YCC_MANAGED_CONFIG_STATE="${home}/.config/ycc/managed-config-state.json" \
        bash "${INSTALL}" install --target cursor 2>&1
)" && rc=0 || rc=$?
if [[ ${rc} -eq 0 ]]; then ok "cursor install without the agent CLI succeeds"; else ko "cursor install without the agent CLI succeeds" "${out}"; fi
assert_contains "${out}" "Cursor 'agent' CLI not found" "cursor install warns when the agent CLI is missing"
assert_contains "${out}" "in the Cursor IDE open /plugins" "missing agent CLI warning gives the IDE steps"
assert_contains "${out}" "${CURSOR_URL}" "missing agent CLI warning names the marketplace URL"

echo
echo "== install.sh: cursor leaves existing ~/.cursor files alone =="

# cursor_snapshot <home> — names, bytes, modes and link text of every entry.
cursor_snapshot() {
    python3 - "$1" <<'PY'
import hashlib, os, sys
from pathlib import Path
root = Path(sys.argv[1])
items = []
for path in sorted(root.rglob('*')):
    if path.name == 'claude-calls.log':
        continue
    kind = 'link' if path.is_symlink() else 'dir' if path.is_dir() else 'file'
    content = os.readlink(path).encode() if kind == 'link' else path.read_bytes() if kind == 'file' else b''
    items.append((str(path.relative_to(root)), kind, path.lstat().st_mode, hashlib.sha256(content).hexdigest()))
print(repr(items))
PY
}

# Pre-native file copies, rules links, MCP servers and user files are never
# touched: the native install changes nothing under ~/.cursor.
home="$(new_home)"
mkdir -p "${home}/.cursor/skills" "${home}/.cursor/commands"
cp -R "${REPO_ROOT}/packages/cursor/ycc/skills/plan" "${home}/.cursor/skills/"
mkdir -p "${home}/.cursor/skills/my-own-skill"
ln -s "${REPO_ROOT}/ycc/settings/rules/CLAUDE.md" "${home}/.cursor/CLAUDE.md"
echo mine > "${home}/.cursor/AGENTS.md"
echo '{"mcpServers":{"mine":{"command":"my-server"}}}' > "${home}/.cursor/mcp.json"
printf 'Run the skill in ~/.agents/skills/plan/SKILL.md\n' > "${home}/.cursor/commands/plan.md"
before="$(cursor_snapshot "${home}")"
install_must_succeed "${home}" install --target cursor
if [[ "$(cursor_snapshot "${home}")" == "${before}" ]]; then ok "cursor install leaves existing ~/.cursor files untouched"; else ko "cursor install leaves existing ~/.cursor files untouched" "${INSTALL_OUT}"; fi
assert_contains "${INSTALL_OUT}" "select: ycc" "cursor install still prints the /plugins hint"
assert_not_contains "${INSTALL_OUT}" "legacy" "cursor install runs no legacy cleanup"

echo
echo "== install.sh remove: cursor =="

home="$(new_home)"
AGENT_STUB_MARKETPLACES='[{"name":"ycc","source":"https://github.com/yandy-r/ystack"}]' \
    install_must_succeed "${home}" remove --target cursor --intent base
assert_contains "$(cat "${home}/claude-calls.log")" "agent plugin marketplace remove ycc" "cursor remove drops the registered marketplace"

# A content intent on remove never drops the marketplace (that would uninstall every package).
home="$(new_home)"
AGENT_STUB_MARKETPLACES='[{"name":"ycc","source":"https://github.com/yandy-r/ystack"}]' \
    install_must_succeed "${home}" remove --target cursor --intent hooks,mcp
assert_not_contains "$(cat "${home}/claude-calls.log" 2>/dev/null)" "agent plugin marketplace remove" "cursor remove --intent hooks,mcp keeps the marketplace"
assert_contains "${INSTALL_OUT}" "uninstall ycc-hooks ycc-mcp from Cursor's /plugins" "cursor remove --intent hooks,mcp names the packages to uninstall in /plugins"
assert_not_contains "${INSTALL_OUT}" "ran no steps" "cursor remove --intent hooks reports the notice as its action"

home="$(new_home)"
install_must_succeed "${home}" remove --target cursor --intent base
assert_not_contains "$(cat "${home}/claude-calls.log" 2>/dev/null)" "agent plugin marketplace remove" "cursor remove skips an unregistered marketplace"

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then install_tests_finish; fi
