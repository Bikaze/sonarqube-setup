output "sonar_ci_token" {
  description = "Global Analysis token for sonar-ci service account. Store as GitHub org secret SONAR_TOKEN."
  value       = sonarqube_user_token.sonar_ci.token
  sensitive   = true
}

output "created_projects" {
  description = "Map of project key => project name for all Terraform-managed projects."
  value       = { for k, v in sonarqube_project.projects : k => v.name }
}

output "quality_gate_name" {
  description = "Name of the custom quality gate set as default."
  value       = sonarqube_qualitygate.production.name
}
