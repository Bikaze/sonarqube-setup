#!/usr/bin/env bash
# =============================================================
# stop.sh — Gracefully stop the EC2 instance
#
# Docker Compose is configured with restart: unless-stopped so
# containers will NOT restart after a stop. PostgreSQL writes a
# clean shutdown checkpoint before the instance powers off.
#
# Usage: ./scripts/stop.sh
# =============================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ui.sh"

print_header "Stopping SonarQube Instance"
require_aws_auth
require_tool "terraform"

# ─────────────────────────────────────────────────────────────
INSTANCE_ID=$(require_tf_output "instance_id")
AWS_REGION=$(terraform output -raw public_ip 2>/dev/null && \
  aws ec2 describe-instances \
    --instance-ids "$INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].Placement.AvailabilityZone' \
    --output text | sed 's/.$//' || echo "eu-west-1")

print_info "Instance ID: $INSTANCE_ID"
echo ""

# ─────────────────────────────────────────────────────────────
print_section "Checking current instance state"

STATE=$(aws ec2 describe-instances \
  --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].State.Name' \
  --output text)

print_info "Current state: $STATE"

if [[ "$STATE" == "stopped" ]]; then
  print_warning "Instance is already stopped. Nothing to do."
  exit 0
fi

if [[ "$STATE" != "running" ]]; then
  fail "Instance is in state '$STATE' — cannot stop. Expected 'running'."
fi

# ─────────────────────────────────────────────────────────────
print_section "Stopping instance"

aws ec2 stop-instances --instance-ids "$INSTANCE_ID" --output text &>/dev/null
print_info "Stop signal sent. Waiting for instance to reach stopped state..."

aws ec2 wait instance-stopped --instance-ids "$INSTANCE_ID" &
spin $! "Waiting for EC2 to stop (PostgreSQL writing checkpoint...)"

print_summary "Instance stopped"
print_info "Instance $INSTANCE_ID is now stopped."
print_info "EBS volumes are preserved. Compute billing has stopped."
print_info "EIP and EBS storage charges continue."
echo ""
print_info "To restart: make start"
print_info "To destroy (with snapshot): make destroy ORG=<org>"
echo ""
