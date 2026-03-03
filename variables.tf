# ─────────────────────────────────────────────────────────────
# AWS
# ─────────────────────────────────────────────────────────────

variable "aws_region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "eu-west-1"
}

variable "ami_id" {
  description = "Amazon Linux 2023 AMI ID. Update if you change region."
  type        = string
  default     = "ami-09c20105c9b62f893" # Amazon Linux 2023 (kernel 6.1) — eu-west-1
}

variable "instance_type" {
  description = "EC2 instance type. t3.medium = 2 vCPU / 4 GB RAM."
  type        = string
  default     = "t3.medium"
}

variable "key_pair_name" {
  description = "Name of the existing EC2 key pair for SSH access."
  type        = string
  default     = "bkz-002-work"
}

variable "allowed_cidr_blocks" {
  description = "CIDR blocks allowed access on port 9000 and 22. Restrict in production."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

# ─────────────────────────────────────────────────────────────
# STORAGE
# ─────────────────────────────────────────────────────────────

variable "root_volume_size_gb" {
  description = "Root EBS volume size in GB. Holds OS + Docker engine only — keep small."
  type        = number
  default     = 20
}

variable "data_volume_size_gb" {
  description = "Dedicated data EBS volume size in GB. Holds all SonarQube + PostgreSQL data."
  type        = number
  default     = 100
}

variable "restore_from_snapshot" {
  description = "Set to true to restore the data volume from the latest sonarqube-data snapshot."
  type        = bool
  default     = false
}

# ─────────────────────────────────────────────────────────────
# SONARQUBE
# ─────────────────────────────────────────────────────────────

variable "sonarqube_version" {
  description = "SonarQube Community Edition Docker image tag."
  type        = string
  default     = "10.4-community"
}

variable "postgres_version" {
  description = "PostgreSQL Docker image tag."
  type        = string
  default     = "15-alpine"
}

variable "sonarqube_admin_password" {
  description = "Password for the SonarQube admin account."
  type        = string
  sensitive   = true
  default     = "SonarAdmin123!"
}

variable "db_password" {
  description = "PostgreSQL database password for the sonarqube user."
  type        = string
  sensitive   = true
  default     = "SonarDB123!"
}

variable "sonarqube_installed_version" {
  description = "Exact SonarQube version installed. Passed to provider to skip API probe at plan time."
  type        = string
  default     = "10.4"
}

variable "new_code_period_days" {
  description = "Global new code period in days (used when no version tag is set)."
  type        = number
  default     = 30
}

variable "webhook_url" {
  description = "Optional CI/CD webhook URL. SonarQube will POST analysis results here. Leave empty to skip."
  type        = string
  default     = ""
}

# ─────────────────────────────────────────────────────────────
# PROJECTS
# ─────────────────────────────────────────────────────────────

variable "sonar_projects" {
  description = "List of SonarQube projects to pre-provision. CI pipelines also auto-register on first scan."
  type = list(object({
    name       = string
    key        = string
    visibility = string
  }))
  default = []
}

# ─────────────────────────────────────────────────────────────
# NAMING
# ─────────────────────────────────────────────────────────────

variable "project_name" {
  description = "Prefix applied to all AWS resource names and tags."
  type        = string
  default     = "sonarqube"
}
