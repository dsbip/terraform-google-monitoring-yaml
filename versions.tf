terraform {
  # terraform_data and strcontains() need Terraform 1.5. Running the module's
  # own test suite (tests/*.tftest.hcl, mock providers) needs Terraform 1.7+.
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.0, < 9.0"
    }
  }
}
