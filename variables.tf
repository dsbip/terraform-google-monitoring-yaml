variable "config_file" {
  description = "Path to the YAML file that defines the monitoring resources. See structure.yaml for the format and examples/ for fully commented samples. Usually \"$${path.module}/monitoring.yaml\"."
  type        = string
  nullable    = false

  validation {
    condition     = try(fileexists(var.config_file), false)
    error_message = "The config_file does not exist (relative paths are resolved from the directory Terraform runs in, so prefer \"$${path.module}/<file>.yaml\")."
  }
}

variable "dashboard_base_dir" {
  description = "Directory used to resolve relative `json_filepath` values of dashboards. Defaults to the directory that contains `config_file`."
  type        = string
  default     = null
}

variable "webhook_auth_tokens" {
  description = "Auth tokens of `webhook_auth_token` notification channels, keyed \"<KEY_ID>/<CHANNEL_ID>\". Takes precedence over `auth_token` in the YAML file, which keeps secrets out of version control (pass them through TF_VAR_webhook_auth_tokens or a secret manager instead)."
  type        = map(string)
  default     = {}
  sensitive   = true
  nullable    = false
}

variable "webhook_token_query_parameter" {
  description = "Name of the URL query parameter that carries the auth token of `webhook_auth_token` channels (Cloud Monitoring's \"webhook with token authentication\" sends the token as part of the webhook URL)."
  type        = string
  default     = "auth_token"
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9_.~-]+$", var.webhook_token_query_parameter))
    error_message = "The webhook_token_query_parameter may only contain letters, digits, '_', '.', '~' and '-'."
  }
}

variable "include_policy_description_in_documentation" {
  description = "Cloud Monitoring alert policies have no description field. When true, an alert policy's `description` is prepended to its `doc_content` in the documentation sent with notifications; when false (default) the description is only exposed in the `alert_policies` output."
  type        = bool
  default     = false
  nullable    = false
}
