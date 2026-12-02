# -----------------------------------------------------------------------------
# Parse, normalize and validate the YAML file. The submodule is pure data: it
# creates no resources, it only turns the YAML into typed collections and a
# list of validation errors.
# -----------------------------------------------------------------------------
module "config" {
  source = "./modules/config"

  config_file                                 = var.config_file
  dashboard_base_dir                          = var.dashboard_base_dir
  webhook_auth_token_keys                     = nonsensitive(toset(keys(var.webhook_auth_tokens)))
  webhook_token_query_parameter               = var.webhook_token_query_parameter
  include_policy_description_in_documentation = var.include_policy_description_in_documentation
}

# -----------------------------------------------------------------------------
# Validation gate. Every resource of this module depends on it, so an invalid
# YAML file stops the plan right here with a single message that lists every
# problem (with its YAML path) before any Google Cloud resource is evaluated.
# -----------------------------------------------------------------------------
resource "terraform_data" "config_validation" {
  lifecycle {
    precondition {
      condition = length(module.config.errors) == 0
      error_message = format(
        "The monitoring configuration in %q is invalid (%d problem(s)):\n  - %s",
        var.config_file,
        length(module.config.errors),
        join("\n  - ", module.config.errors),
      )
    }
  }
}

locals {
  # Webhook auth tokens: the webhook_auth_tokens variable wins over auth_token
  # values written in the YAML file. Both sources are sensitive.
  webhook_auth_tokens = merge(module.config.webhook_auth_tokens, var.webhook_auth_tokens)

  # A "webhook with token authentication" channel (type webhook_tokenauth)
  # receives its token as a query parameter of the webhook URL.
  webhook_labels = {
    for key, channel in module.config.notification_channels : key => {
      url = format(
        "%s%s%s=%s",
        channel.webhook_url,
        strcontains(channel.webhook_url, "?") ? "&" : "?",
        var.webhook_token_query_parameter,
        urlencode(try(local.webhook_auth_tokens[key], "")),
      )
    }
    if channel.type == "webhook_auth_token" && channel.webhook_url != null
  }
}
