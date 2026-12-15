#!/usr/bin/env bash
# install.sh tests — core: argument parsing, intents, --only, scope, remove validation, cli/completion, contract and completion drift.
#
# Runs alone (bash scripts/tests/install/core.sh) or from scripts/test-install-sync.sh.
# shellcheck source=scripts/tests/install/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

echo "== install.sh: command is required =="

home="$(new_home)"
out="$(run_install "${home}" --target claude --only rules)"
assert_contains "${out}" "missing or unknown command '--target'" "bare --target rejected"
assert_contains "${out}" "install --target claude --only rules" "bare --target suggests install"
assert_not_contains "${out}" "link rules" "bare --target runs nothing"

home="$(new_home)"
out="$(run_install "${home}")"
assert_contains "${out}" "Usage:" "no command prints usage"

home="$(new_home)"
out="$(run_install "${home}" bogus --target claude)"
assert_contains "${out}" "missing or unknown command 'bogus'" "unknown command rejected"

home="$(new_home)"
out="$(run_install "${home}" install --target claude --intent settings)"
assert_contains "${out}" "--intent requires the 'sync' or 'remove' subcommand" "install rejects --intent"

echo
echo "== install.sh sync: argument validation =="

home="$(new_home)"
out="$(run_install "${home}" sync --target claude)"
assert_contains "${out}" "sync requires --intent" "sync without --intent fails"

home="$(new_home)"
out="$(run_install "${home}" sync --target claude --intent settings,bogus)"
assert_contains "${out}" "unknown intent 'bogus'" "unknown intent rejected"

home="$(new_home)"
out="$(run_install "${home}" sync --target claude --intent "settings,,mcp")"
assert_contains "${out}" "--intent contains an empty value" "empty intent token rejected"

home="$(new_home)"
out="$(run_install "${home}" sync --target claude --intent settings --only settings)"
assert_contains "${out}" "cannot be combined with --only" "sync rejects --only"

home="$(new_home)"
out="$(run_install "${home}" sync --target claude --intent settings --mcp)"
assert_contains "${out}" "cannot be combined with --only" "sync rejects additive flags"
out="$(run_install "${home}" sync --target claude --intent hooks --hooks)"
assert_contains "${out}" "--hooks is install's step flag; sync takes --intent hooks" "sync rejects the install-only --hooks flag"
out="$(run_install "${home}" remove --hooks WorktreeCreate --target claude --intent hooks)"
assert_contains "${out}" "--hooks is install's step flag; remove takes --intent hooks" "remove rejects --hooks <events>"

home="$(new_home)"
out="$(run_install "${home}" install --target claude --intent settings)"
assert_contains "${out}" "--intent requires the 'sync' or 'remove' subcommand" "--intent rejected by install"

home="$(new_home)"
out="$(run_install "${home}" sync --intent settings)"
assert_contains "${out}" "Missing required --target" "sync still requires --target"

echo
echo "== install.sh: multiple targets =="

home="$(new_home)"
install_must_succeed "${home}" sync --target codex,claude,opencode --intent mcp
out="${INSTALL_OUT}"
assert_contains "${out}" "Codex sync complete" "multi-target runs codex"
assert_contains "${out}" "Claude sync complete" "multi-target runs claude"
assert_contains "${out}" "opencode sync complete" "multi-target runs opencode"
assert_not_contains "${out}" "Cursor sync complete" "multi-target skips unlisted cursor"
calls="$(cat "${home}/claude-calls.log" 2>/dev/null)"
assert_contains "${calls}" "plugin install ycc-mcp@ycc --scope project" "multi-target installs claude ycc-mcp@ycc at project scope"
assert_contains "${calls}" "codex plugin add ycc-mcp@ycc" "multi-target installs codex ycc-mcp@ycc"
assert_contains "$(cat "${home}/.config/opencode/opencode.json")" "ycc-opencode" "multi-target mcp registers the opencode package"
if [[ ! -e "${home}/project/opencode.json" ]]; then ok "opencode mcp writes no project opencode.json"; else ko "opencode mcp writes no project opencode.json"; fi
for f in .mcp.json .cursor/mcp.json .codex/config.toml; do
    if [[ ! -e "${home}/project/${f}" ]]; then ok "no legacy MCP merge: ${f}"; else ko "no legacy MCP merge: ${f}"; fi
done

home="$(new_home)"
install_must_succeed "${home}" sync --target claude,claude --intent mcp
out="${INSTALL_OUT}"
count="$(grep -c "Claude sync complete" <<< "${out}")"
if [[ "${count}" == "1" ]]; then ok "duplicate targets run once"; else ko "duplicate targets run once" "ran ${count} times"; fi

home="$(new_home)"
out="$(run_install "${home}" sync --target claude,bogus --intent mcp)"
assert_contains "${out}" "Unknown target: bogus" "unknown target in list rejected"
assert_not_contains "${out}" "Claude sync complete" "unknown target fails before any target runs"

home="$(new_home)"
out="$(run_install "${home}" sync --target "claude,,codex" --intent mcp)"
assert_contains "${out}" "--target contains an empty value" "empty target token rejected"

home="$(new_home)"
out="$(run_install "${home}" sync --target all,claude --intent mcp)"
assert_contains "${out}" "'all' cannot be combined" "all must stand alone"

home="$(new_home)"
out="$(run_install "${home}" sync --target claude,agents --intent skills --mode repo)"
assert_contains "${out}" "--mode repo is not supported by the agents target" "repo mode rejects listed agents"
assert_not_contains "${out}" "Claude sync complete" "repo-mode rejection happens before any target runs"

home="$(new_home)"
out="$(run_install "${home}" install --target claude,codex --only hooks)"
assert_contains "${out}" "--only step 'hooks' is not valid for target 'codex'" "install --only validated across all targets"
assert_not_contains "${out}" "Claude sync complete" "--only rejection happens before any target runs"

echo
echo "== install.sh sync: no implicit base =="

home="$(new_home)"
install_must_succeed "${home}" sync --target claude --intent settings
out="${INSTALL_OUT}"
assert_not_contains "${out}" "register repo checkout as local marketplace" "sync --intent settings does not run base"

home="$(new_home)"
install_must_succeed "${home}" sync --target cursor --intent plugins
out="${INSTALL_OUT}"
assert_contains "${out}" "intent 'plugins' is not supported by target 'cursor'" "unsupported intent reported"
assert_not_contains "$(cat "${home}/claude-calls.log" 2>/dev/null)" "agent plugin" "unsupported-only intent does not fall back to base"

home="$(new_home)"
install_must_succeed "${home}" sync --target codex --intent hooks
out="${INSTALL_OUT}"
assert_contains "${out}" "intent 'hooks' is not supported by target 'codex'" "codex hooks is a no-op"

echo
echo "== install.sh install (step flags) =="

home="$(new_home)"
install_must_succeed "${home}" install --target claude --only rules
out="${INSTALL_OUT}"
assert_contains "${out}" "link rules" "install --only rules runs"
assert_not_contains "${out}" "register repo checkout" "install --only stays exclusive"

home="$(new_home)"
out="$(run_install "${home}" install --target claude --only bogus)"
assert_contains "${out}" "is not valid for target" "install --only validates steps"

echo
echo "== install.sh: --project / --global MCP scope =="

home="$(new_home)"
out="$(run_install "${home}" install --target claude --project --global)"
assert_contains "${out}" "mutually exclusive" "--project and --global rejected together"

home="$(new_home)"
install_must_succeed "${home}" install --target claude --only settings,mcp --project
out="${INSTALL_OUT}"
assert_contains "${out}" "Claude install complete" "--project allows claude settings and mcp together"
assert_contains "$(cat "${home}/project/.claude/settings.json")" '"claude-fable-5-1"' "--project writes claude project settings"
assert_contains "$(cat "${home}/claude-calls.log" 2>/dev/null)" "plugin install ycc-mcp@ycc --scope project" "--project installs ycc-mcp@ycc at project scope"

home="$(new_home)"
out="$(run_install "${home}" install --target claude --only rules,mcp --project)"
assert_contains "${out}" "--project is not supported by step 'rules'" "--project rejects non-project steps"
assert_not_contains "${out}" "Claude sync complete" "--project rejection happens before any target runs"

home="$(new_home)"
out="$(run_install "${home}" install --target codex --only mcp --project)"
assert_contains "${out}" "--project is not supported by step 'mcp' for target 'codex'" "codex mcp has no project scope"

home="$(new_home)"
out="$(run_install "${home}" install --target claude --package ycc --project)"
assert_contains "${out}" "--project is not supported by step 'base' for target 'claude'" "package project scope is rejected before global-only settings run"
assert_not_contains "${out}" "Claude install complete" "package --project rejection happens before any target runs"

home="$(new_home)"
install_must_succeed "${home}" install --target claude --only mcp --global
assert_contains "$(cat "${home}/claude-calls.log" 2>/dev/null)" "plugin install ycc-mcp@ycc --scope user" "--global installs ycc-mcp@ycc at user scope"
if [[ ! -e "${home}/.claude.json" && ! -e "${home}/project/.mcp.json" ]]; then
    ok "--global writes no legacy MCP merge"
else
    ko "--global writes no legacy MCP merge"
fi

echo
echo "== install.sh remove =="

home="$(new_home)"
out="$(run_install "${home}" remove --target claude)"
assert_contains "${out}" "remove requires --only <steps> or --intent <intents>" "remove requires a selection"

home="$(new_home)"
out="$(run_install "${home}" remove --target claude --mcp)"
assert_contains "${out}" "remove does not accept --settings" "remove rejects additive flags"

home="$(new_home)"
out="$(run_install "${home}" remove --target claude --only mcp --mode repo)"
assert_contains "${out}" "remove does not accept --mode" "remove rejects --mode"

home="$(new_home)"
out="$(run_install "${home}" remove --target claude --only rules --project)"
assert_contains "${out}" "--project is not supported by step 'rules'" "remove keeps the --project guard"

home="$(new_home)"
out="$(run_install "${home}" remove --target agents --only mcp)"
assert_contains "${out}" "--only step 'mcp' is not valid for target 'agents'" "agents has no mcp step"

echo
echo "== install.sh: project settings scope and HOME guard =="

scope_contract="$(bash -c 'REPO_ROOT="$1"; INSTALL="$2"; '"$(declare -f source_install_libs)"'
    source_install_libs
    for target in claude codex opencode cursor omp; do
        printf "%s settings supports=%s scope=%s\n" "${target}" \
            "$(step_supports_project "${target}" settings && echo yes || echo no)" \
            "$(step_scope "${target}" settings)"
    done' _ "${REPO_ROOT}" "${INSTALL}")"
assert_contains "${scope_contract}" "claude settings supports=yes scope=project" "step_supports_project defaults claude settings to project"
assert_contains "${scope_contract}" "codex settings supports=yes scope=project" "step_supports_project defaults codex settings to project"
assert_contains "${scope_contract}" "opencode settings supports=yes scope=project" "step_supports_project defaults opencode settings to project"
assert_contains "${scope_contract}" "cursor settings supports=no scope=global" "step_supports_project leaves cursor settings global-only"
assert_contains "${scope_contract}" "omp settings supports=no scope=global" "step_supports_project leaves omp settings global-only"

# A default-scope settings run inside this checkout writes project files here;
# .gitignore must cover each one so it is never committed (YAN-1731).
project_settings="$(cd "${REPO_ROOT}" && bash -c 'REPO_ROOT="$1"; INSTALL="$2"; '"$(declare -f source_install_libs)"'
    source_install_libs
    SCOPE=""
    claude_settings_file
    codex_config_file' _ "${REPO_ROOT}" "${INSTALL}")"
repo_top="$(git -C "${REPO_ROOT}" rev-parse --show-toplevel)"
while IFS= read -r dest; do
    rel="${dest#"${repo_top}"/}"
    if [[ "${rel}" != "${dest}" ]] && git -C "${REPO_ROOT}" check-ignore -q --no-index -- "${rel}"; then
        ok ".gitignore covers project settings file ${rel}"
    else
        ko ".gitignore covers project settings file ${rel}" "dest=${dest}"
    fi
done <<< "${project_settings}"

home="$(new_home)"
out="$(run_install "${home}" sync --target cursor --intent settings --project)"
assert_contains "${out}" "target 'cursor' has no project-scope steps" "project preflight says a target has no project-scope steps"

# The rejection names the failing target's own project-scope steps, read from
# step_allows_project, so it cannot drift from the check (YAN-3159).
home="$(new_home)"
out="$(run_install "${home}" install --target muse --only rules --project --dry-run)"
assert_contains "${out}" "project scope for 'muse' supports: base, mcp" "project preflight lists muse project-scope steps"
home="$(new_home)"
out="$(run_install "${home}" install --target omp --only rules --project --dry-run)"
assert_contains "${out}" "project scope for 'omp' supports: base, dedupe, mcp" "project preflight lists omp project-scope steps"

home="$(new_home)"
install_must_succeed "${home}" sync --target all --intent settings
out="${INSTALL_OUT}"
for f in .claude/settings.json .codex/config.toml opencode.json; do
    if [[ -f "${home}/project/${f}" ]]; then ok "default settings written: ${f}"; else ko "default settings written: ${f}" "${out}"; fi
done
assert_contains "${out}" "cursor: settings have no project scope" "all-target default settings skips cursor with a notice"
assert_contains "${out}" "omp: settings have no project scope" "all-target default settings skips omp with a notice"
assert_not_contains "${out}" "agents: settings" "all-target default settings prints no notice for agents (no settings step)"
for f in .claude/settings.json .codex/config.toml .config/opencode/opencode.json .cursor/cli-config.json; do
    if [[ ! -e "${home}/${f}" ]]; then ok "default settings leaves global ${f} alone"; else ko "default settings leaves global ${f} alone"; fi
done

for target in claude codex opencode; do
    home="$(new_home)"
    install_must_succeed_in "${home}" "${home}" sync --target "${target}" --intent settings
    out="${INSTALL_OUT}"
    assert_contains "${out}" "${target}: settings default to project scope" "${target} default settings skips at HOME"
    assert_contains "${out}" "\$HOME" "${target} HOME skip names \$HOME"
    assert_contains "${out}" "cd into a project, or pass --global" "${target} HOME skip names the recovery"
    if [[ ! -e "${home}/.config/ycc/managed-config-state.json" ]]; then
        ok "${target} HOME default skip writes no managed state"
    else
        ko "${target} HOME default skip writes no managed state" "${out}"
    fi
    out="$(run_install_in "${home}" "${home}" sync --target "${target}" --intent settings --project)"
    assert_contains "${out}" "--project at \$HOME" "${target} explicit --project rejects HOME"
done

home="$(new_home)"
git -C "${home}/project" init -q
mkdir -p "${home}/project/nested/deeper"
install_must_succeed_in "${home}" "${home}/project/nested/deeper" sync --target claude --intent settings
if [[ -f "${home}/project/.claude/settings.json" && ! -e "${home}/project/nested/deeper/.claude" ]]; then
    ok "project settings resolve the git toplevel from a subdirectory"
else
    ko "project settings resolve the git toplevel from a subdirectory" "${INSTALL_OUT}"
fi

# claude opts in to its plugins-project group at an explicit --project
# (YAN-1730; claude.sh covers it); codex and opencode still reject.
home="$(new_home)"
install_must_succeed "${home}" sync --target claude --intent settings,plugins --project
assert_contains "${INSTALL_OUT}" "settings-project, plugins-project" "claude --project merges the opt-in plugins-project group"
for target in codex opencode; do
    home="$(new_home)"
    out="$(run_install "${home}" sync --target "${target}" --intent settings,plugins --project)"
    assert_contains "${out}" "--project cannot carry the plugins group for target '${target}' (global-only)" "${target} --project rejects an explicitly requested global-only plugins group"
    if [[ ! -e "${home}/.config/ycc/managed-config-state.json" ]]; then
        ok "${target} global-only group rejection writes no state"
    else
        ko "${target} global-only group rejection writes no state" "${out}"
    fi
done

home="$(new_home)"
install_must_succeed "${home}" sync --target claude --intent settings
assert_not_contains "${INSTALL_OUT}" "still holds ycc-managed keys from earlier syncs" "fresh default settings prints no legacy hint"
install_must_succeed "${home}" sync --target claude --intent settings --global
install_must_succeed "${home}" sync --target claude --intent settings
assert_contains "${INSTALL_OUT}" "still holds ycc-managed keys from earlier syncs" "default settings warns about earlier global ycc state"

home="$(new_home)"
install_must_succeed "${home}" sync --target all --intent mcp --global
install_must_succeed "${home}" remove --target all --intent mcp --global
assert_contains "${INSTALL_OUT}" "@yandy-r/ycc-opencode MCP servers off" "global remove --intent mcp turns the opencode MCP servers off"
assert_contains "$(cat "${home}/.config/opencode/opencode.json")" "ycc-opencode" "global remove --intent mcp keeps the opencode package entry"
for f in .claude.json .cursor/mcp.json .codex/config.toml; do
    if [[ ! -e "${home}/${f}" ]]; then ok "no legacy MCP merge at ${f}"; else ko "no legacy MCP merge at ${f}"; fi
done

echo
echo "== install.sh cli / completion =="

home="$(new_home)"
bin="${home}/.local/bin"
PATH="${bin}:${PATH}" install_must_succeed "${home}" cli
out="${INSTALL_OUT}"
if [[ "$(readlink "${bin}/ycc")" == "${INSTALL}" ]]; then ok "cli links ycc into ~/.local/bin"; else ko "cli links ycc into ~/.local/bin" "${out}"; fi
PATH="${bin}:${PATH}" install_must_succeed "${home}" cli
out="${INSTALL_OUT}"
assert_contains "${out}" "link up-to-date" "cli rerun is a no-op"

# The regression: a linked command run outside the repo must find its helpers
# and write project MCP into the caller's directory.
out="$(cd "${home}/project" && HOME="${home}" YCC_MANAGED_CONFIG_STATE="${home}/state.json" "${bin}/ycc" sync --target opencode --intent settings 2>&1)"
assert_contains "$(cat "${home}/project/opencode.json" 2>/dev/null)" '"model"' "linked ycc merges project settings from outside the repo"

home="$(new_home)"
mkdir -p "${home}/mybin" && echo "mine" > "${home}/mybin/ycc"
out="$(run_install "${home}" cli --dir "${home}/mybin")"
assert_contains "${out}" "refusing to replace existing" "cli refuses foreign file without --force"
install_must_succeed "${home}" cli --dir "${home}/mybin" --force
if [[ "$(readlink "${home}/mybin/ycc")" == "${INSTALL}" ]]; then ok "cli --dir --force replaces"; else ko "cli --dir --force replaces"; fi

home="$(new_home)"
install_must_succeed "${home}" cli --dir "${home}/offpath"
out="${INSTALL_OUT}"
assert_contains "${out}" "is not on PATH" "cli warns when dir is off PATH"

home="$(new_home)"
for sh in bash zsh fish; do
    install_must_succeed "${home}" completion --shell "${sh}"
    out="${INSTALL_OUT}"
    assert_contains "${out}" "ycc" "completion prints ${sh} script"
done
out="$(run_install "${home}" completion --shell tcsh)"
assert_contains "${out}" "unsupported shell 'tcsh'" "completion rejects unknown shell"

home="$(new_home)"
install_must_succeed "${home}" completion --shell bash --install
install_must_succeed "${home}" completion --shell zsh --install
install_must_succeed "${home}" completion --shell fish --install
for f in .local/share/bash-completion/completions/ycc .local/share/zsh/site-functions/_ycc .config/fish/completions/ycc.fish; do
    if [[ -L "${home}/${f}" ]]; then ok "completion installed: ${f}"; else ko "completion installed: ${f}"; fi
done
rm "${home}/.local/share/zsh/site-functions/_ycc" && echo "mine" > "${home}/.local/share/zsh/site-functions/_ycc"
out="$(run_install "${home}" completion --shell zsh --install)"
assert_contains "${out}" "refusing to replace existing" "completion --install refuses real file without --force"
install_must_succeed "${home}" completion --shell zsh --install --force
if [[ -L "${home}/.local/share/zsh/site-functions/_ycc" ]]; then ok "completion --install --force replaces"; else ko "completion --install --force replaces"; fi

if bash -n "${REPO_ROOT}/scripts/completions/ycc.bash"; then ok "bash completion parses"; else ko "bash completion parses"; fi
if ! command -v zsh >/dev/null || zsh -n "${REPO_ROOT}/scripts/completions/_ycc"; then ok "zsh completion parses"; else ko "zsh completion parses"; fi
if ! command -v fish >/dev/null || fish -n "${REPO_ROOT}/scripts/completions/ycc.fish"; then ok "fish completion parses"; else ko "fish completion parses"; fi
out="$(bash -c 'source "$1"; COMP_WORDS=(ycc sync --target claude,co); COMP_CWORD=3; _ycc; echo "${COMPREPLY[*]}"' _ "${REPO_ROOT}/scripts/completions/ycc.bash")"
assert_contains "${out}" "claude,codex" "bash completion completes comma lists"
# bash completion behaviour: omp is a --target value, migrate is no longer a
# command, and --dry-run is offered for install, sync and remove.
complete_bash() {
    bash -c 'source "$1"; shift; COMP_WORDS=("$@"); COMP_CWORD=$(($# - 1)); _ycc; echo "${COMPREPLY[*]}"' \
        _ "${REPO_ROOT}/scripts/completions/ycc.bash" "$@"
}
assert_contains " $(complete_bash ycc install --target o) " " omp " "bash completion offers --target omp"
assert_not_contains " $(complete_bash ycc m) " " migrate " "bash completion offers no migrate command"
home="$(new_home)"
out="$(run_install "${home}" migrate)" && rc=0 || rc=$?
assert_contains "rc=${rc}" "rc=1" "install.sh migrate exits 1"
assert_contains "${out}" "missing or unknown command 'migrate'" "install.sh migrate is an unknown command (YAN-3447)"
for sub in install sync remove; do
    assert_contains " $(complete_bash ycc "${sub}" --dry) " " --dry-run " "bash completion offers ${sub} --dry-run"
done
for f in _ycc ycc.bash ycc.fish; do
    assert_not_contains "$(cat "${REPO_ROOT}/scripts/completions/${f}")" "migrate" "${f} has no migrate command"
done
# zsh and fish: the static target lists and the --dry-run option.
for f in _ycc ycc.fish; do
    script="$(cat "${REPO_ROOT}/scripts/completions/${f}")"
    assert_contains "${script}" "claude cursor codex opencode agents omp antigravity muse all" "${f} completes --target omp, antigravity and muse"
    assert_contains "${script}" "dry-run" "${f} completes --dry-run"
done

# Every target in ALL_TARGETS implements the per-target lib contract.
missing="$(bash -c 'REPO_ROOT="$1"; INSTALL="$2"; '"$(declare -f source_install_libs)"'
    source_install_libs
    for t in "${ALL_TARGETS[@]}"; do
        for fn in "${t}_valid_steps" "${t}_intent_steps" "${t}_config_groups" "${t}_supports_repo_mode" \
            "sync_${t}_target" "remove_${t}_target"; do
            declare -F "${fn}" >/dev/null || printf " %s" "${fn}"
        done
    done' _ "${REPO_ROOT}" "${INSTALL}" 2>&1)"
if [[ -z "${missing}" ]]; then ok "every target defines the lib contract"; else ko "every target defines the lib contract" "missing:${missing}"; fi

# Completion lists must track install.sh: every intent, and every step any
# target accepts for --only.
intents="$(bash -c 'REPO_ROOT="$1"; INSTALL="$2"; '"$(declare -f source_install_libs)"'
    source_install_libs; echo "${VALID_INTENTS[*]}"' _ "${REPO_ROOT}" "${INSTALL}")"
steps="$(bash -c 'REPO_ROOT="$1"; INSTALL="$2"; '"$(declare -f source_install_libs)"'
    source_install_libs; for t in "${ALL_TARGETS[@]}"; do valid_steps_for_target "$t"; done' _ "${REPO_ROOT}" "${INSTALL}" \
    | tr ',' '\n' | awk '!seen[$0]++' | tr '\n' ' ')"
for f in _ycc ycc.bash ycc.fish; do
    assert_contains "$(cat "${REPO_ROOT}/scripts/completions/${f}")" "${intents}" "${f} completes every intent"
    only_line="$(grep -E -- 'only' "${REPO_ROOT}/scripts/completions/${f}" | grep -E 'base' | head -1)"
    missing=""
    for word in ${steps}; do
        [[ " ${only_line//[\"\']/ } " == *" ${word} "* ]] || missing+=" ${word}"
    done
    if [[ -z "${missing}" ]]; then ok "${f} --only completes every step"; else ko "${f} --only completes every step" "missing:${missing}"; fi
done

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then install_tests_finish; fi
