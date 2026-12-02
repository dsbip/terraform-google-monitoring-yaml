# -----------------------------------------------------------------------------
# Normalization tests of the YAML parser (modules/config): defaults, enum case,
# duration canonicalization, ordering, references and YAML 1.1 behaviour,
# using tests/fixtures/normalization.yaml.
#
# Structures are compared through jsonencode(), which is type-agnostic (a list
# never equals a tuple literal in Terraform) and sorts object keys.
# -----------------------------------------------------------------------------

variables {
  config_file             = "tests/fixtures/normalization.yaml"
  webhook_auth_token_keys = ["main/hook-var"]
}

run "entries_and_linkage" {
  command = plan
  module {
    source = "./modules/config"
  }

  assert {
    condition     = length(output.errors) == 0
    error_message = "Fixture must be valid:\n${join("\n", output.errors)}"
  }

  # "yes" is a YAML 1.1 boolean.
  assert {
    condition     = output.entries["ignored"].ignore_linkage == true && output.entries["main"].ignore_linkage == false
    error_message = "ignore_linkage must default to false and accept YAML 1.1 booleans."
  }

  # One link per distinct ops <- proc pair; ignored entries and proc == ops are skipped.
  assert {
    condition = jsonencode(output.monitored_projects) == jsonencode({
      "ops-project-1/proc-project-1" = { key_ids = ["main"], metrics_scope = "ops-project-1", name = "proc-project-1" }
      "ops-project-1/proc-project-2" = { key_ids = ["dup-link", "shared"], metrics_scope = "ops-project-1", name = "proc-project-2" }
    })
    error_message = "Unexpected monitored projects: ${jsonencode(output.monitored_projects)}"
  }
}

run "dashboards" {
  command = plan
  module {
    source = "./modules/config"
  }

  assert {
    condition     = output.dashboards["main/Main dashboard"].project == "ops-project-1"
    error_message = "Dashboards must be created in the ops project."
  }

  assert {
    condition     = output.dashboards["main/Main dashboard"].json_file == "tests/fixtures/dashboards/exported.json"
    error_message = "Relative json_filepath must be resolved from the YAML file's directory, got ${output.dashboards["main/Main dashboard"].json_file}."
  }

  # name/etag of exported dashboards are dropped, displayName is the [DASHBOARD_ID].
  assert {
    condition = jsonencode(jsondecode(output.dashboards["main/Main dashboard"].dashboard_json)) == jsonencode({
      displayName = "Main dashboard"
      gridLayout = {
        columns = "2"
        widgets = [{ title = "Notes", text = { content = "Exported dashboard", format = "MARKDOWN" } }]
      }
    })
    error_message = "Unexpected dashboard JSON: ${output.dashboards["main/Main dashboard"].dashboard_json}"
  }
}

run "logging_metrics" {
  command = plan
  module {
    source = "./modules/config"
  }

  # Enum case is normalized, the label type defaults to STRING, the
  # [METRIC_ID] becomes the display name, the project defaults to proc.
  assert {
    condition = jsonencode(output.logging_metrics["main/Counter"]) == jsonencode({
      bucket_name       = null
      bucket_options    = null
      description       = null
      display_name      = "Counter"
      filter            = "severity>=ERROR"
      id                = "Counter"
      key_id            = "main"
      label_extractors  = { svc = "EXTRACT(resource.labels.service_name)" }
      labels            = [{ description = "Service", id = "l1", key = "svc", path = "monitoring.main.logging_metrics.Counter.metric.labels.l1", value_type = "STRING" }]
      metric_kind       = "DELTA"
      name              = "counter_metric"
      path              = "monitoring.main.logging_metrics.Counter"
      project           = "proc-project-1"
      project_from_yaml = null
      unit              = null
      value_extractor   = null
      value_type        = "INT64"
    })
    error_message = "Unexpected Counter metric: ${jsonencode(output.logging_metrics["main/Counter"])}"
  }

  assert {
    condition = jsonencode(output.logging_metrics["main/Linear"].bucket_options) == jsonencode({
      explicit_buckets    = null
      exponential_buckets = null
      linear_buckets      = { num_finite_buckets = 10, offset = 0, width = 5 }
    })
    error_message = "Unexpected linear bucket options: ${jsonencode(output.logging_metrics["main/Linear"].bucket_options)}"
  }

  assert {
    condition = alltrue([
      output.logging_metrics["main/Explicit"].project == "other-project-1",
      output.logging_metrics["main/Explicit"].unit == "s",
      jsonencode(output.logging_metrics["main/Explicit"].bucket_options.explicit_buckets) == jsonencode({ bounds = [0.5, 1, 2.5] }),
    ])
    error_message = "Unexpected Explicit metric: ${jsonencode(output.logging_metrics["main/Explicit"])}"
  }
}

run "notification_channels" {
  command = plan
  module {
    source = "./modules/config"
  }

  # Type is case-insensitive; enabled defaults to true; a null label value becomes "".
  assert {
    condition = alltrue([
      output.notification_channels["main/mail"].type == "email",
      output.notification_channels["main/mail"].gcp_type == "email",
      output.notification_channels["main/mail"].project == "ops-project-1",
      output.notification_channels["main/mail"].enabled == true,
      jsonencode(output.notification_channels["main/mail"].labels) == jsonencode({ email_address = "team@example.com" }),
      jsonencode(output.notification_channels["main/mail"].user_labels) == jsonencode({ empty = "", team = "ops" }),
    ])
    error_message = "Unexpected email channel: ${jsonencode(output.notification_channels["main/mail"])}"
  }

  # "off" is a YAML 1.1 boolean.
  assert {
    condition = alltrue([
      output.notification_channels["main/topic"].gcp_type == "pubsub",
      output.notification_channels["main/topic"].enabled == false,
      jsonencode(output.notification_channels["main/topic"].labels) == jsonencode({ topic = "projects/ops-project-1/topics/t" }),
    ])
    error_message = "Unexpected pubsub channel: ${jsonencode(output.notification_channels["main/topic"])}"
  }

  # The webhook URL label is assembled in the root module (the token is secret).
  assert {
    condition = alltrue([
      output.notification_channels["main/hook-yaml"].gcp_type == "webhook_tokenauth",
      output.notification_channels["main/hook-yaml"].has_auth_token == true,
      output.notification_channels["main/hook-var"].has_auth_token == true,
      length(output.notification_channels["main/hook-yaml"].labels) == 0,
    ])
    error_message = "Unexpected webhook channels."
  }

  assert {
    condition     = nonsensitive(jsonencode(output.webhook_auth_tokens)) == jsonencode({ "main/hook-yaml" = "yaml token&1" })
    error_message = "Only tokens written in the YAML file must be exported."
  }
}

run "alert_policies" {
  command = plan
  module {
    source = "./modules/config"
  }

  assert {
    condition = alltrue([
      output.alert_policies["main/metrics"].type == "METRICS",
      output.alert_policies["main/metrics"].combiner == "AND",
      output.alert_policies["main/metrics"].severity == "CRITICAL",
      output.alert_policies["main/metrics"].enabled == true,
      output.alert_policies["main/metrics"].auto_close == "1800s",
      output.alert_policies["main/metrics"].notification_rate_limit == null,
      output.alert_policies["main/metrics"].email_subject == "Subject",
      output.alert_policies["main/metrics"].description == "Policy description",
      output.alert_policies["main/metrics"].documentation_content == "Doc content",
      output.alert_policies["main/metrics"].project == "ops-project-1",
      jsonencode(output.alert_policies["main/metrics"].user_labels) == jsonencode({ team = "ops" }),
    ])
    error_message = "Unexpected policy attributes: ${jsonencode(output.alert_policies["main/metrics"])}"
  }

  # Same-entry IDs, "<KEY_ID>/<CHANNEL_ID>" of another entry and full names.
  assert {
    condition = jsonencode(output.alert_policies["main/metrics"].channels) == jsonencode([
      { key = "main/mail", name = null, ref = "mail" },
      { key = "main/topic", name = null, ref = "topic" },
      { key = "shared/oncall", name = null, ref = "shared/oncall" },
      { key = null, name = "projects/ops-project-1/notificationChannels/42", ref = "projects/ops-project-1/notificationChannels/42" },
    ])
    error_message = "Unexpected channel references: ${jsonencode(output.alert_policies["main/metrics"].channels)}"
  }

  # Conditions and aggregations are ordered by ID.
  assert {
    condition = alltrue([
      jsonencode([for c in output.alert_policies["main/metrics"].conditions : c.id]) == jsonencode(["a-first", "b-second"]),
      jsonencode([for a in output.alert_policies["main/metrics"].conditions[0].aggregations : a.id]) == jsonencode(["a", "z"]),
    ])
    error_message = "Conditions and aggregations must be sorted by ID."
  }

  # Durations are canonicalized, enums upper-cased, numbers parsed.
  assert {
    condition = alltrue([
      output.alert_policies["main/metrics"].conditions[0].type == "threshold",
      output.alert_policies["main/metrics"].conditions[0].duration == "60s",
      output.alert_policies["main/metrics"].conditions[0].comparison == "COMPARISON_LT",
      output.alert_policies["main/metrics"].conditions[0].threshold_value == 0.5,
      output.alert_policies["main/metrics"].conditions[0].evaluation_missing_data == "EVALUATION_MISSING_DATA_NO_OP",
      output.alert_policies["main/metrics"].conditions[0].denominator_filter == "g",
      jsonencode(output.alert_policies["main/metrics"].conditions[0].trigger) == jsonencode({ count = null, percent = 50 }),
      output.alert_policies["main/metrics"].conditions[1].type == "absent",
      output.alert_policies["main/metrics"].conditions[1].duration == "120s",
      output.alert_policies["main/metrics"].conditions[1].trigger == null,
    ])
    error_message = "Unexpected conditions: ${jsonencode(output.alert_policies["main/metrics"].conditions)}"
  }

  # YAML merge keys (<<: *agg) work; aggregation values are normalized.
  assert {
    condition = alltrue([
      jsonencode({ for k, v in output.alert_policies["main/metrics"].conditions[0].aggregations[0] : k => v if k != "path" && k != "present_keys" }) == jsonencode({
        alignment_period = "120s", cross_series_reducer = null, group_by_fields = [], id = "a", per_series_aligner = "ALIGN_NONE"
      }),
      jsonencode({ for k, v in output.alert_policies["main/metrics"].conditions[0].aggregations[1] : k => v if k != "path" && k != "present_keys" }) == jsonencode({
        alignment_period = "60s", cross_series_reducer = "REDUCE_NONE", group_by_fields = ["resource.label.zone"], id = "z", per_series_aligner = "ALIGN_RATE"
      }),
      jsonencode({ for k, v in output.alert_policies["main/metrics"].conditions[0].denominator_aggregations[0] : k => v if k != "path" && k != "present_keys" }) == jsonencode({
        alignment_period = "60s", cross_series_reducer = null, group_by_fields = [], id = "d", per_series_aligner = "ALIGN_RATE"
      }),
    ])
    error_message = "Unexpected aggregations: ${jsonencode(output.alert_policies["main/metrics"].conditions[0].aggregations)}"
  }

  assert {
    condition = alltrue([
      output.alert_policies["main/log"].type == "LOG",
      output.alert_policies["main/log"].notification_rate_limit == "300s",
      output.alert_policies["main/log"].conditions[0].type == "matched_log",
      jsonencode(output.alert_policies["main/log"].conditions[0].label_extractors) == jsonencode({ k = "EXTRACT(x)" }),
    ])
    error_message = "Unexpected LOG policy: ${jsonencode(output.alert_policies["main/log"])}"
  }

  # "no" is a YAML 1.1 boolean; fractional durations use the API's 3/6/9 digit form.
  assert {
    condition = alltrue([
      output.alert_policies["main/prom"].enabled == false,
      output.alert_policies["main/prom"].conditions[0].duration == "0.500s",
      output.alert_policies["main/prom"].conditions[0].evaluation_interval == "30s",
      output.alert_policies["main/prom"].conditions[0].query == "up",
      output.alert_policies["main/prom"].conditions[0].rule_group == "g",
      output.alert_policies["main/prom"].conditions[0].alert_rule == "r",
      jsonencode(output.alert_policies["main/prom"].conditions[0].labels) == jsonencode({ a = "b" }),
    ])
    error_message = "Unexpected QUERY policy: ${jsonencode(output.alert_policies["main/prom"])}"
  }
}

run "documentation_with_description" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    include_policy_description_in_documentation = true
  }

  assert {
    condition     = output.alert_policies["main/metrics"].documentation_content == "Policy description\n\nDoc content"
    error_message = "The description must be prepended to the documentation, got: ${output.alert_policies["main/metrics"].documentation_content}"
  }
}

run "services_and_slos" {
  command = plan
  module {
    source = "./modules/config"
  }

  assert {
    condition = jsonencode(output.services["main/svc"]) == jsonencode({
      display_name = "Service", id = "svc", key_id = "main", path = "monitoring.main.services.svc"
      project      = "ops-project-1", resource_name = "//x/y", user_labels = { tier = "web" }
    })
    error_message = "Unexpected service: ${jsonencode(output.services["main/svc"])}"
  }

  # Service of the same entry; numeric window period 86400 -> "86400s".
  assert {
    condition = alltrue([
      output.slos["main/rolling"].goal == 0.9999,
      output.slos["main/rolling"].rolling_period_days == 30,
      output.slos["main/rolling"].calendar_period == null,
      output.slos["main/rolling"].service_key == "main/svc",
      output.slos["main/rolling"].external_service_id == null,
      output.slos["main/rolling"].project == "ops-project-1",
      output.slos["main/rolling"].basic_sli == null,
      output.slos["main/rolling"].windows_based_sli.window_period == "86400s",
      output.slos["main/rolling"].windows_based_sli.good_bad_metric_filter == "f",
      jsonencode(output.slos["main/rolling"].user_labels) == jsonencode({ a = "b" }),
    ])
    error_message = "Unexpected SLO 'rolling': ${jsonencode(output.slos["main/rolling"])}"
  }

  # Service of another entry ("<KEY_ID>/<SERVICE_ID>"); enum case normalized.
  assert {
    condition = alltrue([
      output.slos["main/calendar"].calendar_period == "FORTNIGHT",
      output.slos["main/calendar"].service_key == "shared/svc",
      output.slos["main/calendar"].project == "ops-project-1",
      jsonencode(output.slos["main/calendar"].request_based_sli) == jsonencode({
        distribution_cut = null, good_total_ratio = { bad_service_filter = "b", good_service_filter = "g" }
      }),
    ])
    error_message = "Unexpected SLO 'calendar': ${jsonencode(output.slos["main/calendar"])}"
  }

  # Existing service by full name: the SLO goes to that service's project.
  # Basic SLI (only valid on such services); "0.25s" -> "0.250s".
  assert {
    condition = alltrue([
      output.slos["main/external"].service_key == null,
      output.slos["main/external"].external_service_id == "ext-svc",
      output.slos["main/external"].project == "ext-project-1",
      jsonencode(output.slos["main/external"].basic_sli) == jsonencode({ latency_threshold = "0.250s" }),
      output.slos["main/external"].windows_based_sli == null,
    ])
    error_message = "Unexpected SLO 'external': ${jsonencode(output.slos["main/external"])}"
  }

  assert {
    condition = alltrue([
      jsonencode(output.slos["main/dist"].request_based_sli.distribution_cut) == jsonencode({ distribution_filter = "f", range_max = null, range_min = 1 }),
      output.slos["main/trt"].windows_based_sli.window_period == "60s",
      jsonencode(output.slos["main/trt"].windows_based_sli.good_total_ratio_threshold) == jsonencode({
        distribution_cut = { distribution_filter = "f", range_max = 9, range_min = null }, good_total_ratio = null, threshold = 0.5
      }),
      jsonencode(output.slos["main/mean"].windows_based_sli.metric_mean_in_range) == jsonencode({ range_max = 2, range_min = 1, time_series = "t" }),
      output.slos["main/sum"].windows_based_sli.window_period == "3600s",
      jsonencode(output.slos["main/sum"].windows_based_sli.metric_sum_in_range) == jsonencode({ range_max = 5, range_min = null, time_series = "t" }),
    ])
    error_message = "Unexpected SLI blocks."
  }
}
