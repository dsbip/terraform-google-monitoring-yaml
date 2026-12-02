# All maps are keyed "<KEY_ID>/<ID>" (monitored projects: "<ops_project_id>/<proc_project_id>").

output "monitored_projects" {
  description = "Metrics-scope links (ops project <- proc project)."
  value = {
    for key, project in google_monitoring_monitored_project.this : key => {
      id            = project.id
      metrics_scope = project.metrics_scope
      name          = project.name
    }
  }
}

output "dashboards" {
  description = "Dashboards: resource ID and project."
  value = {
    for key, dashboard in google_monitoring_dashboard.this : key => {
      id      = dashboard.id
      project = dashboard.project
    }
  }
}

output "logging_metrics" {
  description = "Logs-based metrics: resource ID, name, project and the metric type to use in monitoring filters."
  value = {
    for key, metric in google_logging_metric.this : key => {
      id          = metric.id
      name        = metric.name
      project     = metric.project
      metric_type = "logging.googleapis.com/user/${metric.name}"
    }
  }
}

output "notification_channels" {
  description = "Notification channels: resource ID, full channel name (projects/<p>/notificationChannels/<id>), Cloud Monitoring type and display name."
  value = {
    for key, channel in google_monitoring_notification_channel.this : key => {
      id           = channel.id
      name         = channel.name
      type         = channel.type
      display_name = channel.display_name
    }
  }
}

output "alert_policies" {
  description = "Alert policies: resource ID, full policy name, display name and the description from the YAML file."
  value = {
    for key, policy in google_monitoring_alert_policy.this : key => {
      id           = policy.id
      name         = policy.name
      display_name = policy.display_name
      description  = module.config.alert_policies[key].description
    }
  }
}

output "services" {
  description = "Custom services: resource ID, full service name and the generated service ID."
  value = {
    for key, service in google_monitoring_custom_service.this : key => {
      id         = service.id
      name       = service.name
      service_id = service.service_id
    }
  }
}

output "slos" {
  description = "SLOs: resource ID, full SLO name and the generated SLO ID."
  value = {
    for key, slo in google_monitoring_slo.this : key => {
      id     = slo.id
      name   = slo.name
      slo_id = slo.slo_id
    }
  }
}
