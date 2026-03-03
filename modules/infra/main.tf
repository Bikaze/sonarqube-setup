# ─────────────────────────────────────────────────────────────
# DATA: DEFAULT VPC
# ─────────────────────────────────────────────────────────────

data "aws_vpc" "default" {
  default = true
}

# ─────────────────────────────────────────────────────────────
# SNAPSHOT LOOKUP (restore path only)
#
# Finds the most recent EBS snapshot tagged with
# sonarqube-backup=true. Only evaluated when
# var.restore_from_snapshot = true.
# ─────────────────────────────────────────────────────────────

data "aws_ebs_snapshot" "latest" {
  count       = var.restore_from_snapshot ? 1 : 0
  most_recent = true

  filter {
    name   = "tag:Name"
    values = ["sonarqube-data"]
  }

  filter {
    name   = "tag:sonarqube-backup"
    values = ["true"]
  }
}

# ─────────────────────────────────────────────────────────────
# SECURITY GROUP
# ─────────────────────────────────────────────────────────────

resource "aws_security_group" "sonarqube" {
  name        = "${var.project_name}-sg"
  description = "SonarQube: allow web UI (9000) and SSH (22)"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "SonarQube Web UI"
    from_port   = 9000
    to_port     = 9000
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-sg"
  }
}

# ─────────────────────────────────────────────────────────────
# EC2 INSTANCE
#
# Root block device is intentionally small — OS, Docker engine,
# and image cache only. All persistent data lives on the
# separate EBS data volume mounted at /mnt/sonarqube.
# ─────────────────────────────────────────────────────────────

resource "aws_instance" "sonarqube" {
  ami                    = var.ami_id
  instance_type          = var.instance_type
  key_name               = var.key_pair_name
  vpc_security_group_ids = [aws_security_group.sonarqube.id]

  root_block_device {
    volume_size           = var.root_volume_size_gb
    volume_type           = "gp3"
    delete_on_termination = true

    tags = {
      Name = "${var.project_name}-root"
    }
  }

  user_data = templatefile("${path.module}/user_data.sh.tpl", {
    db_password              = var.db_password
    sonarqube_admin_password = var.sonarqube_admin_password
    sonarqube_version        = var.sonarqube_version
    postgres_version         = var.postgres_version
    restore_from_snapshot    = var.restore_from_snapshot
  })

  # Force EC2 replacement if user_data changes (e.g., version bump)
  user_data_replace_on_change = true

  tags = {
    Name = "${var.project_name}-server"
  }
}

# ─────────────────────────────────────────────────────────────
# ELASTIC IP
#
# Stable public IP that persists across stop/start cycles.
# Released on terraform destroy (no charge while unallocated).
# Re-allocated and re-associated on terraform apply.
# SONAR_HOST_URL org variable is updated by post-apply.sh after
# every apply, so callers always have the current URL.
# ─────────────────────────────────────────────────────────────

resource "aws_eip" "sonarqube" {
  domain = "vpc"

  tags = {
    Name = "${var.project_name}-eip"
  }
}

resource "aws_eip_association" "sonarqube" {
  instance_id   = aws_instance.sonarqube.id
  allocation_id = aws_eip.sonarqube.id
}

# ─────────────────────────────────────────────────────────────
# EBS DATA VOLUME (100 GB)
#
# Holds everything persistent:
#   /mnt/sonarqube/postgres    ← PostgreSQL data files
#   /mnt/sonarqube/data        ← SonarQube analyses + config
#   /mnt/sonarqube/extensions  ← SonarQube plugins
#   /mnt/sonarqube/logs        ← SonarQube logs
#
# On fresh deploy: blank volume, user_data formats it (mkfs).
# On restore:      snapshot_id is set, user_data skips mkfs.
#
# skip_destroy = true on the attachment prevents Terraform from
# detaching the volume before the destroy-time snapshot fires.
# ─────────────────────────────────────────────────────────────

resource "aws_ebs_volume" "data" {
  availability_zone = aws_instance.sonarqube.availability_zone
  size              = var.data_volume_size_gb
  type              = "gp3"

  # Conditionally restore from the latest snapshot
  snapshot_id = var.restore_from_snapshot ? data.aws_ebs_snapshot.latest[0].id : null

  tags = {
    Name              = "${var.project_name}-data-volume"
    "sonarqube-backup" = "true"
  }
}

resource "aws_volume_attachment" "data" {
  device_name  = "/dev/xvdf"
  volume_id    = aws_ebs_volume.data.id
  instance_id  = aws_instance.sonarqube.id
  # skip_destroy = false (default): Terraform sends a real DetachVolume API
  # call before deleting the EBS volume. This is required — AWS refuses to
  # delete an attached volume. The snapshot_before_destroy provisioner still
  # fires first because it has depends_on = [aws_volume_attachment.data].
  skip_destroy = false
}

# ─────────────────────────────────────────────────────────────
# SNAPSHOT BEFORE DESTROY
#
# This resource stores the volume ID in its state via `input`.
# The destroy-time local-exec provisioner reads it as self.input
# and calls aws ec2 create-snapshot, then waits for completion.
#
# IMPORTANT: the Makefile's `destroy` target stops the EC2
# instance BEFORE running terraform destroy, ensuring PostgreSQL
# writes a clean shutdown checkpoint. This makes the snapshot
# application-consistent, not just crash-consistent.
#
# CRITICAL OPERATIONAL RULE:
# Never delete this resource block from the .tf files before
# running terraform destroy. If you want to remove it, set
# count = 0, run terraform apply first (the destroy provisioner
# fires), then remove the block. Skipping this step means no
# snapshot is taken silently.
# ─────────────────────────────────────────────────────────────

resource "terraform_data" "snapshot_before_destroy" {
  # Store "volume-id:region" together so both are accessible via self.input
  # during the destroy phase (destroy provisioners cannot reference var.*)
  input            = "${aws_ebs_volume.data.id}:${var.aws_region}"
  triggers_replace = [aws_ebs_volume.data.id]

  provisioner "local-exec" {
    when    = destroy
    command = <<-EOT
      PACKED="${self.input}"
      VOLUME_ID=$(echo "$PACKED" | cut -d: -f1)
      REGION=$(echo "$PACKED" | cut -d: -f2)
      echo ""
      echo "Initiating EBS snapshot for volume $VOLUME_ID..."
      SNAP_ID=$(aws ec2 create-snapshot \
        --volume-id "$VOLUME_ID" \
        --description "sonarqube pre-destroy $(date '+%Y-%m-%d %H:%M:%S')" \
        --tag-specifications \
          "ResourceType=snapshot,Tags=[{Key=Name,Value=sonarqube-data},{Key=sonarqube-backup,Value=true}]" \
        --query "SnapshotId" \
        --output text \
        --region "$REGION")
      echo "  Snapshot initiated: $SNAP_ID"
      echo "  Waiting for snapshot to complete (this may take a few minutes)..."
      aws ec2 wait snapshot-completed \
        --snapshot-ids "$SNAP_ID" \
        --region "$REGION"
      echo "Snapshot completed: $SNAP_ID"
      echo "  Tagged Name=sonarqube-data, sonarqube-backup=true"
      echo "  Use 'make restore' to recreate infra from this snapshot."
    EOT
  }

  depends_on = [aws_volume_attachment.data]
}
