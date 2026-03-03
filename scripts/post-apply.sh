#!/usr/bin/env bash
# =============================================================
# post-apply.sh — Sync Terraform outputs to GitHub org
#
# Reads sonar_ci_token and sonarqube_url from terraform output
# and writes them to GitHub as an org-level secret and variable.
#
# Usage: ./scripts/post-apply.sh <org-name>
# =============================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ui.sh"

# ─────────────────────────────────────────────────────────────
# ARGS
# ─────────────────────────────────────────────────────────────

ORG="${1:-}"
if [[ -z "$ORG" ]]; then
  fail "GitHub org name is required. Usage: ./scripts/post-apply.sh <org-name>"
fi

VISIBILITY="${SONAR_REPO_VISIBILITY:-all}"

# ─────────────────────────────────────────────────────────────
# PREFLIGHT
# ─────────────────────────────────────────────────────────────

print_header "GitHub Org Sync"

require_tool "terraform"
require_gh_auth

print_info "Org:        $ORG"
print_info "Visibility: $VISIBILITY"
echo ""

# ─────────────────────────────────────────────────────────────
# READ TERRAFORM OUTPUTS
# ─────────────────────────────────────────────────────────────

print_section "Reading Terraform outputs"

SONAR_URL=$(require_tf_output "sonarqube_url")
print_info "SonarQube URL: $SONAR_URL"

SONAR_TOKEN=$(terraform output -raw sonar_ci_token 2>/dev/null) || \
  fail "Could not read sonar_ci_token. Run 'make deploy' first."

print_success "Outputs read successfully."

# ─────────────────────────────────────────────────────────────
# SET GITHUB ORG SECRET: SONAR_TOKEN
# ─────────────────────────────────────────────────────────────

print_section "Setting GitHub org secret: SONAR_TOKEN"

gh secret set SONAR_TOKEN \
  --org "$ORG" \
  --body "$SONAR_TOKEN" \
  --visibility "$VISIBILITY" &
spin $! "Writing SONAR_TOKEN to org secrets"

# ─────────────────────────────────────────────────────────────
# SET GITHUB ORG VARIABLE: SONAR_HOST_URL
# ─────────────────────────────────────────────────────────────

print_section "Setting GitHub org variable: SONAR_HOST_URL"

gh variable set SONAR_HOST_URL \
  --org "$ORG" \
  --body "$SONAR_URL" \
  --visibility "$VISIBILITY" &
spin $! "Writing SONAR_HOST_URL to org variables"

# ─────────────────────────────────────────────────────────────
# SUMMARY
# ─────────────────────────────────────────────────────────────

print_summary "GitHub org sync complete"
print_info "Org secret  SONAR_TOKEN    → set  (${VISIBILITY} repos)"
print_info "Org variable SONAR_HOST_URL → $SONAR_URL"
echo ""
print_info "Callers can now use: secrets: inherit in reusable workflows."
echo ""
