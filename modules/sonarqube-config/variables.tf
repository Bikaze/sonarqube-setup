variable "sonarqube_url" {
  description = "SonarQube base URL including port, e.g. http://1.2.3.4:9000"
  type        = string
}

variable "sonarqube_admin_password" {
  description = "SonarQube admin password."
  type        = string
  sensitive   = true
}

variable "sonar_projects" {
  description = "List of SonarQube projects to provision via Terraform."
  type = list(object({
    name       = string
    key        = string
    visibility = string
  }))
  default = []
}

variable "new_code_period_days" {
  description = "Global new code period in days."
  type        = number
  default     = 30
}

variable "webhook_url" {
  description = "CI/CD webhook URL. Leave empty to skip webhook creation."
  type        = string
  default     = ""
}
