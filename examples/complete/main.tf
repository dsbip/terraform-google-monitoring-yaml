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

  # The YAML file describing everything to create.
  config_file = "${path.module}/monitoring.yaml"

  # Relative dashboard json_filepath values are resolved from this directory
  # (default: the directory of config_file).
  dashboard_base_dir = path.module

  # Auth tokens of webhook_auth_token channels, keyed "<KEY_ID>/<CHANNEL_ID>".
  # Kept out of the YAML file; set them with e.g.
  #   export TF_VAR_webhook_auth_tokens='{"payments/payments-webhook":"<token>"}'
  webhook_auth_tokens = var.webhook_auth_tokens

  # Name of the URL query parameter that carries the token (default shown).
  webhook_token_query_parameter = "auth_token"

  # Prepend each alert policy's `description` to its documentation.
  include_policy_description_in_documentation = true
}
