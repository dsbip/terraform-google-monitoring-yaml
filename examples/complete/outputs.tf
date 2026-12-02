output "logging_metric_types" {
  description = "Metric types of the logs-based metrics, for use in monitoring filters."
  value       = { for key, metric in module.monitoring.logging_metrics : key => metric.metric_type }
}

output "notification_channels" {
  description = "Full names of the notification channels."
  value       = { for key, channel in module.monitoring.notification_channels : key => channel.name }
}

output "alert_policies" {
  description = "Full names of the alert policies."
  value       = { for key, policy in module.monitoring.alert_policies : key => policy.name }
}

output "slos" {
  description = "Full names of the SLOs."
  value       = { for key, slo in module.monitoring.slos : key => slo.name }
}
