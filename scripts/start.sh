#!/usr/bin/env bash
# =============================================================
# start.sh — Start a stopped EC2 instance and re-sync GitHub
#
# Usage: ./scripts/start.sh <org-name>
# =============================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ui.sh"

ORG="${1:-}"
if [[ -z "$ORG" ]]; then
  fail "GitHub org name is required. Usage: make start ORG=<org-name>"
fi

print_header "Starting SonarQube Instance"
require_aws_auth
require_tool "terraform"

# ─────────────────────────────────────────────────────────────
INSTANCE_ID=$(require_tf_output "instance_id")
print_info "Instance ID: $INSTANCE_ID"
echo ""

# ─────────────────────────────────────────────────────────────
print_section "Checking current instance state"

STATE=$(aws ec2 describe-instances \
  --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].State.Name' \
  --output text)

print_info "Current state: $STATE"

if [[ "$STATE" == "running" ]]; then
  print_warning "Instance is already running."
else
  # ─────────────────────────────────────────────────────────────
  print_section "Starting instance"

  aws ec2 start-instances --instance-ids "$INSTANCE_ID" --output text &>/dev/null
  print_info "Start signal sent. Waiting for instance to reach running state..."

  aws ec2 wait instance-running --instance-ids "$INSTANCE_ID" &
  spin $! "Waiting for EC2 to enter running state"
fi

# ─────────────────────────────────────────────────────────────
# The Elastic IP is already associated — URL is stable.
# But we still run post-apply.sh to keep GitHub in sync
# and to confirm the outputs are current.
print_section "Syncing GitHub org"
"$SCRIPT_DIR/post-apply.sh" "$ORG"

SONAR_URL=$(terraform output -raw sonarqube_url)

print_summary "Instance started"
print_info "SonarQube will be ready in ~3-5 minutes as containers start."
print_info "URL: $SONAR_URL"
echo ""
print_info "Watch startup logs: make logs"
echo ""
