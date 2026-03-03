#!/bin/bash
# =============================================================
# SonarQube EC2 User Data Bootstrap
# Rendered by Terraform templatefile() — do NOT run directly.
# Variables injected: db_password, sonarqube_admin_password,
#   sonarqube_version, postgres_version, restore_from_snapshot
# =============================================================
set -euo pipefail
exec > >(tee /var/log/user_data.log | logger -t user_data -s 2>/dev/console) 2>&1

echo "================================================================"
echo " SonarQube Bootstrap Started: $$(date)"
echo "================================================================"

# ─────────────────────────────────────────────────────────────
# 1. SYSTEM PREREQUISITES
# ─────────────────────────────────────────────────────────────

echo "--- [1/7] Updating system packages..."
dnf update -y --quiet

echo "--- [2/7] Installing Docker..."
dnf install -y docker --quiet
systemctl enable docker
systemctl start docker

# Install Docker Compose v2 plugin
COMPOSE_VERSION="v2.24.0"
mkdir -p /usr/local/lib/docker/cli-plugins
curl -fsSL \
  "https://github.com/docker/compose/releases/download/$${COMPOSE_VERSION}/docker-compose-linux-x86_64" \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

docker --version
docker compose version

# ─────────────────────────────────────────────────────────────
# 2. ELASTICSEARCH KERNEL REQUIREMENTS
# SonarQube embeds Elasticsearch which will NOT start without
# these settings. They must be set before containers launch.
# ─────────────────────────────────────────────────────────────

echo "--- [3/7] Configuring kernel parameters for Elasticsearch..."
sysctl -w vm.max_map_count=524288
sysctl -w fs.file-max=131072

# Persist across reboots
cat >> /etc/sysctl.conf <<'EOF'
vm.max_map_count=524288
fs.file-max=131072
EOF

# Set ulimits
cat >> /etc/security/limits.conf <<'EOF'
*   soft  nofile  131072
*   hard  nofile  131072
*   soft  nproc   8192
*   hard  nproc   8192
EOF

# ─────────────────────────────────────────────────────────────
# 3. WAIT FOR DATA VOLUME
# The EBS volume attachment happens asynchronously. The device
# /dev/xvdf may not be visible immediately at boot. We poll
# until it appears before attempting to format or mount.
# ─────────────────────────────────────────────────────────────

echo "--- [4/7] Waiting for data volume /dev/xvdf to attach..."
WAIT=0
until [[ -b /dev/xvdf ]]; do
  if [[ $$WAIT -ge 120 ]]; then
    echo "ERROR: /dev/xvdf did not appear within 120 seconds. Aborting."
    exit 1
  fi
  echo "  /dev/xvdf not yet available, waiting 5s... (elapsed: $${WAIT}s)"
  sleep 5
  WAIT=$$((WAIT + 5))
done
echo "  /dev/xvdf is available."

# ─────────────────────────────────────────────────────────────
# 4. FORMAT (fresh deploy only) OR SKIP (restore from snapshot)
# ─────────────────────────────────────────────────────────────

echo "--- [5/7] Preparing data volume..."

%{ if restore_from_snapshot }
echo "  Restore mode: skipping mkfs — filesystem already exists on snapshot."
%{ else }
# Check if the volume already has a filesystem (safety: avoid
# re-formatting on EC2 replacement if a stale attachment exists)
if blkid /dev/xvdf &>/dev/null; then
  echo "  Filesystem already present on /dev/xvdf — skipping mkfs."
else
  echo "  Formatting /dev/xvdf as ext4..."
  mkfs -t ext4 /dev/xvdf
fi
%{ endif }

# Mount the volume
mkdir -p /mnt/sonarqube
mount /dev/xvdf /mnt/sonarqube

# Persist in fstab (idempotent - only add if not already present)
if ! grep -q "/dev/xvdf" /etc/fstab; then
  echo "/dev/xvdf   /mnt/sonarqube   ext4   defaults,nofail   0   2" >> /etc/fstab
fi

# Create data subdirectories
mkdir -p /mnt/sonarqube/postgres
mkdir -p /mnt/sonarqube/data
mkdir -p /mnt/sonarqube/extensions
mkdir -p /mnt/sonarqube/logs

# SonarQube container runs as UID 1000; set ownership
chown -R 1000:1000 /mnt/sonarqube/data
chown -R 1000:1000 /mnt/sonarqube/extensions
chown -R 1000:1000 /mnt/sonarqube/logs

echo "  Data volume mounted at /mnt/sonarqube."
df -h /mnt/sonarqube

# ─────────────────────────────────────────────────────────────
# 5. WRITE DOCKER COMPOSE FILE
# All volumes are bind-mounted to /mnt/sonarqube/* so that
# all state lives on the dedicated EBS volume, not the root.
# ─────────────────────────────────────────────────────────────

echo "--- [6/7] Writing Docker Compose configuration..."
mkdir -p /opt/sonarqube

cat > /opt/sonarqube/docker-compose.yml <<'COMPOSE'
version: "3.8"

services:

  sonarqube:
    image: sonarqube:${sonarqube_version}
    container_name: sonarqube
    restart: unless-stopped
    depends_on:
      db:
        condition: service_healthy
    environment:
      SONAR_JDBC_URL: jdbc:postgresql://db:5432/sonarqube
      SONAR_JDBC_USERNAME: sonarqube
      SONAR_JDBC_PASSWORD: ${db_password}
      SONAR_WEB_CONTEXT: /
      SONAR_WEB_PORT: "9000"
      SONAR_ES_BOOTSTRAP_CHECKS_DISABLE: "false"
    ports:
      - "9000:9000"
    volumes:
      - sonarqube_data:/opt/sonarqube/data
      - sonarqube_extensions:/opt/sonarqube/extensions
      - sonarqube_logs:/opt/sonarqube/logs
    ulimits:
      nofile:
        soft: 131072
        hard: 131072
    healthcheck:
      test: ["CMD-SHELL", "curl -sf http://localhost:9000/api/system/status | grep -q '\"status\":\"UP\"'"]
      interval: 30s
      timeout: 10s
      retries: 20
      start_period: 2m

  db:
    image: postgres:${postgres_version}
    container_name: sonarqube_db
    restart: unless-stopped
    environment:
      POSTGRES_USER: sonarqube
      POSTGRES_PASSWORD: ${db_password}
      POSTGRES_DB: sonarqube
    volumes:
      - sonarqube_db:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U sonarqube -d sonarqube"]
      interval: 10s
      timeout: 5s
      retries: 10
      start_period: 30s

volumes:
  sonarqube_data:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /mnt/sonarqube/data

  sonarqube_extensions:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /mnt/sonarqube/extensions

  sonarqube_logs:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /mnt/sonarqube/logs

  sonarqube_db:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /mnt/sonarqube/postgres
COMPOSE

# ─────────────────────────────────────────────────────────────
# 6. LAUNCH SONARQUBE
# ─────────────────────────────────────────────────────────────

echo "--- [7/7] Starting SonarQube via Docker Compose..."
cd /opt/sonarqube
docker compose up -d

echo ""
echo "================================================================"
echo " Bootstrap complete: $$(date)"
echo " Containers started. SonarQube is initialising..."
echo " Tail logs: docker compose -f /opt/sonarqube/docker-compose.yml logs -f"
echo "================================================================"
