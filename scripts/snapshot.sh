#!/usr/bin/env bash
# =============================================================
# snapshot.sh — Ad-hoc snapshot without destroying infra
#
# Stops the instance → waits for PostgreSQL graceful shutdown
# → takes an application-consistent EBS snapshot → waits for
# completion → restarts the instance.
#
# Use this for manual backups at any point in time, independent
# of the destroy/restore lifecycle.
#
# Usage: ./scripts/snapshot.sh
# =============================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ui.sh"

print_header "Ad-hoc EBS Snapshot"
require_aws_auth
require_tool "terraform"

# ─────────────────────────────────────────────────────────────
INSTANCE_ID=$(require_tf_output "instance_id")
VOLUME_ID=$(require_tf_output "data_volume_id")
TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')

print_info "Instance:  $INSTANCE_ID"
print_info "Volume:    $VOLUME_ID"
print_info "Timestamp: $TIMESTAMP"
echo ""

# ─────────────────────────────────────────────────────────────
print_section "Step 1/4 — Stop instance"
print_info "Stopping EC2 to ensure PostgreSQL writes a clean checkpoint..."
"$SCRIPT_DIR/stop.sh"

# ─────────────────────────────────────────────────────────────
print_section "Step 2/4 — Create snapshot"

SNAP_ID=$(aws ec2 create-snapshot \
  --volume-id "$VOLUME_ID" \
  --description "sonarqube ad-hoc snapshot ${TIMESTAMP}" \
  --tag-specifications \
    "ResourceType=snapshot,Tags=[{Key=Name,Value=sonarqube-data},{Key=sonarqube-backup,Value=true},{Key=Type,Value=adhoc}]" \
  --query 'SnapshotId' \
  --output text)

print_info "Snapshot initiated: $SNAP_ID"
print_info "Waiting for snapshot to complete..."

aws ec2 wait snapshot-completed --snapshot-ids "$SNAP_ID" &
spin $! "Snapshot completing (this may take a few minutes)"

print_success "Snapshot completed: $SNAP_ID"

# ─────────────────────────────────────────────────────────────
print_section "Step 3/4 — Start instance"

aws ec2 start-instances --instance-ids "$INSTANCE_ID" --output text &>/dev/null
aws ec2 wait instance-running --instance-ids "$INSTANCE_ID" &
spin $! "Restarting EC2 instance"

print_success "Instance running."

# ─────────────────────────────────────────────────────────────
print_section "Step 4/4 — Summary"

print_summary "Snapshot complete"
print_info "Snapshot ID: $SNAP_ID"
print_info "Volume:      $VOLUME_ID"
print_info "Timestamp:   $TIMESTAMP"
echo ""
print_info "SonarQube will be available in ~2-3 minutes as containers restart."
print_info "To restore from this snapshot: make restore ORG=<org>"
echo ""
