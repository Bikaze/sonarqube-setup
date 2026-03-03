variable "project_name" {
  description = "Prefix for all resource names and tags."
  type        = string
}

variable "aws_region" {
  description = "AWS region."
  type        = string
}

variable "ami_id" {
  description = "Amazon Linux 2023 AMI ID."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type."
  type        = string
}

variable "key_pair_name" {
  description = "EC2 key pair name for SSH access."
  type        = string
}

variable "allowed_cidr_blocks" {
  description = "CIDR blocks allowed on ports 9000 and 22."
  type        = list(string)
}

variable "root_volume_size_gb" {
  description = "Root EBS volume size (GB). OS + Docker only."
  type        = number
}

variable "data_volume_size_gb" {
  description = "Data EBS volume size (GB). All persistent state."
  type        = number
}

variable "restore_from_snapshot" {
  description = "Restore data volume from latest sonarqube-data snapshot."
  type        = bool
  default     = false
}

variable "sonarqube_version" {
  description = "SonarQube Docker image tag."
  type        = string
}

variable "postgres_version" {
  description = "PostgreSQL Docker image tag."
  type        = string
}

variable "db_password" {
  description = "PostgreSQL password for the sonarqube user."
  type        = string
  sensitive   = true
}

variable "sonarqube_admin_password" {
  description = "SonarQube admin password."
  type        = string
  sensitive   = true
}
