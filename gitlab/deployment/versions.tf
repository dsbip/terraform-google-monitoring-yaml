terraform {
  # The YAML check in tests/ uses a mocked provider, which needs Terraform 1.7+.
  required_version = ">= 1.7.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.0, < 9.0"
    }
  }

  # GitLab-managed Terraform state. The address, the lock settings and the
  # credentials come from TF_HTTP_* environment variables, which
  # ../scripts/ci-env.sh sets in the pipeline, so nothing here is tied to one
  # GitLab project. To keep the state in a Cloud Storage bucket instead, see
  # "Keep the state in Cloud Storage" in ../README.md.
  backend "http" {}
}
