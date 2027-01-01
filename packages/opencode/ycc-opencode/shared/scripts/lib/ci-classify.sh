#!/usr/bin/env bash
# ci-classify.sh — Shared failure classification and signature helpers.
#
# Sourced by:
#   - ${SCRIPT_DIR}/../../../shared/scripts/ci-monitor.sh         (PR-mode monitor)
#   - ${SCRIPT_DIR}/../../../shared/scripts/release-ci-monitor.sh (release-mode monitor)
#
# Contract:
#   See _shared/references/ci-monitoring.md ("Failure classification" section)
#   for the canonical category list and the rules that drive ordering. Any
#   change here MUST be reflected in that document and vice versa — these
#   two artifacts are the law.
#
# This file is intentionally sourced, not executed. It sets no `set -euo`
# so callers control their own shell strictness.

# Guard against double-sourcing.
if [[ -n "${_YCC_CI_CLASSIFY_SOURCED:-}" ]]; then
  return 0 2>/dev/null || exit 0
fi
_YCC_CI_CLASSIFY_SOURCED=1

# ---------------------------------------------------------------------------
# classify_failure <log-content>
#
# Read a blob of failed-step log output and emit one canonical category to
# stdout. Categories are matched in priority order (fixable first, then
# non-fixable, then flake, then unknown). Always emits exactly one token.
# ---------------------------------------------------------------------------
classify_failure() {
  local log_content="$1"

  # Match the log blob with here-strings, not `printf | grep -q`: CI logs are
  # regularly larger than the 64 KiB pipe buffer, so under pipefail the
  # early-exiting grep SIGPIPEs the writer and a present category signature
  # reads as absent (YAN-1587).
  if grep -qiE '(eslint|pylint|ruff|flake8|rubocop|golangci|lint(ing)?[: ]|linter (error|fail)|SC[0-9]{4})' <<<"$log_content"; then
    printf 'lint'
    return
  fi
  if grep -qiE '(prettier|black|gofmt|rustfmt|format(ting)?[: ]|autoformat|code style)' <<<"$log_content"; then
    printf 'format'
    return
  fi
  if grep -qiE '(tsc|mypy|pyright|type.check|type error|TypeScript error|type-check|typecheck)' <<<"$log_content"; then
    printf 'type-check'
    return
  fi
  if grep -qiE '(jest|pytest|cargo test|go test|rspec|mocha|vitest|unit.test|test (fail|error)|FAIL.*\.test\.)' <<<"$log_content"; then
    printf 'unit-test'
    return
  fi
  if grep -qiE '(npm (run )?build|cargo build|go build|webpack|vite build|next build|build (fail|error)|compilation failed)' <<<"$log_content"; then
    printf 'build'
    return
  fi

  # Non-fixable categories
  if grep -qiE '(integration.test|e2e|end.to.end|cypress|playwright)' <<<"$log_content"; then
    printf 'integration-test'
    return
  fi
  if grep -qiE '(terraform|ansible|kubernetes|k8s|helm|infra(structure)?|deploy(ment)?|provisioning)' <<<"$log_content"; then
    printf 'infra'
    return
  fi
  if grep -qiE '(secret (not found|missing|undefined)|API.?key (not|missing)|token (not found|missing|expired)|credentials missing|env.*not set)' <<<"$log_content"; then
    printf 'secret-missing'
    return
  fi
  if grep -qiE '(flake|intermittent|timeout|rate.limit|network error|connection refused|socket hang|ECONNRESET|ETIMEDOUT)' <<<"$log_content"; then
    printf 'flake-suspected'
    return
  fi

  printf 'unknown'
}

# ---------------------------------------------------------------------------
# compute_signature <workflow-name> <step-name>
#
# Stable 16-char sha256 prefix identifying a failure shape. Step name is
# normalized (lowercased, whitespace collapsed) so trivial casing or spacing
# changes do not produce a different signature.
# ---------------------------------------------------------------------------
compute_signature() {
  local workflow_name="$1"
  local step_name="$2"
  local normalized
  normalized="$(printf '%s' "$step_name" | tr '[:upper:]' '[:lower:]' | tr -s ' \t' ' ' | sed 's/^ //;s/ $//')"
  printf '%s|%s' "$workflow_name" "$normalized" | sha256sum | cut -c1-16
}

# ---------------------------------------------------------------------------
# is_fixable_category <category>
#
# Exit 0 if the category is one the fix loop is allowed to dispatch a fix
# agent against; exit 1 otherwise. Centralised so PR and release monitors
# share the same definition.
# ---------------------------------------------------------------------------
is_fixable_category() {
  case "$1" in
    lint|format|type-check|unit-test|build) return 0 ;;
    *) return 1 ;;
  esac
}

# Finish a failed run using the shared monitor log helpers. Release callers
# append tag, workflow file and repository. Only a handoff retains the excerpt.
# Exits 10 (recurrence), 11 (non-fixable), 20 (handoff) or 21 (rerun).
handle_ci_failure() {
  local run_id="$1" workflow_name="$2" log_file="$3" ts="$4" iteration="$5"
  local subject="$6" push_count="$7" max_same_failure="$8"
  local tag="${9:-}" workflow_file="${10:-}" repo="${11:-}"
  local monitor=ci-monitor run_prefix=""
  if [[ -n "$tag" ]]; then
    monitor=release-ci-monitor
    run_prefix="release "
  fi

  local tmpfile
  tmpfile="$(mktemp /tmp/${monitor}-logs.XXXXXX)"
  local repo_arg=()
  [[ -n "$repo" ]] && repo_arg=(--repo "$repo")
  gh run view "${repo_arg[@]}" "$run_id" --log-failed > "$tmpfile" 2>/dev/null || true

  local log_content
  log_content="$(cat "$tmpfile")"

  local step_name sig
  step_name="$(extract_step_name "$log_content")"
  sig="$(compute_signature "$workflow_name" "$step_name")"

  # Recurrence takes precedence over classification and retry.
  local prior_count
  prior_count="$(count_log_signature "$log_file" "$sig")"
  if [[ $(( prior_count + 1 )) -ge "$max_same_failure" ]]; then
    log_jsonl "$log_file" "$ts" "$iteration" "$subject" "$run_id" "$workflow_name" "failure" "" "bail-recurrence" "$push_count" "$sig"
    printf 'RESULT=bail-recurrence\n'
    rm -f "$tmpfile"
    exit 10
  fi

  local category
  category="$(classify_failure "$log_content")"

  if [[ "$category" == "flake-suspected" ]]; then
    local rerun_count
    rerun_count="$(grep "\"action\":\"rerun\"" "$log_file" 2>/dev/null | grep -c "\"signature\":\"${sig}\"" 2>/dev/null || true)"
    rerun_count="${rerun_count:-0}"
    if [[ "$rerun_count" -eq 0 ]]; then
      log_jsonl "$log_file" "$ts" "$iteration" "$subject" "$run_id" "$workflow_name" "failure" "$category" "rerun" "$push_count" "$sig"
      gh run rerun "${repo_arg[@]}" --failed "$run_id" >/dev/null 2>&1 || true
      printf '%s.sh: Flaky failure suspected; retried %srun %s.\n' "$monitor" "$run_prefix" "$run_id" >&2
      printf 'RESULT=rerun-pending\n'
      printf 'REASON=flake-suspected (rerun triggered; sleep 30s then re-invoke)\n'
      printf 'RUN_ID=%s\n' "$run_id"
      printf 'WORKFLOW=%s\n' "$workflow_name"
      printf 'CATEGORY=%s\n' "$category"
      printf 'SIGNATURE=%s\n' "$sig"
      rm -f "$tmpfile"
      exit 21
    else
      log_jsonl "$log_file" "$ts" "$iteration" "$subject" "$run_id" "$workflow_name" "failure" "$category" "bail-nonfixable" "$push_count" "$sig"
      printf 'RESULT=bail-nonfixable\n'
      printf 'REASON=flake-suspected (already retried; manual investigation required)\n'
      rm -f "$tmpfile"
      exit 11
    fi
  fi

  if ! is_fixable_category "$category"; then
    log_jsonl "$log_file" "$ts" "$iteration" "$subject" "$run_id" "$workflow_name" "failure" "$category" "bail-nonfixable" "$push_count" "$sig"
    printf 'RESULT=bail-nonfixable\n'
    printf 'REASON=%s\n' "$category"
    rm -f "$tmpfile"
    exit 11
  fi

  # Fixable — emit handoff.
  local job_name
  job_name="$(gh run view "${repo_arg[@]}" "$run_id" --json jobs --jq '[.jobs[] | select(.conclusion=="failure")] | .[0].name // "unknown"' 2>/dev/null || printf 'unknown')"

  local new_push_count
  new_push_count="$(( push_count + 1 ))"
  log_jsonl "$log_file" "$ts" "$iteration" "$subject" "$run_id" "$workflow_name" "failure" "$category" "handoff" "$new_push_count" "$sig"

  printf 'RESULT=handoff\n'
  printf 'RUN_ID=%s\n' "$run_id"
  printf 'WORKFLOW=%s\n' "$workflow_name"
  if [[ -n "$tag" ]]; then
    printf 'WORKFLOW_FILE=%s\n' "$workflow_file"
  fi
  printf 'JOB=%s\n' "$job_name"
  if [[ -n "$tag" ]]; then
    printf 'STEP=%s\n' "$step_name"
  fi
  printf 'CATEGORY=%s\n' "$category"
  printf 'SIGNATURE=%s\n' "$sig"
  printf 'LOG_EXCERPT_FILE=%s\n' "$tmpfile"
  if [[ -n "$tag" ]]; then
    printf 'TAG=%s\n' "$tag"
    printf 'REPO=%s\n' "$repo"
  fi
  printf 'SUGGESTED_COMMIT_TYPE=fix\n'
  printf 'SUGGESTED_COMMIT_SCOPE=ci\n'
  exit 20
}
