variable "webhook_auth_tokens" {
  description = "Auth tokens of the webhook_auth_token notification channels, keyed \"<KEY_ID>/<CHANNEL_ID>\" (here: \"payments/payments-webhook\")."
  type        = map(string)
  sensitive   = true
}
