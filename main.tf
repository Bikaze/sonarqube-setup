# ─────────────────────────────────────────────────────────────
# AWS PROVIDER
# ─────────────────────────────────────────────────────────────

provider "aws" {
  region = var.aws_region
}

# ─────────────────────────────────────────────────────────────
# SONARQUBE PROVIDER
#
# host is wired directly to the Elastic IP from module.infra.
#
# installed_version is MANDATORY — without it, Terraform calls
# the SonarQube API during `terraform plan` to probe the server
# version. Since the EC2 instance doesn't exist at plan time,
# the plan fails. Setting installed_version skips that probe.
# ─────────────────────────────────────────────────────────────

provider "sonarqube" {
  host               = module.infra.sonarqube_url
  user               = "admin"
  pass               = var.sonarqube_admin_password
  installed_version  = var.sonarqube_installed_version
  installed_edition  = "community"
}

# ─────────────────────────────────────────────────────────────
# MODULE: INFRA
# Provisions all AWS resources: EC2, EBS ×2, SG, EIP, snapshot
# ─────────────────────────────────────────────────────────────

module "infra" {
  source = "./modules/infra"

  project_name          = var.project_name
  aws_region            = var.aws_region
  ami_id                = var.ami_id
  instance_type         = var.instance_type
  key_pair_name         = var.key_pair_name
  allowed_cidr_blocks   = var.allowed_cidr_blocks
  root_volume_size_gb   = var.root_volume_size_gb
  data_volume_size_gb   = var.data_volume_size_gb
  restore_from_snapshot = var.restore_from_snapshot
  sonarqube_version     = var.sonarqube_version
  postgres_version      = var.postgres_version
  db_password           = var.db_password
  sonarqube_admin_password = var.sonarqube_admin_password
}

# ─────────────────────────────────────────────────────────────
# BOOT WAIT
#
# user_data runs system updates + Docker install + container
# ─────────────────────────────────────────────────────────────
# HEALTH CHECK GATE
#
# Polls GET /api/system/status every 15s, fails after 5 minutes
# (20 attempts × 15s = 300s). The postcondition checks the
# actual JSON body — SonarQube returns 200 with status=STARTING
# while Elasticsearch initialises; we only pass when status=UP.
#
# All sonarqube_* resources in module.sonarqube_config carry an
# implicit dependency on this data source via depends_on on the
# module call — they cannot run until this passes.
# ─────────────────────────────────────────────────────────────

data "http" "sonarqube_health" {
  url = "${module.infra.sonarqube_url}/api/system/status"

  retry {
    attempts     = 20
    min_delay_ms = 15000
    max_delay_ms = 15000
  }

  lifecycle {
    postcondition {
      condition     = jsondecode(self.response_body).status == "UP"
      error_message = "SonarQube did not reach status=UP in time. Last response: ${self.response_body}"
    }
  }

  depends_on = [module.infra]
}

# ─────────────────────────────────────────────────────────────
# MODULE: SONARQUBE CONFIGURATION
# Configures the server via jdamata/sonarqube provider after
# the health gate confirms SonarQube is fully initialised.
# ─────────────────────────────────────────────────────────────

module "sonarqube_config" {
  source = "./modules/sonarqube-config"

  sonarqube_url            = module.infra.sonarqube_url
  sonarqube_admin_password = var.sonarqube_admin_password
  sonar_projects           = var.sonar_projects
  new_code_period_days     = var.new_code_period_days
  webhook_url              = var.webhook_url

  depends_on = [data.http.sonarqube_health]
}
