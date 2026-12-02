# -----------------------------------------------------------------------------
# Root module tests with a mocked Google provider: no credentials or API calls
# are needed. They check how the YAML is turned into resources and how the
# resources reference each other, and that invalid input stops the plan.
#
# Run from the repository root:  terraform init && terraform test
# -----------------------------------------------------------------------------

mock_provider "google" {}

variables {
  config_file = "tests/fixtures/normalization.yaml"
  webhook_auth_tokens = {
    "main/hook-var" = "var token"
  }
}

run "resources_from_normalization_fixture" {
  assert {
    condition = alltrue([
      length(google_monitoring_monitored_project.this) == 2,
      length(google_monitoring_dashboard.this) == 1,
      length(google_logging_metric.this) == 3,
      length(google_monitoring_notification_channel.this) == 5,
      length(google_monitoring_alert_policy.this) == 3,
      length(google_monitoring_custom_service.this) == 2,
      length(google_monitoring_slo.this) == 7,
    ])
    error_message = "Unexpected number of resources."
  }

  assert {
    condition = alltrue([
      google_monitoring_monitored_project.this["ops-project-1/proc-project-1"].metrics_scope == "ops-project-1",
      google_monitoring_monitored_project.this["ops-project-1/proc-project-1"].name == "proc-project-1",
    ])
    error_message = "Unexpected monitored project."
  }

  assert {
    condition = alltrue([
      google_monitoring_dashboard.this["main/Main dashboard"].project == "ops-project-1",
      jsondecode(google_monitoring_dashboard.this["main/Main dashboard"].dashboard_json).displayName == "Main dashboard",
    ])
    error_message = "Unexpected dashboard."
  }

  # Logs-based metric: descriptor, labels and extractors.
  assert {
    condition = alltrue([
      google_logging_metric.this["main/Counter"].project == "proc-project-1",
      google_logging_metric.this["main/Counter"].name == "counter_metric",
      google_logging_metric.this["main/Counter"].metric_descriptor[0].display_name == "Counter",
      google_logging_metric.this["main/Counter"].metric_descriptor[0].metric_kind == "DELTA",
      google_logging_metric.this["main/Counter"].metric_descriptor[0].value_type == "INT64",
      one(google_logging_metric.this["main/Counter"].metric_descriptor[0].labels).key == "svc",
      one(google_logging_metric.this["main/Counter"].metric_descriptor[0].labels).value_type == "STRING",
      google_logging_metric.this["main/Counter"].label_extractors["svc"] == "EXTRACT(resource.labels.service_name)",
      length(google_logging_metric.this["main/Counter"].bucket_options) == 0,
    ])
    error_message = "Unexpected Counter metric."
  }

  assert {
    condition = alltrue([
      google_logging_metric.this["main/Linear"].bucket_options[0].linear_buckets[0].num_finite_buckets == 10,
      google_logging_metric.this["main/Linear"].bucket_options[0].linear_buckets[0].width == 5,
      length(google_logging_metric.this["main/Linear"].bucket_options[0].exponential_buckets) == 0,
      google_logging_metric.this["main/Explicit"].project == "other-project-1",
      jsonencode(google_logging_metric.this["main/Explicit"].bucket_options[0].explicit_buckets[0].bounds) == jsonencode([0.5, 1, 2.5]),
    ])
    error_message = "Unexpected bucket options."
  }

  # Notification channels: type mapping and labels.
  assert {
    condition = alltrue([
      google_monitoring_notification_channel.this["main/mail"].type == "email",
      google_monitoring_notification_channel.this["main/mail"].labels["email_address"] == "team@example.com",
      google_monitoring_notification_channel.this["main/topic"].type == "pubsub",
      google_monitoring_notification_channel.this["main/topic"].enabled == false,
      google_monitoring_notification_channel.this["main/topic"].labels["topic"] == "projects/ops-project-1/topics/t",
      google_monitoring_notification_channel.this["main/hook-var"].type == "webhook_tokenauth",
    ])
    error_message = "Unexpected notification channels."
  }

  # The token is URL-encoded and appended with "?" or "&".
  assert {
    condition = alltrue([
      nonsensitive(google_monitoring_notification_channel.this["main/hook-var"].labels["url"]) == "https://example.com/hook?auth_token=var+token",
      nonsensitive(google_monitoring_notification_channel.this["main/hook-yaml"].labels["url"]) == "https://example.com/a?b=c&auth_token=yaml+token%261",
    ])
    error_message = "Unexpected webhook URLs."
  }

  # Policy -> channel references resolve to the channel resources' names.
  assert {
    condition = jsonencode(google_monitoring_alert_policy.this["main/metrics"].notification_channels) == jsonencode([
      google_monitoring_notification_channel.this["main/mail"].name,
      google_monitoring_notification_channel.this["main/topic"].name,
      google_monitoring_notification_channel.this["shared/oncall"].name,
      "projects/ops-project-1/notificationChannels/42",
    ])
    error_message = "Unexpected notification_channels: ${jsonencode(google_monitoring_alert_policy.this["main/metrics"].notification_channels)}"
  }

  assert {
    condition = alltrue([
      google_monitoring_alert_policy.this["main/metrics"].display_name == "Metrics policy",
      google_monitoring_alert_policy.this["main/metrics"].combiner == "AND",
      google_monitoring_alert_policy.this["main/metrics"].severity == "CRITICAL",
      google_monitoring_alert_policy.this["main/metrics"].documentation[0].content == "Doc content",
      google_monitoring_alert_policy.this["main/metrics"].documentation[0].mime_type == "text/markdown",
      google_monitoring_alert_policy.this["main/metrics"].documentation[0].subject == "Subject",
      google_monitoring_alert_policy.this["main/metrics"].alert_strategy[0].auto_close == "1800s",
      length(google_monitoring_alert_policy.this["main/metrics"].alert_strategy[0].notification_rate_limit) == 0,
      google_monitoring_alert_policy.this["main/metrics"].user_labels["team"] == "ops",
    ])
    error_message = "Unexpected METRICS policy attributes."
  }

  # Threshold condition: ALIGN_NONE / REDUCE_NONE are sent as unset.
  assert {
    condition = alltrue([
      google_monitoring_alert_policy.this["main/metrics"].conditions[0].display_name == "First",
      google_monitoring_alert_policy.this["main/metrics"].conditions[0].condition_threshold[0].comparison == "COMPARISON_LT",
      google_monitoring_alert_policy.this["main/metrics"].conditions[0].condition_threshold[0].duration == "60s",
      google_monitoring_alert_policy.this["main/metrics"].conditions[0].condition_threshold[0].threshold_value == 0.5,
      google_monitoring_alert_policy.this["main/metrics"].conditions[0].condition_threshold[0].denominator_filter == "g",
      google_monitoring_alert_policy.this["main/metrics"].conditions[0].condition_threshold[0].trigger[0].percent == 50,
      google_monitoring_alert_policy.this["main/metrics"].conditions[0].condition_threshold[0].aggregations[0].per_series_aligner == null,
      google_monitoring_alert_policy.this["main/metrics"].conditions[0].condition_threshold[0].aggregations[1].per_series_aligner == "ALIGN_RATE",
      google_monitoring_alert_policy.this["main/metrics"].conditions[0].condition_threshold[0].aggregations[1].cross_series_reducer == null,
      google_monitoring_alert_policy.this["main/metrics"].conditions[0].condition_threshold[0].denominator_aggregations[0].alignment_period == "60s",
      length(google_monitoring_alert_policy.this["main/metrics"].conditions[0].condition_absent) == 0,
    ])
    error_message = "Unexpected threshold condition."
  }

  # Absent condition without trigger block.
  assert {
    condition = alltrue([
      google_monitoring_alert_policy.this["main/metrics"].conditions[1].condition_absent[0].duration == "120s",
      length(google_monitoring_alert_policy.this["main/metrics"].conditions[1].condition_absent[0].trigger) == 0,
      length(google_monitoring_alert_policy.this["main/metrics"].conditions[1].condition_threshold) == 0,
    ])
    error_message = "Unexpected absent condition."
  }

  assert {
    condition = alltrue([
      google_monitoring_alert_policy.this["main/log"].alert_strategy[0].notification_rate_limit[0].period == "300s",
      google_monitoring_alert_policy.this["main/log"].conditions[0].condition_matched_log[0].filter == "f",
      google_monitoring_alert_policy.this["main/log"].conditions[0].condition_matched_log[0].label_extractors["k"] == "EXTRACT(x)",
    ])
    error_message = "Unexpected LOG policy."
  }

  assert {
    condition = alltrue([
      google_monitoring_alert_policy.this["main/prom"].enabled == false,
      length(google_monitoring_alert_policy.this["main/prom"].alert_strategy) == 0,
      google_monitoring_alert_policy.this["main/prom"].conditions[0].condition_prometheus_query_language[0].query == "up",
      google_monitoring_alert_policy.this["main/prom"].conditions[0].condition_prometheus_query_language[0].duration == "0.500s",
      google_monitoring_alert_policy.this["main/prom"].conditions[0].condition_prometheus_query_language[0].evaluation_interval == "30s",
      google_monitoring_alert_policy.this["main/prom"].conditions[0].condition_prometheus_query_language[0].labels["a"] == "b",
    ])
    error_message = "Unexpected QUERY policy."
  }

  assert {
    condition = alltrue([
      google_monitoring_custom_service.this["main/svc"].display_name == "Service",
      google_monitoring_custom_service.this["main/svc"].telemetry[0].resource_name == "//x/y",
    ])
    error_message = "Unexpected custom service."
  }

  # SLO -> service references resolve to the generated service IDs.
  assert {
    condition = alltrue([
      google_monitoring_slo.this["main/rolling"].service == google_monitoring_custom_service.this["main/svc"].service_id,
      google_monitoring_slo.this["main/calendar"].service == google_monitoring_custom_service.this["shared/svc"].service_id,
      google_monitoring_slo.this["main/external"].service == "ext-svc",
      google_monitoring_slo.this["main/external"].project == "ext-project-1",
    ])
    error_message = "Unexpected SLO service references."
  }

  assert {
    condition = alltrue([
      google_monitoring_slo.this["main/external"].basic_sli[0].latency[0].threshold == "0.250s",
      google_monitoring_slo.this["main/calendar"].calendar_period == "FORTNIGHT",
      google_monitoring_slo.this["main/calendar"].request_based_sli[0].good_total_ratio[0].good_service_filter == "g",
      google_monitoring_slo.this["main/dist"].request_based_sli[0].distribution_cut[0].range[0].min == 1,
      google_monitoring_slo.this["main/dist"].request_based_sli[0].distribution_cut[0].range[0].max == null,
      google_monitoring_slo.this["main/trt"].windows_based_sli[0].good_total_ratio_threshold[0].performance[0].distribution_cut[0].range[0].max == 9,
      google_monitoring_slo.this["main/mean"].windows_based_sli[0].metric_mean_in_range[0].range[0].max == 2,
      google_monitoring_slo.this["main/sum"].windows_based_sli[0].metric_sum_in_range[0].time_series == "t",
      google_monitoring_slo.this["main/rolling"].windows_based_sli[0].window_period == "86400s",
      google_monitoring_slo.this["main/rolling"].windows_based_sli[0].good_bad_metric_filter == "f",
    ])
    error_message = "Unexpected SLI blocks."
  }

  assert {
    condition = alltrue([
      output.logging_metrics["main/Counter"].metric_type == "logging.googleapis.com/user/counter_metric",
      output.alert_policies["main/metrics"].description == "Policy description",
      output.slos["main/rolling"].slo_id == google_monitoring_slo.this["main/rolling"].slo_id,
    ])
    error_message = "Unexpected outputs."
  }
}

# The webhook_auth_tokens variable wins over auth_token in the YAML; the
# query parameter name is configurable; descriptions can be prepended.
run "token_precedence_and_options" {
  variables {
    webhook_auth_tokens = {
      "main/hook-var"  = "var token"
      "main/hook-yaml" = "from-variable"
    }
    webhook_token_query_parameter               = "token"
    include_policy_description_in_documentation = true
  }

  assert {
    condition = alltrue([
      nonsensitive(google_monitoring_notification_channel.this["main/hook-yaml"].labels["url"]) == "https://example.com/a?b=c&token=from-variable",
      nonsensitive(google_monitoring_notification_channel.this["main/hook-var"].labels["url"]) == "https://example.com/hook?token=var+token",
    ])
    error_message = "Unexpected webhook URLs."
  }

  assert {
    condition     = google_monitoring_alert_policy.this["main/metrics"].documentation[0].content == "Policy description\n\nDoc content"
    error_message = "The description must be prepended to the documentation."
  }
}

# --- Every example plans and applies against the mocked provider. -----------

run "example_basic" {
  variables {
    config_file         = "examples/basic/monitoring.yaml"
    webhook_auth_tokens = {}
  }

  assert {
    condition = alltrue([
      length(google_monitoring_dashboard.this) == 1,
      length(google_logging_metric.this) == 1,
      length(google_monitoring_notification_channel.this) == 1,
      length(google_monitoring_alert_policy.this) == 1,
      length(google_monitoring_monitored_project.this) == 1,
    ])
    error_message = "Unexpected resources for examples/basic."
  }
}

run "example_complete" {
  variables {
    config_file = "examples/complete/monitoring.yaml"
    webhook_auth_tokens = {
      "payments/payments-webhook" = "s3cr3t"
    }
    include_policy_description_in_documentation = true
  }

  assert {
    condition = alltrue([
      length(google_monitoring_monitored_project.this) == 1,
      length(google_monitoring_dashboard.this) == 1,
      length(google_logging_metric.this) == 2,
      length(google_monitoring_notification_channel.this) == 3,
      length(google_monitoring_alert_policy.this) == 4,
      length(google_monitoring_custom_service.this) == 1,
      length(google_monitoring_slo.this) == 8,
    ])
    error_message = "Unexpected resources for examples/complete."
  }

  assert {
    condition     = nonsensitive(google_monitoring_notification_channel.this["payments/payments-webhook"].labels["url"]) == "https://hooks.example.com/gcp-alerts?auth_token=s3cr3t"
    error_message = "Unexpected webhook URL."
  }

  assert {
    condition     = startswith(google_monitoring_alert_policy.this["payments/payment-errors"].documentation[0].content, "The payments API is logging errors or failing requests\n\n## Payments API errors")
    error_message = "The description must be prepended to the documentation."
  }
}

run "example_multi_project" {
  variables {
    config_file         = "examples/multi-project/monitoring.yaml"
    webhook_auth_tokens = {}
  }

  assert {
    condition = alltrue([
      length(google_monitoring_monitored_project.this) == 2,
      length(google_monitoring_dashboard.this) == 2,
      length(google_monitoring_alert_policy.this) == 4,
      contains(keys(google_monitoring_monitored_project.this), "acme-platform-ops/acme-orders-proc"),
      contains(keys(google_monitoring_monitored_project.this), "acme-platform-ops/acme-inventory-proc"),
    ])
    error_message = "Unexpected resources for examples/multi-project."
  }

  # The shared channel of "orders" is used by "inventory".
  assert {
    condition = alltrue([
      one(google_monitoring_alert_policy.this["inventory/inventory-5xx"].notification_channels) == google_monitoring_notification_channel.this["orders/platform-oncall"].name,
      google_monitoring_alert_policy.this["inventory/stock-sync"].severity == "WARNING",
      google_monitoring_alert_policy.this["orders/orders-5xx"].severity == "ERROR",
      google_monitoring_alert_policy.this["orders/orders-5xx"].user_labels["managed_by"] == "terraform",
    ])
    error_message = "Unexpected cross-entry references or YAML merge results."
  }
}

# --- Invalid input stops the plan before any resource is evaluated. ---------

run "invalid_yaml_fails_validation" {
  command = plan
  variables {
    config_file = "tests/fixtures/invalid_slos.yaml"
  }
  expect_failures = [terraform_data.config_validation]
}

run "missing_file_fails_variable_validation" {
  command = plan
  variables {
    config_file = "tests/fixtures/does-not-exist.yaml"
  }
  expect_failures = [var.config_file]
}

run "invalid_query_parameter_name" {
  command = plan
  variables {
    webhook_token_query_parameter = "auth token"
  }
  expect_failures = [var.webhook_token_query_parameter]
}
