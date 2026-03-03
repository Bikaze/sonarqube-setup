output "sonarqube_url" {
  description = "SonarQube web UI URL."
  value       = module.infra.sonarqube_url
}

output "public_ip" {
  description = "Elastic IP address of the SonarQube server."
  value       = module.infra.public_ip
}

output "instance_id" {
  description = "EC2 instance ID — used by Makefile stop/start/snapshot targets."
  value       = module.infra.instance_id
}

output "data_volume_id" {
  description = "EBS data volume ID — used by Makefile snapshot target."
  value       = module.infra.data_volume_id
}

output "ssh_command" {
  description = "Ready-to-use SSH command for the server."
  value       = "ssh -i ~/.ssh/${var.key_pair_name}.pem ec2-user@${module.infra.public_ip}"
}

output "sonar_ci_token" {
  description = "Global Analysis token for the sonar-ci service account. Store as GitHub org secret SONAR_TOKEN."
  value       = module.sonarqube_config.sonar_ci_token
  sensitive   = true
}

output "created_projects" {
  description = "SonarQube projects managed by Terraform."
  value       = module.sonarqube_config.created_projects
}

output "admin_credentials" {
  description = "SonarQube admin login credentials."
  value = {
    url      = module.infra.sonarqube_url
    username = "admin"
    password = var.sonarqube_admin_password
  }
  sensitive = true
}
