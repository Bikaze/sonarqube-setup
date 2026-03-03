#!/usr/bin/env bash
# =============================================================
# restore.sh — Restore infra from the latest sonarqube-data snapshot
#
# Sets restore_from_snapshot=true so Terraform creates the data
# volume from the latest EBS snapshot tagged sonarqube-backup=true.
# The user_data script detects the existing filesystem and skips
# mkfs — all data from the snapshot is immediately available.
#
# Usage: ./scripts/restore.sh <org-name>
# =============================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ui.sh"

ORG="${1:-}"
if [[ -z "$ORG" ]]; then
  fail "GitHub org name is required. Usage: make restore ORG=<org-name>"
fi

print_header "SonarQube Restore from Snapshot"
require_aws_auth
require_tool "terraform"

# ─────────────────────────────────────────────────────────────
print_section "Locating latest snapshot"

SNAP_ID=$(aws ec2 describe-snapshots \
  --filters "Name=tag:Name,Values=sonarqube-data" \
            "Name=tag:sonarqube-backup,Values=true" \
  --query 'sort_by(Snapshots, &StartTime)[-1].SnapshotId' \
  --output text 2>/dev/null)

if [[ -z "$SNAP_ID" || "$SNAP_ID" == "None" ]]; then
  fail "No snapshot found with tag Name=sonarqube-data and sonarqube-backup=true."
fi

SNAP_DATE=$(aws ec2 describe-snapshots \
  --snapshot-ids "$SNAP_ID" \
  --query 'Snapshots[0].StartTime' \
  --output text)

print_info "Found snapshot: $SNAP_ID"
print_info "Snapshot date: $SNAP_DATE"
echo ""

# ─────────────────────────────────────────────────────────────
print_section "Terraform Init"
run_step "Initialising Terraform providers" terraform init -upgrade

# ─────────────────────────────────────────────────────────────
print_section "Terraform Apply (restore mode)"
print_info "restore_from_snapshot=true — data volume created from snapshot $SNAP_ID"
echo ""

run_step "Provisioning infrastructure from snapshot" \
  terraform apply \
    -var="restore_from_snapshot=true" \
    -auto-approve \
    -input=false

# ─────────────────────────────────────────────────────────────
print_section "GitHub Sync"
"$SCRIPT_DIR/post-apply.sh" "$ORG"

print_summary "Restore complete"
print_info "Instance is running. SonarQube will be ready in ~3-5 minutes."
print_info "All projects, analyses, and settings restored from snapshot."
print_info "URL: $(terraform output -raw sonarqube_url)"
echo ""
