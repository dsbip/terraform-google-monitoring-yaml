variable "webhook_auth_tokens" {
  description = "Auth tokens of the webhook_auth_token notification channels in monitoring.yaml, keyed \"<KEY_ID>/<CHANNEL_ID>\". In the pipeline, set the TF_VAR_webhook_auth_tokens CI/CD variable to a JSON object, e.g. {\"app/alerts-webhook\":\"<token>\"}."
  type        = map(string)
  default     = {}
  sensitive   = true
  nullable    = false
}
