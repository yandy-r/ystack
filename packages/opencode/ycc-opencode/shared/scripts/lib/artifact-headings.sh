#!/usr/bin/env bash
# artifact-headings.sh — Heading checks shared by the research validators.
#
# Sourced by:
#   - ${SCRIPT_DIR}/../../../skills/feature-research/scripts/validate-research.sh
#   - ${SCRIPT_DIR}/../../../skills/plan-workflow/scripts/validate-analysis-artifacts.sh
#   - ${SCRIPT_DIR}/../../../skills/plan-workflow/scripts/validate-research-artifacts.sh
#
# Callers must source _shared/scripts/artifact-body.sh and define
# log_success and log_error before calling require_any_heading.
#
# This file is intentionally sourced, not executed. It sets no `set -euo`
# so callers control their own shell strictness.

# require_any_heading <file> <label> <heading>...
#
# Log success when the artifact body has a line starting with any <heading>,
# and an error otherwise. The body excludes identity frontmatter, which is not
# content (see _shared/references/artifact-store.md, Frontmatter).
require_any_heading() {
  local file="$1"
  local label="$2"
  shift 2

  local found=false
  local heading
  for heading in "$@"; do
    if grep -q "^${heading}" < <(artifact_body "$file"); then
      found=true
      break
    fi
  done

  if [[ "$found" == true ]]; then
    log_success "$(basename "$file"): found ${label}"
  else
    log_error "$(basename "$file"): missing ${label} (expected one of: $*)"
  fi
}
