#!/usr/bin/env bash
# =============================================================
# destroy.sh — Gracefully stop instance, then terraform destroy
#
# The stop-before-destroy is critical: it lets PostgreSQL write
# a clean shutdown checkpoint so the snapshot is
# application-consistent, not just crash-consistent.
#
# The terraform_data.snapshot_before_destroy provisioner fires
# automatically during terraform destroy — it calls
# aws ec2 create-snapshot and waits for completion before the
# EBS volume is deleted.
#
# Usage: ./scripts/destroy.sh <org-name>
# =============================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ui.sh"

ORG="${1:-}"
if [[ -z "$ORG" ]]; then
  fail "GitHub org name is required. Usage: make destroy ORG=<org-name>"
fi

print_header "SonarQube Destroy"
require_aws_auth
require_tool "terraform"

print_warning "This will DESTROY all AWS infrastructure."
print_warning "A snapshot of the data volume will be taken first."
print_warning "The snapshot can be used with 'make restore ORG=${ORG}' to recover."
echo ""

# Prompt for confirmation
read -r -p "   Type 'yes' to continue: " CONFIRM
if [[ "$CONFIRM" != "yes" ]]; then
  print_info "Aborted."
  exit 0
fi
echo ""

# ─────────────────────────────────────────────────────────────
print_section "Step 1/3 — Stop EC2 instance"
print_info "Stopping instance so PostgreSQL writes a clean checkpoint..."
"$SCRIPT_DIR/stop.sh"

# ─────────────────────────────────────────────────────────────
print_section "Step 2/3 — Terraform Destroy"
print_info "Terraform will snapshot the data volume before deleting it."
print_info "The snapshot step may take 2–5 minutes. Please wait."
echo ""

run_step "Destroying infrastructure (snapshot fires automatically)" \
  terraform destroy -auto-approve -input=false

# ─────────────────────────────────────────────────────────────
print_section "Step 3/3 — Clearing GitHub org variable"
print_info "Clearing SONAR_HOST_URL since the instance no longer exists..."

if gh auth status &>/dev/null 2>&1; then
  gh variable delete SONAR_HOST_URL --org "$ORG" 2>/dev/null || \
    print_warning "SONAR_HOST_URL variable not found — already cleared."
  print_success "SONAR_HOST_URL cleared."
else
  print_warning "gh CLI not authenticated — SONAR_HOST_URL not cleared. Do it manually."
fi

print_summary "Destroy complete"
print_info "All AWS resources have been destroyed."
print_info "The EBS snapshot is available in AWS Console → EC2 → Snapshots."
print_info "  Filter by tag: sonarqube-backup = true"
echo ""
print_info "To restore from snapshot: make restore ORG=${ORG}"
echo ""
