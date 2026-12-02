terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.0, < 9.0"
    }
  }
}

provider "google" {}

module "monitoring" {
  source = "../.."

  config_file = "${path.module}/monitoring.yaml"
}

output "monitored_projects" {
  description = "Metrics-scope links created (ops project <- proc project)."
  value       = module.monitoring.monitored_projects
}

output "alert_policies" {
  description = "Full names of the alert policies."
  value       = { for key, policy in module.monitoring.alert_policies : key => policy.name }
}
