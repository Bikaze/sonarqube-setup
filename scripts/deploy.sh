#!/usr/bin/env bash
# =============================================================
# deploy.sh — Full terraform apply + GitHub org sync
#
# Usage: ./scripts/deploy.sh <org-name>
# =============================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ui.sh"

ORG="${1:-}"
if [[ -z "$ORG" ]]; then
  fail "GitHub org name is required. Usage: make deploy ORG=<org-name>"
fi

print_header "SonarQube Deploy"
require_tool "terraform"
require_aws_auth

# ─────────────────────────────────────────────────────────────
print_section "Terraform Init"
run_step "Initialising Terraform providers" terraform init -upgrade

# ─────────────────────────────────────────────────────────────
print_section "Terraform Plan"
run_step "Generating execution plan" terraform plan -out=.tfplan -input=false

# ─────────────────────────────────────────────────────────────
print_section "Terraform Apply"
print_warning "This will provision AWS resources. Costs will accrue."
echo ""
run_step "Provisioning infrastructure (EC2, EBS, EIP, SG)" \
  terraform apply -input=false .tfplan

rm -f .tfplan

# ─────────────────────────────────────────────────────────────
print_section "SonarQube Health"
print_info "Terraform's http health gate already confirmed status=UP."
print_info "SonarQube is ready at: $(terraform output -raw sonarqube_url)"

# ─────────────────────────────────────────────────────────────
print_section "GitHub Sync"
"$SCRIPT_DIR/post-apply.sh" "$ORG"

print_summary "Deployment complete"
print_info "URL:     $(terraform output -raw sonarqube_url)"
print_info "SSH:     $(terraform output -raw ssh_command)"
print_info ""
print_info "Repo callers: add  secrets: inherit  and  uses: org/shared-workflows/..."
echo ""
