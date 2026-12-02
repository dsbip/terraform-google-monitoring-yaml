terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.0, < 9.0"
    }
  }
}

# Credentials come from the environment (gcloud auth application-default login,
# GOOGLE_APPLICATION_CREDENTIALS, ...). Every resource sets its project from
# the YAML file, so no default project is needed.
provider "google" {}

module "monitoring" {
  # Use the repository URL when consuming the module from another repository,
  # e.g. "git::https://github.com/<owner>/<repo>.git?ref=<tag>".
  source = "../.."

  config_file = "${path.module}/monitoring.yaml"
}

output "monitoring" {
  description = "IDs and names of everything the module created."
  value       = module.monitoring
}
