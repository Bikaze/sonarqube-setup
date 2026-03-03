terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }

    sonarqube = {
      source  = "jdamata/sonarqube"
      version = "~> 0.16"
    }

    http = {
      source  = "hashicorp/http"
      version = "~> 3.4"
    }
  }
}
