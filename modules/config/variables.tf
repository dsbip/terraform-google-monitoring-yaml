variable "config_file" {
  description = "Path to the monitoring YAML file (see structure.yaml in the repository root for the format)."
  type        = string
  nullable    = false
}

variable "dashboard_base_dir" {
  description = "Directory used to resolve relative `json_filepath` values of dashboards. Defaults to the directory that contains `config_file`."
  type        = string
  default     = null
}

variable "webhook_auth_token_keys" {
  description = "Set of \"<KEY_ID>/<CHANNEL_ID>\" keys for which a webhook auth token is supplied outside of the YAML file (root module variable `webhook_auth_tokens`). Only the keys are passed here, never the secrets."
  type        = set(string)
  default     = []
  nullable    = false
}

variable "webhook_token_query_parameter" {
  description = "Name of the URL query parameter that carries the auth token of `webhook_auth_token` channels."
  type        = string
  default     = "auth_token"
  nullable    = false
}

variable "include_policy_description_in_documentation" {
  description = "When true, an alert policy's `description` is prepended to its `doc_content` in the documentation sent with notifications."
  type        = bool
  default     = false
  nullable    = false
}
