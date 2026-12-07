#!/usr/bin/env bash
# install.sh tests — muse: the owned copies registered through a stub 'muse'
# CLI, the opt-in AGENTS.md link, project scope, mode rejections, --package and 'all'
# gating.
#
# Runs alone (bash scripts/tests/install/muse.sh) or from scripts/test-install-sync.sh.
# shellcheck source=scripts/tests/install/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

MUSE_PACKAGES=(ycc ycc-mcp ycc-rules)

# stub_muse <home> — a fake 'muse plugins ...' that logs calls and keeps an
# installed-id list, exported through YCC_MUSE_BIN.
stub_muse() {
    local home="$1"
    mkdir -p "${home}/bin"
    cat > "${home}/bin/muse" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${HOME}/muse-calls.log"
db="${HOME}/muse-installed.txt"; touch "${db}"
case "$1 $2" in
    "plugins list")
        python3 -c 'import json,sys; ids=[l.strip() for l in open(sys.argv[1]) if l.strip()]
print(json.dumps({"plugins": [{"record": {"id": i}} for i in ids]}))' "${db}" ;;
    "plugins install")
        name="$(basename "$3")"; grep -qx "${name}" "${db}" || echo "${name}" >> "${db}"; echo '{}' ;;
    "plugins approve") echo '{"decision": "approve"}' ;;
    "plugins remove") grep -vx "$3" "${db}" > "${db}.tmp" || true; mv "${db}.tmp" "${db}"; echo '{}' ;;
esac
SH
    chmod +x "${home}/bin/muse"
    export YCC_MUSE_BIN="${home}/bin/muse"
}

echo "== install.sh sync: muse (owned copies + muse plugins install) =="

home="$(new_home)"
stub_muse "${home}"
copies="${home}/.local/share/ycc/muse"
install_must_succeed "${home}" sync --target muse --intent base,mcp
for pkg in "${MUSE_PACKAGES[@]}"; do
    if [[ -d "${copies}/${pkg}" ]]; then
        ok "muse base places ${pkg} in ~/.local/share/ycc/muse"
    else
        ko "muse base places ${pkg} in ~/.local/share/ycc/muse" "${INSTALL_OUT}"
    fi
    assert_contains "$(cat "${home}/muse-calls.log")" "plugins install ${copies}/${pkg} --scope user --json" "muse base installs ${pkg} from its owned copy"
    assert_contains "$(cat "${home}/muse-calls.log")" "plugins approve ${pkg} --json" "muse base approves ${pkg}"
done
[[ -f "${copies}/ycc/.claude-plugin/plugin.json" && -f "${copies}/ycc-mcp/.muse-plugin/plugin.json" ]] \
    && ok "muse copies carry their manifest families" || ko "muse copies carry their manifest families" "${INSTALL_OUT}"
install_must_succeed "${home}" sync --target muse --intent skills,agents,mcp
assert_contains "${INSTALL_OUT}" "ycc is up to date" "muse skills/agents/mcp intents map to the idempotent base"

install_must_succeed "${home}" sync --target muse --intent rules
if [[ "$(readlink "${home}/.config/muse/AGENTS.md")" == "${REPO_ROOT}/ycc/settings/rules/AGENTS.md" ]]; then
    ok "muse rules links ~/.config/muse/AGENTS.md"
else
    ko "muse rules links ~/.config/muse/AGENTS.md" "${INSTALL_OUT}"
fi

install_must_succeed "${home}" sync --target muse --intent hooks,settings
assert_contains "${INSTALL_OUT}" "muse target ran no steps" "muse hooks/settings are no-ops"

echo "#mine" > "${copies}/ycc-mcp/notes.md"
install_must_succeed "${home}" remove --target muse --intent base,rules
assert_contains "${INSTALL_OUT}" "kept ycc-mcp" "muse remove keeps an edited copy"
assert_contains "$(cat "${home}/muse-calls.log")" "plugins remove ycc --json" "muse remove uninstalls ycc"
assert_not_contains "$(cat "${home}/muse-calls.log")" "plugins remove ycc-mcp" "muse remove leaves the edited plugin registered"
if [[ ! -e "${copies}/ycc" && -f "${copies}/ycc-mcp/notes.md" ]]; then
    ok "muse remove deletes only unedited ycc copies"
else
    ko "muse remove deletes only unedited ycc copies" "${INSTALL_OUT}"
fi
[[ ! -e "${home}/.config/muse/AGENTS.md" ]] && ok "muse remove unlinks AGENTS.md" || ko "muse remove unlinks AGENTS.md" "${INSTALL_OUT}"
unset YCC_MUSE_BIN

echo "== install.sh: muse base is ycc + ycc-rules; ycc-mcp is opt-in =="

home="$(new_home)"
stub_muse "${home}"
copies="${home}/.local/share/ycc/muse"
install_must_succeed "${home}" install --target muse
if [[ -d "${copies}/ycc" && -d "${copies}/ycc-rules" && ! -e "${copies}/ycc-mcp" ]]; then
    ok "muse base-only installs ycc and ycc-rules, not ycc-mcp"
else
    ko "muse base-only installs ycc and ycc-rules, not ycc-mcp" "${INSTALL_OUT}"
fi
install_must_succeed "${home}" install --target muse --all
rm -f "${home}/.config/ycc/install-optins.json"
: > "${home}/muse-calls.log"
install_must_succeed "${home}" install --target muse
assert_contains "${INSTALL_OUT}" "DEPRECATED: the muse base install no longer includes ycc-mcp" "muse base-only warns about the old default ycc-mcp"
assert_contains "$(cat "${home}/muse-calls.log")" "plugins remove ycc-mcp" "muse base-only unregisters the old default ycc-mcp"
if [[ ! -e "${copies}/ycc-mcp" && -d "${copies}/ycc" ]]; then ok "muse base-only retires the old default ycc-mcp"; else ko "muse base-only retires the old default ycc-mcp" "${INSTALL_OUT}"; fi
install_must_succeed "${home}" install --target muse --mcp
install_must_succeed "${home}" install --target muse
if [[ -d "${copies}/ycc-mcp" ]]; then ok "muse base-only keeps an opted-in ycc-mcp"; else ko "muse base-only keeps an opted-in ycc-mcp" "${INSTALL_OUT}"; fi
# A project base-only run never retires the user-scope opted-in copy.
install_must_succeed "${home}" install --target muse --project
assert_not_contains "${INSTALL_OUT}" "DEPRECATED" "muse --project base-only leaves the user ycc-mcp alone"
if [[ -d "${copies}/ycc-mcp" ]]; then ok "muse --project base-only keeps the user's opted-in ycc-mcp"; else ko "muse --project base-only keeps the user's opted-in ycc-mcp" "${INSTALL_OUT}"; fi
# Even when a --project --mcp run could not record its own opt-in, the user one protects the shared copy.
install_must_succeed "${home}" install --target muse --project --mcp
HOME="${home}" python3 "${REPO_ROOT}/scripts/install_optins.py" drop muse@project mcp
install_must_succeed "${home}" install --target muse --project
assert_not_contains "${INSTALL_OUT}" "DEPRECATED" "muse --project base-only honours the user opt-in when the project one is missing"
if [[ -d "${copies}/ycc-mcp" ]]; then ok "muse keeps the shared ycc-mcp under a user opt-in"; else ko "muse keeps the shared ycc-mcp under a user opt-in" "${INSTALL_OUT}"; fi
unset YCC_MUSE_BIN

echo "== install.sh: muse --package and a missing CLI =="

home="$(new_home)"
stub_muse "${home}"
install_must_succeed "${home}" install --target muse --package ycc
assert_contains "$(cat "${home}/muse-calls.log")" "plugins install ${home}/.local/share/ycc/muse/ycc --scope user" "muse --package ycc installs the skills, commands and agents plugin"
unset YCC_MUSE_BIN
home="$(new_home)"
stub_muse "${home}"
install_must_succeed "${home}" install --target muse --package ycc-mcp
assert_contains "$(cat "${home}/muse-calls.log")" "plugins install ${home}/.local/share/ycc/muse/ycc-mcp" "muse --package ycc-mcp installs that plugin"
assert_not_contains "$(cat "${home}/muse-calls.log")" "muse/ycc --scope" "muse --package installs only the named plugin"
unset YCC_MUSE_BIN
out="$(YCC_MUSE_BIN="" without_command muse run_install "${home}" sync --target muse --intent base)" && rc=0 || rc=$?
[[ ${rc} -ne 0 ]] && ok "muse base fails without the muse CLI" || ko "muse base fails without the muse CLI" "${out}"
assert_contains "${out}" "not on PATH" "muse names the missing CLI"

echo "== install.sh: muse rejections and dry-run =="

home="$(new_home)"
stub_muse "${home}"
install_must_succeed "${home}" sync --target muse --intent base --project
assert_contains "$(cat "${home}/muse-calls.log")" "--scope project --json" "muse --project installs at Muse's project scope"
out="$(run_install "${home}" sync --target muse --intent rules --project)" && rc=0 || rc=$?
[[ ${rc} -ne 0 ]] && ok "muse rejects --project for rules" || ko "muse rejects --project for rules" "${out}"
assert_contains "${out}" "--project is not supported by step 'rules' for target 'muse'" "muse --project names the rules step"
# remove --project takes back only a project-scope install (YAN-3155).
home="$(new_home)"
stub_muse "${home}"
install_must_succeed "${home}" install --target muse
: > "${home}/muse-calls.log"
install_must_succeed "${home}" remove --target muse --intent base --project
assert_not_contains "$(cat "${home}/muse-calls.log")" "plugins remove" "muse remove --project leaves a user-scope install registered"
if [[ -d "${home}/.local/share/ycc/muse/ycc" && -d "${home}/.local/share/ycc/muse/ycc-rules" ]]; then ok "muse remove --project keeps the user-scope owned copies"; else ko "muse remove --project keeps the user-scope owned copies" "${INSTALL_OUT}"; fi
install_must_succeed "${home}" remove --target muse --intent base
assert_contains "$(cat "${home}/muse-calls.log")" "plugins remove ycc --json" "muse remove (user scope) still removes the user install"
home="$(new_home)"
stub_muse "${home}"
install_must_succeed "${home}" install --target muse --project
install_must_succeed "${home}" remove --target muse --intent base --project
assert_contains "$(cat "${home}/muse-calls.log")" "plugins remove ycc --json" "muse remove --project removes a project-scope install"
if [[ ! -e "${home}/.local/share/ycc/muse/ycc" ]]; then ok "muse remove --project deletes the project install's owned copy"; else ko "muse remove --project deletes the project install's owned copy" "${INSTALL_OUT}"; fi
unset YCC_MUSE_BIN
out="$(run_install "${home}" sync --target muse --intent base --mode repo)" && rc=0 || rc=$?
[[ ${rc} -ne 0 ]] && ok "muse rejects --mode repo" || ko "muse rejects --mode repo" "${out}"
home="$(new_home)"
YCC_MUSE_BIN="" without_command muse install_must_succeed "${home}" sync --target muse --intent base,rules --dry-run
assert_contains "${INSTALL_OUT}" "[dry-run] would copy" "muse dry-run previews the copies"
assert_contains "${INSTALL_OUT}" "[dry-run] would run: muse plugins install" "muse dry-run previews the muse calls"
[[ ! -e "${home}/.local/share/ycc" && ! -e "${home}/.config/muse" ]] && ok "muse dry-run writes nothing" || ko "muse dry-run writes nothing" "${INSTALL_OUT}"

echo "== install.sh: --target all gates muse =="

home="$(new_home)"
YCC_MUSE_BIN="" without_command muse install_must_succeed "${home}" sync --target all --intent rules --dry-run
assert_contains "${INSTALL_OUT}" "skipping muse" "all skips muse without the muse CLI"
stub_muse "${home}"
PATH="${home}/bin:${PATH}" install_must_succeed "${home}" sync --target all --intent rules --dry-run
assert_contains "${INSTALL_OUT}" "would link ${home}/.config/muse/AGENTS.md" "all includes muse once muse is on PATH"
unset YCC_MUSE_BIN

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then install_tests_finish; fi
