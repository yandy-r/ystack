#!/usr/bin/env bash
# Resolve which issue tracker a finding skill (hound, scout, warden) files into.
# Read-only: no network, no writes. See ../references/issue-tracker.md.
#
# Usage: resolve-issue-tracker.sh [--tracker=<name>] [start-dir]
# Prints shell-quoted TRACKER_* assignments on stdout. Exit 1 on invalid input.
set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd -P)"

usage() {
  printf '%s\n' \
    'Usage: resolve-issue-tracker.sh [--tracker=linear|jira|github|forgejo|gitea|gitlab] [start-dir]' \
    'Resolve the issue tracker without writing files or contacting any service.' \
    'Order: --tracker flag, .plans-config tracker:, .plans-config jira_project:,' \
    '.plans-config linear_team:, global ~/.config/ycc/config tracker:,' \
    'an explicit (non-default) linear artifact store, then the origin forge.' \
    'Prints TRACKER, TRACKER_SOURCE, TRACKER_FORGE, TRACKER_REPO_SLUG, TRACKER_LINEAR_*,' \
    'TRACKER_JIRA_SITE, TRACKER_JIRA_PROJECT as shell assignments.'
}

valid_tracker() {
  case "$1" in
    linear|jira|github|forgejo|gitea|gitlab) return 0 ;;
    *) return 1 ;;
  esac
}

# owner/repo from a remote URL (ssh, scp-like, https); empty when unparsable.
repo_slug_from_url() {
  local url="${1%.git}" path
  case "$url" in
    *://*) path="${url#*://}"; path="${path#*/}" ;;
    *@*:*) path="${url#*:}" ;;
    *) path='' ;;
  esac
  path="${path#/}"
  path="${path%/}"
  if [[ "$path" == */* ]]; then printf '%s' "$path"; fi
}

main() {
  local flag='' start_dir='' arg
  for arg in "$@"; do
    case "$arg" in
      --help|-h) usage; return 0 ;;
      --tracker=*) flag="${arg#--tracker=}"; flag="$(printf '%s' "$flag" | tr '[:upper:]' '[:lower:]')" ;;
      --*) printf 'ERROR: unknown option: %s\n' "$arg" >&2; return 1 ;;
      *)
        if [[ -n "$start_dir" ]]; then printf 'ERROR: expected one start directory\n' >&2; return 1; fi
        start_dir="$arg"
        ;;
    esac
  done
  start_dir="${start_dir:-$PWD}"
  [[ -d "$start_dir" ]] || { printf 'ERROR: start directory does not exist: %s\n' "$start_dir" >&2; return 1; }
  start_dir="$(CDPATH='' cd -- "$start_dir" >/dev/null && pwd -P)"

  if [[ -n "$flag" ]] && ! valid_tracker "$flag"; then
    printf "ERROR: invalid --tracker '%s'; expected linear, jira, github, forgejo, gitea or gitlab\n" "$flag" >&2
    return 1
  fi

  # The artifact-store helper owns the .plans-config walk and Linear hints.
  # shellcheck source=resolve-artifact-store.sh
  _ARTIFACT_AUTO_RESOLVE=1 source "${SCRIPT_DIR}/resolve-artifact-store.sh" >/dev/null 2>&1 || true
  # shellcheck source=lib/forge.sh
  source "${SCRIPT_DIR}/lib/forge.sh"

  local store_ok=0
  if resolve_artifact_store "$start_dir" >/dev/null 2>&1; then store_ok=1; fi

  local git_root boundary
  git_root="$(git -C "$start_dir" rev-parse --show-toplevel 2>/dev/null)" || git_root=''
  boundary="${git_root:-$start_dir}"

  local cfg_tracker='' jira_project='' jira_site='' linear_team='' global_tracker='' global_config
  cfg_tracker="$(_artifact_find_config_value tracker "$start_dir" "$boundary")" || cfg_tracker=''
  jira_project="$(_artifact_find_config_value jira_project "$start_dir" "$boundary")" || jira_project=''
  jira_site="$(_artifact_find_config_value jira_site "$start_dir" "$boundary")" || jira_site=''
  linear_team="$(_artifact_find_config_value linear_team "$start_dir" "$boundary")" || linear_team=''
  global_config="${XDG_CONFIG_HOME:-${HOME}/.config}/ycc/config"
  global_tracker="$(_artifact_config_value tracker "$global_config")" || global_tracker=''
  cfg_tracker="$(printf '%s' "$cfg_tracker" | tr '[:upper:]' '[:lower:]')"
  global_tracker="$(printf '%s' "$global_tracker" | tr '[:upper:]' '[:lower:]')"

  local forge='unknown' url='' slug=''
  if [[ -n "$git_root" ]]; then
    forge="$(cd "$git_root" && forge_detect_provider origin)"
    url="$(git -C "$git_root" remote get-url origin 2>/dev/null)" || url=''
    [[ -z "$url" ]] || slug="$(repo_slug_from_url "$url")"
  fi

  local tracker='' source_name=''
  if [[ -n "$flag" ]]; then
    tracker="$flag"; source_name=flag
  elif [[ -n "$cfg_tracker" ]]; then
    if ! valid_tracker "$cfg_tracker"; then
      printf "ERROR: invalid tracker '%s' in .plans-config\n" "$cfg_tracker" >&2
      return 1
    fi
    tracker="$cfg_tracker"; source_name=config
  elif [[ -n "$jira_project" ]]; then
    tracker=jira; source_name=jira-config
  elif [[ -n "$linear_team" ]]; then
    tracker=linear; source_name=linear-config
  elif [[ -n "$global_tracker" ]]; then
    if ! valid_tracker "$global_tracker"; then
      printf "ERROR: invalid tracker '%s' in %s\n" "$global_tracker" "$global_config" >&2
      return 1
    fi
    tracker="$global_tracker"; source_name=global
  elif [[ "$store_ok" == 1 && "${ARTIFACT_STORE:-}" == linear && "${ARTIFACT_STORE_SOURCE:-default}" != default ]]; then
    tracker=linear; source_name=artifact-store
  elif [[ "$forge" != unknown ]]; then
    tracker="$forge"; source_name=origin
  else
    tracker=unknown; source_name=none
  fi

  local linear_team_out="${linear_team:-${ARTIFACT_LINEAR_TEAM:-}}"
  printf 'TRACKER=%q\n' "$tracker"
  printf 'TRACKER_SOURCE=%q\n' "$source_name"
  printf 'TRACKER_FORGE=%q\n' "$forge"
  printf 'TRACKER_REPO_SLUG=%q\n' "$slug"
  printf 'TRACKER_LINEAR_WORKSPACE=%q\n' "${ARTIFACT_LINEAR_WORKSPACE:-}"
  printf 'TRACKER_LINEAR_TEAM=%q\n' "$linear_team_out"
  printf 'TRACKER_LINEAR_PROJECT=%q\n' "${ARTIFACT_LINEAR_PROJECT:-}"
  printf 'TRACKER_LINEAR_LABEL=%q\n' "${ARTIFACT_LINEAR_LABEL:-}"
  printf 'TRACKER_JIRA_SITE=%q\n' "$jira_site"
  printf 'TRACKER_JIRA_PROJECT=%q\n' "$jira_project"
}

main "$@"
