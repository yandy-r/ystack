#!/usr/bin/env bash
# Live Claude CLI check for the installer's project-hooks marketplace handling
# (YAN-1589, follow-up to YAN-216).
#
# scripts/lib/install/targets/claude.sh works around Claude CLI behaviour that is
# not documented; scripts/tests/install/claude.sh only exercises it against a
# stub. This harness runs the REAL `claude` CLI, in a throwaway HOME, so a CLI
# change that invalidates a workaround fails here instead of passing silently.
#
# Part 1 probes the CLI behaviours the installer relies on, against a minimal
# directory marketplace built here:
#   P1 `marketplace add` of an already registered ycc from another source repoints
#      the machine-wide registration;
#   P2 removing one declaration drops the registration and uninstalls every
#      install that depends on it, including another project's;
#   P3 the CLI never registers an extraKnownMarketplaces declaration on its own;
#   P4 a project add whose source differs from the user-scope declaration is
#      rejected (needs network: the source is a GitHub repo);
#   P5 `marketplace add` rewrites the entry: extra keys such as autoUpdate are
#      dropped and a relative path is made absolute.
# Part 2 runs install.sh against the real CLI:
#   S1 project hooks sync and remove, local mode;
#   S2 project hooks sync and remove, repo mode (needs network);
#   S3 two projects sharing the marketplace;
#   S4 a pinned project declaration with no registration (needs network);
#   S5 a declaration with extra keys is left untouched.
#
# Usage: scripts/test-claude-live-hooks.sh [--offline] [--require]
#   --offline  skip the cases that clone yandy-r/ystack from GitHub
#   --require  fail (instead of SKIP) when claude is missing, and fail when its
#              version is not PINNED_CLAUDE_VERSION (CI passes this)
#
# Nothing here signs in or calls a model: plugin and marketplace commands work
# without credentials. Every claude call runs under env -i with a throwaway
# HOME/XDG tree; the caller's ~/.claude is never read or written.
set -euo pipefail

# The Claude Code release the workarounds were last verified against. Bump it
# (and .github/claude-live/package.json plus its lockfile) after re-running this.
PINNED_CLAUDE_VERSION="2.1.346"
# A release tag of yandy-r/ystack that ships packages/claude/ycc-hooks (S4).
PINNED_YSTACK_REF="v6.6.0"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd -P)"
INSTALL="${REPO_ROOT}/install.sh"

OFFLINE=0
REQUIRE=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --offline) OFFLINE=1 ;;
        --require) REQUIRE=1 ;;
        -h | --help) sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
        *) echo "test-claude-live-hooks: unknown argument: $1" >&2; exit 1 ;;
    esac
    shift
done

[[ -f "${INSTALL}" ]] || { echo "test-claude-live-hooks: ${INSTALL} not found" >&2; exit 1; }
for tool in python3 git; do
    command -v "${tool}" >/dev/null 2>&1 || { echo "test-claude-live-hooks: ${tool} is required" >&2; exit 1; }
done

# type -P: an executable file only, never a shell function or alias.
CLAUDE_BIN="$(type -P claude 2>/dev/null || true)"
if [[ -z "${CLAUDE_BIN}" ]]; then
    if [[ ${REQUIRE} -eq 1 ]]; then
        echo "test-claude-live-hooks: claude CLI not found and --require was given" >&2
        exit 1
    fi
    echo "SKIP: claude CLI not installed"
    exit 0
fi
# Absolute, so the wrapper still finds it after in_sandbox changes directories.
CLAUDE_BIN="$(cd "$(dirname "${CLAUDE_BIN}")" && pwd -P)/$(basename "${CLAUDE_BIN}")"
CLAUDE_VERSION="$("${CLAUDE_BIN}" --version 2>/dev/null | awk '{print $1}' || true)"
if [[ "${CLAUDE_VERSION}" != "${PINNED_CLAUDE_VERSION}" ]]; then
    if [[ ${REQUIRE} -eq 1 ]]; then
        echo "test-claude-live-hooks: claude ${CLAUDE_VERSION:-unknown} is not the pinned ${PINNED_CLAUDE_VERSION}" >&2
        exit 1
    fi
    echo "NOTE: claude ${CLAUDE_VERSION:-unknown} is not the pinned ${PINNED_CLAUDE_VERSION}; results are for ${CLAUDE_VERSION:-unknown}"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ycc-claude-live.XXXXXX")"
WORK="$(cd "${WORK}" && pwd -P)"
trap 'rm -rf "${WORK}"' EXIT

# A sandbox PATH: a `claude` wrapper (the installed binary may be a versioned
# file name or an npm shim) plus the directories of the tools install.sh needs.
mkdir -p "${WORK}/bin"
printf '#!/usr/bin/env bash\nexec %q "$@"\n' "${CLAUDE_BIN}" > "${WORK}/bin/claude"
chmod +x "${WORK}/bin/claude"
SANDBOX_PATH="${WORK}/bin"
for tool in bash python3 git realpath node; do
    dir="$(dirname "$(command -v "${tool}" 2>/dev/null || echo /usr/bin/true)")"
    case ":${SANDBOX_PATH}:" in *":${dir}:"*) ;; *) SANDBOX_PATH="${SANDBOX_PATH}:${dir}" ;; esac
done
SANDBOX_PATH="${SANDBOX_PATH}:/usr/bin:/bin"

PASS=0
FAIL=0
SKIPPED=0
pass() { PASS=$((PASS + 1)); echo "PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL: $1" >&2; }
skip() { SKIPPED=$((SKIPPED + 1)); echo "SKIP: $1"; }
check_eq() { # <actual> <expected> <label>
    if [[ "$1" == "$2" ]]; then pass "$3"; else fail "$3"; printf '    expected: %s\n    actual:   %s\n' "$2" "$1" >&2; fi
}
check_contains() { # <haystack> <needle> <label>
    if [[ "$1" == *"$2"* ]]; then pass "$3"; else fail "$3"; printf '    missing: %s\n' "$2" >&2; printf '%s\n' "$1" | sed 's/^/    | /' >&2; fi
}

# new_case <name> — a fresh throwaway HOME at ${WORK}/<name>/home; sets HOME_DIR.
new_case() {
    HOME_DIR="${WORK}/$1/home"
    mkdir -p "${HOME_DIR}"
}

# new_project <name> — a git project under the current case; prints its path.
new_project() {
    local dir
    dir="$(dirname "${HOME_DIR}")/$1"
    mkdir -p "${dir}/.claude"
    git -C "${dir}" init -q
    (cd "${dir}" && pwd -P)
}

# in_sandbox <cwd> <cmd...> — run under env -i with the throwaway HOME.
in_sandbox() {
    local cwd="$1"
    shift
    (
        cd "${cwd}"
        env -i HOME="${HOME_DIR}" PATH="${SANDBOX_PATH}" TERM=dumb LANG=C.UTF-8 \
            TMPDIR="${WORK}" \
            XDG_CONFIG_HOME="${HOME_DIR}/.config" XDG_DATA_HOME="${HOME_DIR}/.local/share" \
            XDG_CACHE_HOME="${HOME_DIR}/.cache" XDG_STATE_HOME="${HOME_DIR}/.local/state" \
            DISABLE_AUTOUPDATER=1 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
            GIT_TERMINAL_PROMPT=0 \
            YCC_INSTALL_SKIP_BUILD=1 \
            YCC_MANAGED_CONFIG_STATE="${HOME_DIR}/.config/ycc/managed-config-state.json" \
            "$@"
    )
}

# claude_in <cwd> <args...> — the real claude CLI in the sandbox; output on stdout.
claude_in() {
    local cwd="$1"
    shift
    in_sandbox "${cwd}" claude "$@" 2>&1
}

# install_in <project> <args...> — install.sh in the sandbox; sets OUT, fails the
# case (with the log) on a non-zero exit.
install_in() {
    local project="$1" rc=0
    shift
    OUT="$(in_sandbox "${project}" bash "${INSTALL}" "$@" 2>&1)" || rc=$?
    if [[ ${rc} -ne 0 ]]; then
        fail "install.sh $* exited ${rc}"
        printf '%s\n' "${OUT}" | sed 's/^/    | /' >&2
    fi
}

# declaration <settings-file> — extraKnownMarketplaces.ycc as compact JSON, or
# "none" when the file or the key is absent.
declaration() {
    python3 - "$1" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
try:
    value = json.loads(path.read_text(encoding="utf-8"))["extraKnownMarketplaces"]["ycc"]
except (OSError, ValueError, KeyError, TypeError):
    print("none")
else:
    print(json.dumps(value, sort_keys=True, separators=(",", ":")))
PY
}

# enabled <settings-file> <plugin> — "true" when enabledPlugins[<plugin>] is true.
enabled() {
    python3 - "$1" "$2" <<'PY'
import json, pathlib, sys
try:
    value = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))["enabledPlugins"][sys.argv[2]]
except (OSError, ValueError, KeyError, TypeError):
    value = None
print("true" if value is True else "false")
PY
}

# registration <cwd> — the machine-wide ycc registration from the real CLI:
# "absent", "directory <path>", "github <repo>[#ref]" or "unreadable".
registration() {
    claude_in "$1" plugin marketplace list --json | python3 -c '
import json, sys
try:
    entries = json.load(sys.stdin)
except ValueError:
    print("unreadable"); sys.exit(0)
entry = next((e for e in entries if isinstance(e, dict) and e.get("name") == "ycc"), None)
if entry is None:
    print("absent")
elif entry.get("repo"):
    print("github " + entry["repo"] + ("#" + entry["ref"] if entry.get("ref") else ""))
elif entry.get("path"):
    print("directory " + entry["path"])
else:
    print("other " + json.dumps(entry, sort_keys=True))
'
}

# installed <plugin> <project> — "yes" when the CLI's registry has a project
# install of <plugin> for <project>.
installed() {
    python3 - "${HOME_DIR}/.claude/plugins/installed_plugins.json" "$1" "$2" <<'PY'
import json, pathlib, sys
try:
    plugins = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")).get("plugins", {})
except (OSError, ValueError, AttributeError):
    plugins = {}
entries = plugins.get(sys.argv[2]) or []
hit = any(isinstance(e, dict) and e.get("scope") == "project" and e.get("projectPath") == sys.argv[3]
          for e in entries)
print("yes" if hit else "no")
PY
}

# make_marketplace <dir> — a minimal directory marketplace named ycc with one
# plugin, plug@ycc, so the probes need neither the network nor this checkout.
make_marketplace() {
    mkdir -p "$1/.claude-plugin" "$1/plug/.claude-plugin"
    printf '%s\n' '{"name":"ycc","owner":{"name":"ystack-live-test"},"plugins":[{"name":"plug","source":"./plug"}]}' \
        > "$1/.claude-plugin/marketplace.json"
    printf '%s\n' '{"name":"plug","version":"1.0.0"}' > "$1/plug/.claude-plugin/plugin.json"
}

dir_decl() { printf '{"source":{"path":"%s","source":"directory"}}' "$1"; }
UPSTREAM_DECL='{"source":{"repo":"yandy-r/ystack","source":"github"}}'

echo "== claude ${CLAUDE_VERSION} (pinned ${PINNED_CLAUDE_VERSION}); checkout ${REPO_ROOT} =="

# ---------------------------------------------------------------------------
echo "== Part 1: CLI behaviours the installer works around =="

new_case probes
MA="$(dirname "${HOME_DIR}")/mA"
MB="$(dirname "${HOME_DIR}")/mB"
make_marketplace "${MA}"
make_marketplace "${MB}"

# P1: an add from another source repoints the machine-wide registration.
p1a="$(new_project p1a)"
p1b="$(new_project p1b)"
claude_in "${p1a}" plugin marketplace add "${MA}" --scope local >/dev/null || true
claude_in "${p1b}" plugin marketplace add "${MB}" --scope local >/dev/null || true
check_eq "$(registration "${p1a}")" "directory ${MB}" \
    "P1 a second add from another source repoints the registration (claude.sh guards with claude_registered_source_matches)"
check_eq "$(declaration "${p1a}/.claude/settings.local.json")" "$(dir_decl "${MA}")" \
    "P1 the first project's declaration still names its own source"

# P2: one project's remove drops the registration and the other project's install.
claude_in "${p1a}" plugin marketplace add "${MA}" --scope local >/dev/null || true
claude_in "${p1a}" plugin install plug@ycc --scope project >/dev/null || true
check_eq "$(installed plug@ycc "${p1a}")" "yes" "P2 setup: plug@ycc installed in the first project"
claude_in "${p1b}" plugin marketplace remove ycc --scope local >/dev/null || true
check_eq "$(registration "${p1a}")" "absent" \
    "P2 removing one project's declaration drops the machine registration"
check_eq "$(installed plug@ycc "${p1a}")" "no" \
    "P2 ...and uninstalls the other project's plugin (claude_project_remove_plugin keeps shared declarations)"

# P3: a declaration alone never becomes a registration.
new_case probe3
p3="$(new_project p3)"
printf '{"extraKnownMarketplaces":{"ycc":%s},"enabledPlugins":{"plug@ycc":true}}\n' "$(dir_decl "${MA}")" \
    > "${p3}/.claude/settings.json"
claude_in "${p3}" plugin list --json >/dev/null || true
check_eq "$(registration "${p3}")" "absent" \
    "P3 the CLI does not register an extraKnownMarketplaces declaration on its own"

# P5: add rewrites the entry — extra keys dropped, relative paths made absolute.
new_case probe5
p5="$(new_project p5)"
printf '{"extraKnownMarketplaces":{"ycc":{"source":{"source":"directory","path":"%s"},"autoUpdate":true}}}\n' "${MA}" \
    > "${p5}/.claude/settings.local.json"
claude_in "${p5}" plugin marketplace add "${MA}" --scope local >/dev/null || true
check_eq "$(declaration "${p5}/.claude/settings.local.json")" "$(dir_decl "${MA}")" \
    "P5 marketplace add drops extra keys such as autoUpdate (claude.sh only re-adds exact declarations)"
p5r="$(new_project p5r)"
cp -R "${MA}" "${p5r}/mk"
claude_in "${p5r}" plugin marketplace add ./mk --scope local >/dev/null || true
check_eq "$(declaration "${p5r}/.claude/settings.local.json")" "$(dir_decl "${p5r}/mk")" \
    "P5 marketplace add writes a relative path as an absolute one"

# P4: a project add must match the user-scope declaration (non-directory sources).
if [[ ${OFFLINE} -eq 1 ]]; then
    skip "P4 user-declaration mismatch probe (--offline)"
else
    new_case probe4
    p4="$(new_project p4)"
    mkdir -p "${HOME_DIR}/.claude"
    printf '{"extraKnownMarketplaces":{"ycc":%s}}\n' "${UPSTREAM_DECL}" > "${HOME_DIR}/.claude/settings.json"
    rc=0
    out="$(claude_in "${p4}" plugin marketplace add "yandy-r/ystack#${PINNED_YSTACK_REF}" --scope project)" || rc=$?
    check_eq "${rc}" "1" "P4 a project add whose source differs from the user declaration fails"
    check_contains "${out}" "doesn't match its extraKnownMarketplaces entry" \
        "P4 ...because of the user declaration (claude.sh adds the user declaration's own source)"
    check_eq "$(declaration "${p4}/.claude/settings.json")" "none" "P4 the rejected add writes no project declaration"
fi

# ---------------------------------------------------------------------------
echo "== Part 2: install.sh project hooks against the real CLI =="

# S1: local mode sync and remove.
new_case s1
s1="$(new_project proj)"
install_in "${s1}" sync --target claude --intent hooks
check_eq "$(declaration "${s1}/.claude/settings.local.json")" "$(dir_decl "${REPO_ROOT}")" \
    "S1 local sync declares the checkout in settings.local.json"
check_eq "$(declaration "${s1}/.claude/settings.json")" "none" "S1 local sync writes no machine path into settings.json"
check_eq "$(enabled "${s1}/.claude/settings.json" ycc-hooks@ycc)" "true" "S1 local sync enables ycc-hooks@ycc for the project"
check_eq "$(registration "${s1}")" "directory ${REPO_ROOT}" "S1 local sync registers the checkout"
check_eq "$(installed ycc-hooks@ycc "${s1}")" "yes" "S1 local sync installs ycc-hooks@ycc at project scope"
install_in "${s1}" sync --target claude --intent hooks
check_contains "${OUT}" "reusing the ycc marketplace declared in local settings" "S1 a second local sync reuses the declaration"
install_in "${s1}" remove --target claude --intent hooks
check_eq "$(enabled "${s1}/.claude/settings.json" ycc-hooks@ycc)" "false" "S1 remove disables ycc-hooks@ycc"
check_eq "$(declaration "${s1}/.claude/settings.local.json")" "none" "S1 remove drops the installer's local declaration"
check_eq "$(registration "${s1}")" "absent" "S1 remove leaves no registration behind"
check_eq "$(installed ycc-hooks@ycc "${s1}")" "no" "S1 remove uninstalls ycc-hooks@ycc"

# S2: repo mode sync and remove.
if [[ ${OFFLINE} -eq 1 ]]; then
    skip "S2 repo-mode sync and remove (--offline)"
else
    new_case s2
    s2="$(new_project proj)"
    install_in "${s2}" sync --target claude --intent hooks --mode repo
    check_eq "$(declaration "${s2}/.claude/settings.json")" "${UPSTREAM_DECL}" \
        "S2 repo sync declares the portable github source in settings.json"
    check_eq "$(declaration "${s2}/.claude/settings.local.json")" "none" "S2 repo sync writes no local declaration"
    check_eq "$(registration "${s2}")" "github yandy-r/ystack" "S2 repo sync registers yandy-r/ystack"
    check_eq "$(installed ycc-hooks@ycc "${s2}")" "yes" "S2 repo sync installs ycc-hooks@ycc"
    install_in "${s2}" remove --target claude --intent hooks
    check_eq "$(declaration "${s2}/.claude/settings.json")" "none" "S2 remove drops the installer's github declaration"
    check_eq "$(enabled "${s2}/.claude/settings.json" ycc-hooks@ycc)" "false" "S2 remove disables ycc-hooks@ycc"
    check_eq "$(registration "${s2}")" "absent" "S2 remove leaves no registration behind"
fi

# S3: two projects share the marketplace; removing one keeps the other working.
new_case s3
s3a="$(new_project a)"
s3b="$(new_project b)"
install_in "${s3a}" sync --target claude --intent hooks
install_in "${s3b}" sync --target claude --intent hooks
check_eq "$(installed ycc-hooks@ycc "${s3a}")/$(installed ycc-hooks@ycc "${s3b}")" "yes/yes" \
    "S3 both projects install ycc-hooks@ycc from one registration"
install_in "${s3b}" remove --target claude --intent hooks
check_contains "${OUT}" "kept the ycc marketplace: other ycc installs still use it" \
    "S3 removing one project keeps the shared declaration"
check_eq "$(registration "${s3a}")" "directory ${REPO_ROOT}" "S3 the registration survives the other project's remove"
check_eq "$(installed ycc-hooks@ycc "${s3a}")" "yes" "S3 the remaining project's install survives"
check_eq "$(installed ycc-hooks@ycc "${s3b}")" "no" "S3 the removed project's install is gone"
install_in "${s3a}" remove --target claude --intent hooks
check_eq "$(registration "${s3a}")" "absent" "S3 removing the last project drops the registration"

# S4: a pinned project declaration with no registration (a fresh clone).
if [[ ${OFFLINE} -eq 1 ]]; then
    skip "S4 pinned declaration with no registration (--offline)"
else
    new_case s4
    s4="$(new_project proj)"
    pinned_decl="{\"source\":{\"ref\":\"${PINNED_YSTACK_REF}\",\"repo\":\"yandy-r/ystack\",\"source\":\"github\"}}"
    printf '{"extraKnownMarketplaces":{"ycc":%s},"enabledPlugins":{"ycc-hooks@ycc":true}}\n' "${pinned_decl}" \
        > "${s4}/.claude/settings.json"
    check_eq "$(registration "${s4}")" "absent" "S4 setup: the pinned declaration is not registered"
    install_in "${s4}" sync --target claude --intent hooks --mode repo
    check_eq "$(declaration "${s4}/.claude/settings.json")" "${pinned_decl}" "S4 sync keeps the pinned declaration as written"
    check_eq "$(registration "${s4}")" "github yandy-r/ystack#${PINNED_YSTACK_REF}" "S4 sync registers the pinned source"
    check_eq "$(installed ycc-hooks@ycc "${s4}")" "yes" "S4 sync installs ycc-hooks@ycc from the pinned source"
    install_in "${s4}" remove --target claude --intent hooks
    check_eq "$(declaration "${s4}/.claude/settings.json")" "${pinned_decl}" "S4 remove keeps the user-owned pinned declaration"
    check_contains "${OUT}" "kept the ycc marketplace" "S4 remove says it kept the declaration"
fi

# S5: a declaration with extra keys is never rewritten.
new_case s5
s5="$(new_project proj)"
printf '{\n  "extraKnownMarketplaces": {\n    "ycc": { "source": { "source": "github", "repo": "yandy-r/ystack" }, "autoUpdate": true }\n  },\n  "enabledPlugins": { "ycc-hooks@ycc": true }\n}\n' \
    > "${s5}/.claude/settings.json"
before="$(cat "${s5}/.claude/settings.json")"
install_in "${s5}" sync --target claude --intent hooks --mode repo
check_eq "$(cat "${s5}/.claude/settings.json")" "${before}" "S5 sync leaves a declaration with extra keys byte-for-byte"
check_contains "${OUT}" "re-registering would rewrite that declaration" "S5 sync explains why it skipped"
check_eq "$(registration "${s5}")" "absent" "S5 sync registers nothing"
check_eq "$(installed ycc-hooks@ycc "${s5}")" "no" "S5 sync installs nothing"

echo
echo "test-claude-live-hooks: ${PASS} passed, ${FAIL} failed, ${SKIPPED} skipped (claude ${CLAUDE_VERSION})"
[[ ${FAIL} -eq 0 ]]
