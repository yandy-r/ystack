#!/usr/bin/env bash
# ci-log.sh — Shared argument, audit-log and log-parsing helpers.
#
# Sourced by:
#   - ${SCRIPT_DIR}/../../../shared/scripts/ci-monitor.sh         (PR-mode monitor)
#   - ${SCRIPT_DIR}/../../../shared/scripts/release-ci-monitor.sh (release-mode monitor)
#
# The audit log schema is documented in _shared/references/ci-monitoring.md.
# Callers must define usage() before calling require_arg.
#
# This file is intentionally sourced, not executed. It sets no `set -euo`
# so callers control their own shell strictness.

# Guard against double-sourcing.
if [[ -n "${_YCC_CI_LOG_SOURCED:-}" ]]; then
  return 0 2>/dev/null || exit 0
fi
_YCC_CI_LOG_SOURCED=1

now_utc() {
  date -u +%FT%TZ
}

require_arg() {
  local flag="$1"
  local value="$2"
  if [[ -z "$value" ]]; then
    printf '%s: Missing required arg: %s\n' "$(basename "$0")" "$flag" >&2
    usage >&2
    exit 1
  fi
}

# ---------------------------------------------------------------------------
# log_jsonl <log-file> <timestamp> <iteration> <subject> <run-id> <workflow>
#           <conclusion> <classification> <action> <push-count> <signature>
#           [extra]
#
# Append one JSONL audit entry. <subject> is a rendered JSON member naming
# what is monitored: '"pr":123' in PR mode, '"tag":"v1.2.3"' in release mode.
# [extra] holds optional members such as '"dry_run":true'.
# ---------------------------------------------------------------------------
log_jsonl() {
  local log_file="$1"
  local timestamp="$2"
  local iteration="$3"
  local subject="$4"
  local run_id="$5"
  local workflow="$6"
  local conclusion="$7"
  local classification="$8"
  local action="$9"
  local push_count="${10}"
  local signature="${11}"
  local extra="${12:-}"

  local entry
  entry="{"
  entry+="\"timestamp\":\"${timestamp}\","
  entry+="\"iteration\":${iteration},"
  entry+="${subject},"
  entry+="\"run_id\":${run_id},"
  entry+="\"workflow\":\"${workflow}\","
  entry+="\"conclusion\":\"${conclusion}\","
  entry+="\"classification\":\"${classification}\","
  entry+="\"action\":\"${action}\","
  entry+="\"push_count\":${push_count},"
  entry+="\"signature\":\"${signature}\""
  if [[ -n "$extra" ]]; then
    entry+=",${extra}"
  fi
  entry+="}"

  printf '%s\n' "$entry" >> "$log_file"
}

# ---------------------------------------------------------------------------
# Log query helpers
# ---------------------------------------------------------------------------

count_log_action() {
  local log_file="$1"
  local action="$2"
  if [[ ! -f "$log_file" ]]; then
    printf '0'
    return
  fi
  local count
  count="$(grep -c "\"action\":\"${action}\"" "$log_file" 2>/dev/null || true)"
  printf '%s' "${count:-0}"
}

count_log_signature() {
  local log_file="$1"
  local sig="$2"
  if [[ ! -f "$log_file" ]]; then
    printf '0'
    return
  fi
  local count
  count="$(grep -c "\"signature\":\"${sig}\"" "$log_file" 2>/dev/null || true)"
  printf '%s' "${count:-0}"
}

first_log_timestamp() {
  local log_file="$1"
  if [[ ! -f "$log_file" ]] || [[ ! -s "$log_file" ]]; then
    printf ''
    return
  fi
  head -n1 "$log_file" | grep -o '"timestamp":"[^"]*"' | head -n1 | sed 's/"timestamp":"//;s/"//'
}

log_line_count() {
  local log_file="$1"
  if [[ ! -f "$log_file" ]]; then
    printf '0'
    return
  fi
  wc -l < "$log_file" | tr -d ' '
}

# ---------------------------------------------------------------------------
# extract_step_name <log-content>
#
# Print the first failing step name from `gh run view --log-failed` output,
# whose lines read: <job-name>  <step-name>  <timestamp>  <log-line>.
# ---------------------------------------------------------------------------
extract_step_name() {
  local log_content="$1"
  local step
  step="$(grep -m1 '^\S' <<<"$log_content" | awk '{print $2}' | head -n1 || printf '')"
  if [[ -z "$step" ]]; then
    step="unknown-step"
  fi
  printf '%s' "$step"
}
