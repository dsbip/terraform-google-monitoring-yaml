# -----------------------------------------------------------------------------
# Every collection is keyed "<KEY_ID>/<ID>" (monitored projects are keyed
# "<ops_project_id>/<proc_project_id>"). Values are only meaningful when
# `errors` is empty; the root module refuses to plan otherwise.
# -----------------------------------------------------------------------------

output "errors" {
  description = "Validation errors found in the configuration file, each prefixed with the YAML path it refers to. Empty when the file is valid."
  value       = local.errors
}

output "entries" {
  description = "Normalized monitoring.[KEY_ID] entries."
  value       = local.entries
}

output "monitored_projects" {
  description = "Metrics-scope links to create (ops project <- proc project)."
  value       = local.monitored_projects
}

output "dashboards" {
  description = "Normalized dashboards, including the final dashboard JSON."
  value       = local.dashboards
}

output "logging_metrics" {
  description = "Normalized logs-based metrics."
  value       = local.logging_metrics
}

output "notification_channels" {
  description = "Normalized notification channels (webhook tokens are not included, see webhook_auth_tokens)."
  value       = local.notification_channels
}

output "alert_policies" {
  description = "Normalized alert policies with their conditions and aggregations."
  value       = local.alert_policies
}

output "services" {
  description = "Normalized custom services."
  value       = local.services
}

output "slos" {
  description = "Normalized SLOs."
  value       = local.slos
}

output "webhook_auth_tokens" {
  description = "Webhook auth tokens written directly in the YAML file, keyed \"<KEY_ID>/<CHANNEL_ID>\"."
  value       = local.webhook_auth_tokens_yaml
  sensitive   = true
}
