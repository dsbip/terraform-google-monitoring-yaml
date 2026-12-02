# Credentials come from the environment; in the pipeline ../scripts/ci-env.sh
# sets them up. Every resource takes its project from monitoring.yaml, so the
# provider needs no default project.
provider "google" {}

module "monitoring" {
  # The module at the root of this repository. If this folder is moved to a
  # repository of its own, point at the module's repository instead, e.g.
  #   source = "git::https://gitlab.example.com/<group>/<module-project>.git?ref=v1.0.0"
  source = "../.."

  # Everything to create is described in this file.
  config_file = "${path.module}/monitoring.yaml"

  # Tokens of webhook_auth_token channels, from the TF_VAR_webhook_auth_tokens
  # CI/CD variable, so they never have to be written into monitoring.yaml.
  webhook_auth_tokens = var.webhook_auth_tokens
}
