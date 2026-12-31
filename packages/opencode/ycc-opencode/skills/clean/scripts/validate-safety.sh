#!/usr/bin/env bash
#
# Safety Validation Script
# Validates that proposed file removals don't include protected files or directories
#
# Usage: validate-safety.sh [cleanup-report-path]
#
# Exit codes:
#   0 - All safety checks passed
#   1 - Protected files/directories detected
#   2 - Path validation failed
#   3 - Symbolic link issue
#   4 - Abnormal file count/size
#   5 - Emergency stop condition
#

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Get cleanup report path from argument
REPORT_PATH="${1:-}"

if [[ -z "$REPORT_PATH" ]]; then
    echo -e "${RED}Error: No cleanup report path provided${NC}" >&2
    echo "Usage: $0 [cleanup-report-path]" >&2
    exit 1
fi

if [[ ! -f "$REPORT_PATH" ]]; then
    echo -e "${RED}Error: Report file not found: $REPORT_PATH${NC}" >&2
    exit 1
fi

# Get the target directory from report or use directory containing report
REPORT_DIR=$(dirname "$REPORT_PATH")
TARGET_DIR=$(dirname "$REPORT_DIR")

echo "Validating cleanup safety..."
echo "Report: $REPORT_PATH"
echo "Target Directory: $TARGET_DIR"
echo ""

# Initialize counters
VIOLATIONS=0
WARNINGS=0

# Function to log violation
log_violation() {
    echo -e "${RED}✗ VIOLATION: $1${NC}"
    VIOLATIONS=$((VIOLATIONS + 1))
}

# Function to log warning
log_warning() {
    echo -e "${YELLOW}⚠ WARNING: $1${NC}"
    WARNINGS=$((WARNINGS + 1))
}

# Function to log success
log_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

# Read the policy as data. A missing or malformed list must stop cleanup.
policy="$(dirname "${BASH_SOURCE[0]}")/../references/safety-config.md"
PROTECTED_DIRS=()
PROTECTED_FILES=()
SECURITY_PATTERNS=()
reading=false
complete=false
while read -r kind items; do
    if [[ $kind == '```text' ]]; then
        reading=true
        continue
    fi
    if [[ $reading == false ]]; then continue; fi
    if [[ $kind == '```' ]]; then
        complete=true
        break
    fi
    [[ -n $items ]] || break
    read -r -a patterns <<< "$items"
    case "$kind" in
        directory) PROTECTED_DIRS+=("${patterns[@]}") ;;
        file) PROTECTED_FILES+=("${patterns[@]}") ;;
        sensitive) SECURITY_PATTERNS+=("${patterns[@]}") ;;
        *) break ;;
    esac
done < "$policy"
if [[ $complete != true || -z ${PROTECTED_DIRS[0]:-} || -z ${PROTECTED_FILES[0]:-} || -z ${SECURITY_PATTERNS[0]:-} ]]; then
    log_violation "Invalid cleanup safety policy: $policy"
    exit 1
fi

real_target=$(cd -- "$TARGET_DIR" && pwd)

echo "=========================================="
echo "Safety Check 1: Protected Directories"
echo "=========================================="

# Agent findings are nested inside the generated report. Category titles
# also use ###, and the Quick Stats table contains counts rather than paths.
FLAGGED_FILES=$(awk -F '|' '
  /^##[[:space:]]/ {
    findings = /^## Findings( by Category)?[[:space:]]*$/
    categories = /^## Findings by Category[[:space:]]*$/
    stats = 0
    next
  }
  /^### Quick Stats[[:space:]]*$/ && !findings { stats = 1 }
  findings && /^###[[:space:]]+/ {
    sub(/^###[[:space:]]+/, "")
    sub(/[[:space:]]+$/, "")
    if (categories && $0 ~ /^(Code Files|Binaries|Assets|Documentation|Config|Docker)$/) next
    if (/^`.*`$/) $0 = substr($0, 2, length($0) - 2)
    print
    next
  }
  # Older reports list paths in the first column.
  !stats && /^\|/ && NF >= 4 {
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2)
    if ($2 != "" && $2 != "File Path" && $2 !~ /^:?-+:?$/) print $2
  }
' "$REPORT_PATH")
# Strip the project prefix so ancestors such as /tmp are never candidates.
relative_paths=()
protected_dir_violations=0
while IFS= read -r filepath; do
    [[ -n $filepath ]] || continue
    path=${filepath#"$real_target"/}
    relative_paths+=("$path")
    for dir in "${PROTECTED_DIRS[@]}"; do
        if [[ /$path/ == *"/$dir"* ]]; then
            log_violation "Protected directory found in removal list: ${dir%/}"
            ((protected_dir_violations+=1))
            break
        fi
    done
done <<< "$FLAGGED_FILES"

if [[ $protected_dir_violations -eq 0 ]]; then
    log_success "No protected directories in removal list"
fi

echo ""
echo "=========================================="
echo "Safety Check 2: Protected Files"
echo "=========================================="

# Only the basename is a glob, so a star cannot cross a directory boundary.
check_files() {
    local label=$1 filepath name pattern
    # Bash 3.2 treats an empty array as unset under nounset.
    [[ -n $FLAGGED_FILES ]] || return 0
    shift
    for filepath in "${relative_paths[@]}"; do
        name=${filepath##*/}
        for pattern in "$@"; do
            if [[ $pattern == */* && /$filepath != *"/${pattern%/*}/$name" ]]; then
                continue
            fi
            # shellcheck disable=SC2053 # Policy basenames are shell globs.
            if [[ $name == ${pattern##*/} ]]; then
                log_violation "$label file found in removal list: $pattern"
                break
            fi
        done
    done
}

before=$VIOLATIONS
check_files "Protected" "${PROTECTED_FILES[@]}"
protected_file_violations=$((VIOLATIONS - before))

if [[ $protected_file_violations -eq 0 ]]; then
    log_success "No protected files in removal list"
fi

echo ""
echo "=========================================="
echo "Safety Check 3: Path Validation"
echo "=========================================="

path_violations=0

# Check that all paths are within target directory
while IFS= read -r filepath; do
    if [[ -z "$filepath" ]]; then
        continue
    fi

    # Skip if it's a header or separator
    if [[ "$filepath" =~ ^[-#*] ]]; then
        continue
    fi

    # Construct full path
    if [[ "$filepath" = /* ]]; then
        full_path="$filepath"
    else
        full_path="$TARGET_DIR/$filepath"
    fi

    # Check if path is within target directory

    if [[ -e "$full_path" ]]; then
        real_path=$(cd "$(dirname "$full_path")" && pwd)/$(basename "$full_path") || true
        if [[ ! "$real_path" =~ ^"$real_target" ]]; then
            log_violation "Path outside target directory: $filepath"
            ((path_violations+=1))
        fi
    fi
done <<< "$FLAGGED_FILES"

if [[ $path_violations -eq 0 ]]; then
    log_success "All paths are within target directory"
fi

echo ""
echo "=========================================="
echo "Safety Check 4: Symbolic Links"
echo "=========================================="

symlink_violations=0

while IFS= read -r filepath; do
    if [[ -z "$filepath" ]]; then
        continue
    fi

    # Skip headers
    if [[ "$filepath" =~ ^[-#*] ]]; then
        continue
    fi

    # Construct full path
    if [[ "$filepath" = /* ]]; then
        full_path="$filepath"
    else
        full_path="$TARGET_DIR/$filepath"
    fi

    # Check if it's a symbolic link
    if [[ -L "$full_path" ]]; then
        # Get link target
        link_target=$(readlink "$full_path" || true)

        # Check if target is outside project
        if [[ "$link_target" = /* ]] && [[ ! "$link_target" =~ ^"$TARGET_DIR" ]]; then
            log_warning "Symbolic link points outside project: $filepath -> $link_target"
            ((symlink_violations+=1))
        fi
    fi
done <<< "$FLAGGED_FILES"

if [[ $symlink_violations -eq 0 ]]; then
    log_success "No problematic symbolic links detected"
fi

echo ""
echo "=========================================="
echo "Safety Check 5: File Count Reasonableness"
echo "=========================================="

file_count=$(awk 'NF { count++ } END { print count+0 }' <<<"$FLAGGED_FILES")

if [[ $file_count -gt 1000 ]]; then
    log_violation "Excessive file count: $file_count files (threshold: 1000)"
    log_violation "This may indicate a misconfiguration"
elif [[ $file_count -gt 500 ]]; then
    log_warning "High file count: $file_count files (consider reviewing)"
else
    log_success "File count reasonable: $file_count files"
fi

echo ""
echo "=========================================="
echo "Safety Check 6: Security-Sensitive Files"
echo "=========================================="

before=$VIOLATIONS
check_files "Security-sensitive" "${SECURITY_PATTERNS[@]}"
security_issues=$((VIOLATIONS - before))

if [[ $security_issues -eq 0 ]]; then
    log_success "No security-sensitive files detected"
else
    log_warning "Found $security_issues security-sensitive files - review carefully"
fi

echo ""
echo "=========================================="
echo "Safety Check 7: Emergency Stop Conditions"
echo "=========================================="

emergency_stops=0

# Check if .git exists (is this a real project?)
if [[ ! -d "$TARGET_DIR/.git" ]]; then
    log_warning "No .git directory found - might not be a version-controlled project"
fi

# Check if target is root directory
if [[ "$TARGET_DIR" == "/" ]] || [[ "$TARGET_DIR" == "$HOME" ]]; then
    log_violation "EMERGENCY STOP: Target directory is root or home directory!"
    ((emergency_stops+=1))
fi

# Check total size (if du is available)
if command -v du &> /dev/null; then
    total_size_line=$(grep -i "total size\|space.*recover" "$REPORT_PATH" | head -1 || true)

    if grep -qi "GB" <<<"$total_size_line"; then
        size_value=$(grep -oP '\d+\.?\d*(?=\s*GB)' <<<"$total_size_line" | head -1 || echo "0")
        if (( $(echo "$size_value > 10" | bc -l) )); then
            log_warning "Large total size detected: ${size_value}GB - verify this is correct"
        fi
    fi
fi

if [[ $emergency_stops -eq 0 ]]; then
    log_success "No emergency stop conditions detected"
fi

echo ""
echo "=========================================="
echo "Safety Check 8: Project-Specific Rules"
echo "=========================================="

# A matching directory also protects its contents.
# A leading or internal slash anchors a rule to the project root.
matches_cleanupignore() {
    local path=${1#"$real_target"/} rule=$2 anchored=false
    path=${path#./}
    if [[ $rule == */ ]]; then
        if [[ $path != */ && ! -d "$TARGET_DIR/$path" ]]; then
            [[ $path == */* ]] || return 1
            path=${path%/*}
        fi
        rule=${rule%/}
    fi
    path=${path%/}
    if [[ $rule == */* ]]; then
        anchored=true
        rule=${rule#/}
    fi
    # Match one component at a time so * and ? cannot consume a slash.
    while [[ -n $path ]]; do
        # shellcheck disable=SC2254 # Each component is intentionally a glob.
        case "${path%%/*}" in
            ${rule%%/*})
                [[ $rule == */* ]] || return 0
                rule=${rule#*/}
                ;;
            *) [[ $anchored == false ]] || return 1 ;;
        esac
        [[ $path == */* ]] || break
        path=${path#*/}
    done
    return 1
}

# Check for .cleanupignore
if [[ -f "$TARGET_DIR/.cleanupignore" ]]; then
    echo "Found .cleanupignore file - checking custom protections..."

    while IFS= read -r protected_item || [[ -n $protected_item ]]; do
        protected_item=${protected_item%$'\r'}
        if [[ "$protected_item" =~ ^#.*$ ]] || [[ -z "$protected_item" ]]; then
            continue
        fi

        while IFS= read -r filepath; do
            if matches_cleanupignore "$filepath" "$protected_item"; then
                log_violation "Custom protected item found in removal list: $protected_item"
                break
            fi
        done <<< "$FLAGGED_FILES"
    done < "$TARGET_DIR/.cleanupignore"

    log_success "Custom protection rules checked"
else
    echo "No .cleanupignore file found (optional)"
fi

if [[ -f "$TARGET_DIR/.cleanup-safety.yml" ]]; then
    log_success "Custom safety configuration found (.cleanup-safety.yml)"
    echo "  Note: Manual review of custom rules recommended"
else
    echo "No .cleanup-safety.yml file found (optional)"
fi

echo ""
echo "=========================================="
echo "Validation Summary"
echo "=========================================="

echo ""
echo "Results:"
echo "  Violations: $VIOLATIONS"
echo "  Warnings: $WARNINGS"

# Determine exit code
if [[ $emergency_stops -gt 0 ]]; then
    echo ""
    echo -e "${RED}EMERGENCY STOP: Critical safety issue detected!${NC}"
    echo "Cleanup cannot proceed. Please review the violations above."
    exit 5
elif [[ $VIOLATIONS -gt 0 ]]; then
    echo ""
    echo -e "${RED}VALIDATION FAILED: $VIOLATIONS violation(s) detected${NC}"
    echo "Cleanup cannot proceed until violations are resolved."

    if [[ $protected_dir_violations -gt 0 ]]; then
        exit 1
    elif [[ $protected_file_violations -gt 0 ]]; then
        exit 1
    elif [[ $path_violations -gt 0 ]]; then
        exit 2
    elif [[ $symlink_violations -gt 0 ]]; then
        exit 3
    elif [[ $file_count -gt 1000 ]]; then
        exit 4
    else
        exit 1
    fi
elif [[ $WARNINGS -gt 0 ]]; then
    echo ""
    echo -e "${YELLOW}VALIDATION PASSED with $WARNINGS warning(s)${NC}"
    echo "Cleanup can proceed, but review warnings carefully."
    exit 0
else
    echo ""
    echo -e "${GREEN}✓ ALL SAFETY CHECKS PASSED${NC}"
    echo "Cleanup is safe to proceed."
    exit 0
fi
