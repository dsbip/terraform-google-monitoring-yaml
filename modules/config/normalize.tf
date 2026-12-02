# -----------------------------------------------------------------------------
# Stage 2 - normalize
#
# Turns the raw YAML values into typed objects with defaults applied, in the
# exact shape the resources in the root module consume. Every value access is
# wrapped in try() so a malformed value never crashes evaluation; it becomes
# null here and is reported with a precise message by validate.tf instead.
#
# Conventions used below:
#   string   try(coalesce(tostring(x)), null)        ""  -> null
#   enum     try(upper(coalesce(tostring(x))), null)  case-insensitive input
#   number   try(tonumber(x), null)
#   bool     try(coalesce(tobool(x)), <default>)
#   duration lookup(local.durations, try(tostring(x), ""), null)
#   map      try({ for k, v in x : k => (v == null ? "" : tostring(v)) if can(keys(x)) }, {})
# -----------------------------------------------------------------------------

locals {
  # ---------------------------------------------------------------------------
  # Durations. The YAML may use 60, "60" or "60s" (and fractions such as
  # "0.5s"). They are converted to the canonical form the API returns
  # ("60s", "0.500s") so plans stay free of perpetual diffs.
  # ---------------------------------------------------------------------------
  duration_inputs = distinct(compact(flatten([
    for n in local.nodes : [
      for field, spec in local.schemas[n.kind] : try(tostring(n.value[field]), "")
      if spec.type == "duration"
    ]
  ])))

  durations = {
    for d in local.duration_inputs : d => (
      can(regex(local.patterns.duration, d))
      ? (
        replace(try(split(".", trimsuffix(d, "s"))[1], ""), "/0+$/", "") == ""
        ? format("%ss", tonumber(split(".", trimsuffix(d, "s"))[0]))
        : format(
          "%s.%s%ss",
          tonumber(split(".", trimsuffix(d, "s"))[0]),
          replace(split(".", trimsuffix(d, "s"))[1], "/0+$/", ""),
          substr("000", 0, (3 - length(replace(split(".", trimsuffix(d, "s"))[1], "/0+$/", "")) % 3) % 3)
        )
      )
      : null
    )
  }

  # Canonical duration => seconds (number), used by validation rules.
  duration_seconds = {
    for canonical in distinct([for raw, canonical in local.durations : canonical if canonical != null]) :
    canonical => tonumber(trimsuffix(canonical, "s"))
  }

  # ---------------------------------------------------------------------------
  # Proc/ops entries and the metrics-scope linkage between them.
  # ---------------------------------------------------------------------------
  entries = {
    for key_id, entry in local.entries_raw : key_id => {
      key_id          = key_id
      path            = "monitoring.${key_id}"
      proc_project_id = try(coalesce(tostring(entry.proc_project_id)), null)
      ops_project_id  = try(coalesce(tostring(entry.ops_project_id)), null)
      ignore_linkage  = try(coalesce(tobool(entry.ignore_linkage)), false)
    }
  }

  # One google_monitoring_monitored_project per distinct ops <- proc pair. A
  # project is always part of its own metrics scope, so proc == ops is skipped.
  monitored_projects = {
    for pair in distinct([
      for key_id, e in local.entries : { metrics_scope = e.ops_project_id, name = e.proc_project_id }
      if !e.ignore_linkage && e.ops_project_id != null && e.proc_project_id != null && e.ops_project_id != e.proc_project_id
    ]) :
    "${pair.metrics_scope}/${pair.name}" => {
      metrics_scope = pair.metrics_scope
      name          = pair.name
      key_ids = sort([
        for key_id, e in local.entries : key_id
        if !e.ignore_linkage && e.ops_project_id == pair.metrics_scope && e.proc_project_id == pair.name
      ])
    }
  }

  # ---------------------------------------------------------------------------
  # Dashboards (created in the ops project).
  # ---------------------------------------------------------------------------
  dashboard_base_dir = (
    var.dashboard_base_dir != null
    ? trimsuffix(replace(var.dashboard_base_dir, "\\", "/"), "/")
    : replace(dirname(var.config_file), "\\", "/")
  )

  dashboard_files = {
    for key, d in local.items_raw.dashboards : key => (
      try(coalesce(tostring(d.raw.json_filepath)), null) == null
      ? null
      : (
        # Absolute paths (/x, C:/x, C:\x, \\server\share) are used as-is.
        can(regex("^(/|[A-Za-z]:[/\\\\]|\\\\\\\\)", tostring(d.raw.json_filepath)))
        ? tostring(d.raw.json_filepath)
        : "${local.dashboard_base_dir}/${tostring(d.raw.json_filepath)}"
      )
    )
  }

  dashboard_documents = {
    for key, file_path in local.dashboard_files : key => try(jsondecode(file(file_path)), null)
  }

  dashboards = {
    for key, d in local.items_raw.dashboards : key => {
      key_id        = d.key_id
      id            = d.id
      path          = d.path
      project       = local.entries[d.key_id].ops_project_id
      json_filepath = try(coalesce(tostring(d.raw.json_filepath)), null)
      json_file     = local.dashboard_files[key]
      # The [DASHBOARD_ID] is the dashboard's display name. Server managed keys
      # of exported dashboards ("name", "etag") are dropped so an export from
      # the console can be used as-is without causing perpetual diffs.
      dashboard_json = try(jsonencode(merge(
        { for k, v in local.dashboard_documents[key] : k => v if !contains(["name", "etag"], k) },
        { displayName = d.id }
      )), null)
    }
  }

  # ---------------------------------------------------------------------------
  # Logging (logs-based) metrics, created in project_id or the proc project.
  # ---------------------------------------------------------------------------
  logging_metrics = {
    for key, m in local.logging_metrics_raw : key => {
      key_id            = m.key_id
      id                = m.id
      path              = m.path
      project_from_yaml = try(coalesce(tostring(m.raw.project_id)), null)
      project           = try(coalesce(try(tostring(m.raw.project_id), null), local.entries[m.key_id].proc_project_id), null)
      name              = try(coalesce(tostring(m.metric.name)), null)
      display_name      = m.id
      filter            = try(coalesce(tostring(m.raw.filter)), null)
      description       = try(coalesce(tostring(m.raw.description)), null)
      bucket_name       = try(coalesce(tostring(m.raw.bucket_name)), null)
      value_extractor   = try(coalesce(tostring(m.raw.value_extractor)), null)
      label_extractors  = try({ for k, v in m.raw.label_extractor : k => (v == null ? "" : tostring(v)) if can(keys(m.raw.label_extractor)) }, {})
      metric_kind       = try(upper(coalesce(tostring(m.metric.kind))), null)
      value_type        = try(upper(coalesce(tostring(m.metric.type))), null)
      unit              = try(coalesce(tostring(m.metric.unit)), null)
      labels = [
        for l in m.labels : {
          id          = l.id
          path        = l.path
          key         = try(coalesce(tostring(l.raw.key)), null)
          description = try(coalesce(tostring(l.raw.description)), null)
          value_type  = try(upper(coalesce(tostring(l.raw.type))), "STRING")
        }
      ]
      bucket_options = can(keys(m.bucket_options)) ? {
        linear_buckets = can(keys(m.bucket_options.linear_buckets)) ? {
          num_finite_buckets = try(tonumber(m.bucket_options.linear_buckets.num_finite_buckets), null)
          width              = try(tonumber(m.bucket_options.linear_buckets.width), null)
          offset             = try(tonumber(m.bucket_options.linear_buckets.offset), null)
        } : null
        exponential_buckets = can(keys(m.bucket_options.exponential_buckets)) ? {
          num_finite_buckets = try(tonumber(m.bucket_options.exponential_buckets.num_finite_buckets), null)
          growth_factor      = try(tonumber(m.bucket_options.exponential_buckets.growth_factor), null)
          scale              = try(tonumber(m.bucket_options.exponential_buckets.scale), null)
        } : null
        explicit_buckets = can(keys(m.bucket_options.explicit_buckets)) ? {
          bounds = try([for b in m.bucket_options.explicit_buckets.bounds : tonumber(b) if !can(keys(m.bucket_options.explicit_buckets.bounds)) && b != null], [])
        } : null
      } : null
    }
  }

  # ---------------------------------------------------------------------------
  # Notification channels (created in the ops project).
  # ---------------------------------------------------------------------------
  notification_channels = {
    for key, c in local.items_raw.notification_channels : key => {
      key_id       = c.key_id
      id           = c.id
      path         = c.path
      project      = local.entries[c.key_id].ops_project_id
      present_keys = [for k, v in c.raw : k if try(coalesce(v), null) != null]
      display_name = try(coalesce(tostring(c.raw.name)), null)
      description  = try(coalesce(tostring(c.raw.description)), null)
      type         = try(lower(coalesce(tostring(c.raw.type))), null)
      gcp_type     = try(local.channel_gcp_types[lower(coalesce(tostring(c.raw.type)))], null)
      email        = try(coalesce(tostring(c.raw.email)), null)
      topic        = try(coalesce(tostring(c.raw.topic)), null)
      webhook_url  = try(coalesce(tostring(c.raw.webhook_url)), null)
      enabled      = try(coalesce(tobool(c.raw.enabled)), true)
      user_labels  = try({ for k, v in c.raw.user_labels : k => (v == null ? "" : tostring(v)) if can(keys(c.raw.user_labels)) }, {})
      # A token may come from the YAML or from the root module's webhook_auth_tokens variable.
      has_auth_token = try(coalesce(tostring(c.raw.auth_token)), null) != null || contains(var.webhook_auth_token_keys, key)
      # Channel-type specific labels. The webhook "url" label carries the token
      # and is assembled in the root module so the secret stays sensitive.
      labels = {
        for label, value in {
          email_address = try(coalesce(tostring(c.raw.email)), null)
          topic         = try(coalesce(tostring(c.raw.topic)), null)
        } : label => value
        if value != null && try(lower(tostring(c.raw.type)), "") == (label == "email_address" ? "email" : "pubsub")
      }
    }
  }

  # Tokens written directly in the YAML (exposed only through a sensitive output).
  webhook_auth_tokens_yaml = {
    for key, c in local.items_raw.notification_channels : key => tostring(c.raw.auth_token)
    if try(coalesce(tostring(c.raw.auth_token)), null) != null
  }

  # ---------------------------------------------------------------------------
  # Alert policies (created in the ops project).
  # ---------------------------------------------------------------------------
  policy_channel_refs = {
    for key, p in local.alert_policies_raw : key => try([for ch in p.channels : tostring(ch) if !can(keys(p.channels)) && ch != null], [])
  }

  alert_policies = {
    for key, p in local.alert_policies_raw : key => {
      key_id       = p.key_id
      id           = p.id
      path         = p.path
      project      = local.entries[p.key_id].ops_project_id
      present_keys = [for k, v in p.raw : k if try(coalesce(v), null) != null]
      display_name = try(coalesce(tostring(p.raw.name)), null)
      type         = try(upper(coalesce(tostring(p.raw.type))), null)
      description  = try(coalesce(tostring(p.raw.description)), null)
      combiner     = try(upper(coalesce(tostring(p.raw.combiner))), null)
      doc_content  = try(coalesce(tostring(p.raw.doc_content)), null)
      # The content actually sent with notifications (documentation.content).
      documentation_content = (
        var.include_policy_description_in_documentation && try(coalesce(tostring(p.raw.description)), null) != null && try(coalesce(tostring(p.raw.doc_content)), null) != null
        ? format("%s\n\n%s", tostring(p.raw.description), tostring(p.raw.doc_content))
        : try(coalesce(tostring(p.raw.doc_content)), null)
      )
      email_subject           = try(coalesce(tostring(p.raw.email_subject)), null)
      notification_rate_limit = lookup(local.durations, try(tostring(p.raw.incidents_per_duration), ""), null)
      auto_close              = lookup(local.durations, try(tostring(p.raw.active_duration), ""), null)
      enabled                 = try(coalesce(tobool(p.raw.enabled)), true)
      severity                = try(upper(coalesce(tostring(p.raw.severity))), null)
      user_labels             = try({ for k, v in p.raw.labels : k => (v == null ? "" : tostring(v)) if can(keys(p.raw.labels)) }, {})
      # Number of [CONDITION_ID]s, null when `conditions` is missing or not a mapping.
      condition_count = try(length(keys(p.raw.conditions)), null)

      # Each channel reference is resolved, in this order, as a [CHANNEL_ID] of
      # this entry, a "<KEY_ID>/<CHANNEL_ID>" of another entry (both: key) or
      # the full resource name of an existing channel (name).
      channels = [
        for ref in local.policy_channel_refs[key] : {
          ref = ref
          key = (
            contains(keys(local.items_raw.notification_channels), "${p.key_id}/${ref}") ? "${p.key_id}/${ref}" :
            contains(keys(local.items_raw.notification_channels), ref) ? ref : null
          )
          name = can(regex(local.patterns.channel_name, ref)) ? ref : null
        }
      ]

      # Conditions are ordered by [CONDITION_ID] (Terraform sorts mapping keys).
      conditions = [
        for c in p.conditions : {
          id                      = c.id
          path                    = c.path
          present_keys            = [for k, v in c.raw : k if try(coalesce(v), null) != null]
          display_name            = try(coalesce(tostring(c.raw.name)), null)
          type                    = try(lower(coalesce(tostring(c.raw.type))), null)
          filter                  = try(coalesce(tostring(c.raw.filter)), null)
          threshold_value         = try(tonumber(c.raw.threshold_value), null)
          query                   = try(coalesce(tostring(c.raw.query)), null)
          duration                = lookup(local.durations, try(tostring(c.raw.duration), ""), null)
          comparison              = try(upper(coalesce(tostring(c.raw.comparison))), null)
          label_extractors        = try({ for k, v in c.raw.label_extractors : k => (v == null ? "" : tostring(v)) if can(keys(c.raw.label_extractors)) }, {})
          evaluation_missing_data = try(upper(coalesce(tostring(c.raw.evaluation_missing_data))), null)
          evaluation_interval     = lookup(local.durations, try(tostring(c.raw.evaluation_interval), ""), null)
          labels                  = try({ for k, v in c.raw.labels : k => (v == null ? "" : tostring(v)) if can(keys(c.raw.labels)) }, {})
          rule_group              = try(coalesce(tostring(c.raw.rule_group)), null)
          alert_rule              = try(coalesce(tostring(c.raw.alert_rule)), null)
          denominator_filter      = try(coalesce(tostring(c.raw.denominator_filter)), null)
          # null unless count or percent is set (an empty trigger block is meaningless).
          trigger = try(tonumber(c.trigger.count), null) != null || try(tonumber(c.trigger.percent), null) != null ? {
            count   = try(tonumber(c.trigger.count), null)
            percent = try(tonumber(c.trigger.percent), null)
          } : null
          # Aggregations are applied in [AGG_ID] order (Terraform sorts mapping keys).
          aggregations = [
            for a in c.aggregations : {
              id                   = a.id
              path                 = a.path
              present_keys         = [for k, v in a.raw : k if try(coalesce(v), null) != null]
              alignment_period     = lookup(local.durations, try(tostring(a.raw.alignment_period), ""), null)
              per_series_aligner   = try(upper(coalesce(tostring(a.raw.per_series_aligner))), null)
              cross_series_reducer = try(upper(coalesce(tostring(a.raw.cross_series_reducer))), null)
              group_by_fields      = try([for f in a.raw.group_by_fields : tostring(f) if !can(keys(a.raw.group_by_fields)) && f != null], [])
            }
          ]
          denominator_aggregations = [
            for a in c.denominator_aggregations : {
              id                   = a.id
              path                 = a.path
              present_keys         = [for k, v in a.raw : k if try(coalesce(v), null) != null]
              alignment_period     = lookup(local.durations, try(tostring(a.raw.alignment_period), ""), null)
              per_series_aligner   = try(upper(coalesce(tostring(a.raw.per_series_aligner))), null)
              cross_series_reducer = try(upper(coalesce(tostring(a.raw.cross_series_reducer))), null)
              group_by_fields      = try([for f in a.raw.group_by_fields : tostring(f) if !can(keys(a.raw.group_by_fields)) && f != null], [])
            }
          ]
        }
      ]
    }
  }

  # ---------------------------------------------------------------------------
  # Custom services (created in the ops project).
  # ---------------------------------------------------------------------------
  services = {
    for key, s in local.items_raw.services : key => {
      key_id        = s.key_id
      id            = s.id
      path          = s.path
      project       = local.entries[s.key_id].ops_project_id
      display_name  = try(coalesce(tostring(s.raw.name)), null)
      resource_name = try(coalesce(tostring(s.raw.resource_name)), null)
      user_labels   = try({ for k, v in s.raw.labels : k => (v == null ? "" : tostring(v)) if can(keys(s.raw.labels)) }, {})
    }
  }

  # ---------------------------------------------------------------------------
  # SLOs. `service` is resolved, in this order, as a [SERVICE_ID] of the same
  # entry, a "<KEY_ID>/<SERVICE_ID>" of another entry (the SLO is created in
  # that service's ops project) or the full name
  # "projects/<project>/services/<id>" of an existing service (the SLO is
  # created in that project).
  # ---------------------------------------------------------------------------
  slo_service_keys = {
    for key, s in local.slos_raw : key => try(
      contains(keys(local.items_raw.services), "${s.key_id}/${tostring(s.raw.service)}") ? "${s.key_id}/${tostring(s.raw.service)}" :
      contains(keys(local.items_raw.services), tostring(s.raw.service)) ? tostring(s.raw.service) : null,
      null
    )
  }

  slos = {
    for key, s in local.slos_raw : key => {
      key_id              = s.key_id
      id                  = s.id
      path                = s.path
      present_keys        = [for k, v in s.raw : k if try(coalesce(v), null) != null]
      display_name        = try(coalesce(tostring(s.raw.name)), null)
      goal                = try(tonumber(s.raw.goal), null)
      service_ref         = try(coalesce(tostring(s.raw.service)), null)
      service_key         = local.slo_service_keys[key]
      external_service_id = local.slo_service_keys[key] != null ? null : try(regex(local.patterns.service_name, tostring(s.raw.service))[1], null)
      project = (
        local.slo_service_keys[key] != null
        ? local.services[local.slo_service_keys[key]].project
        : try(regex(local.patterns.service_name, tostring(s.raw.service))[0], local.entries[s.key_id].ops_project_id)
      )
      rolling_period_days = try(tonumber(s.raw.rolling_days), null)
      calendar_period     = try(upper(coalesce(tostring(s.raw.calendar_period))), null)
      user_labels         = try({ for k, v in s.raw.labels : k => (v == null ? "" : tostring(v)) if can(keys(s.raw.labels)) }, {})

      basic_sli = can(keys(s.basic_sli)) ? {
        latency_threshold = lookup(local.durations, try(tostring(s.basic_sli.threshold), ""), null)
      } : null

      request_based_sli = can(keys(s.request_based_sli)) ? {
        good_total_ratio = can(keys(s.request_based_sli.total_ratio)) ? {
          good_service_filter = try(coalesce(tostring(s.request_based_sli.total_ratio.good_service_filter)), null)
          bad_service_filter  = try(coalesce(tostring(s.request_based_sli.total_ratio.bad_service_filter)), null)
        } : null
        distribution_cut = can(keys(s.request_based_sli.distribution_cut)) ? {
          distribution_filter = try(coalesce(tostring(s.request_based_sli.distribution_cut.filter)), null)
          range_min           = try(tonumber(s.request_based_sli.distribution_cut.range.min), null)
          range_max           = try(tonumber(s.request_based_sli.distribution_cut.range.max), null)
        } : null
      } : null

      windows_based_sli = can(keys(s.window_based_sli)) ? {
        window_period          = lookup(local.durations, try(tostring(s.window_based_sli.period), ""), null)
        good_bad_metric_filter = try(coalesce(tostring(s.window_based_sli.good_bad_metric_filter)), null)
        good_total_ratio_threshold = can(keys(s.window_based_sli.total_ratio_threshold)) ? {
          threshold = try(tonumber(s.window_based_sli.total_ratio_threshold.threshold), null)
          good_total_ratio = can(keys(s.window_based_sli.total_ratio_threshold.total_ratio)) ? {
            good_service_filter = try(coalesce(tostring(s.window_based_sli.total_ratio_threshold.total_ratio.good_service_filter)), null)
            bad_service_filter  = try(coalesce(tostring(s.window_based_sli.total_ratio_threshold.total_ratio.bad_service_filter)), null)
          } : null
          distribution_cut = can(keys(s.window_based_sli.total_ratio_threshold.distribution_cut)) ? {
            distribution_filter = try(coalesce(tostring(s.window_based_sli.total_ratio_threshold.distribution_cut.filter)), null)
            range_min           = try(tonumber(s.window_based_sli.total_ratio_threshold.distribution_cut.range.min), null)
            range_max           = try(tonumber(s.window_based_sli.total_ratio_threshold.distribution_cut.range.max), null)
          } : null
        } : null
        metric_mean_in_range = can(keys(s.window_based_sli.metric_mean_in_range)) ? {
          time_series = try(coalesce(tostring(s.window_based_sli.metric_mean_in_range.time_series)), null)
          range_min   = try(tonumber(s.window_based_sli.metric_mean_in_range.range.min), null)
          range_max   = try(tonumber(s.window_based_sli.metric_mean_in_range.range.max), null)
        } : null
        metric_sum_in_range = can(keys(s.window_based_sli.metric_sum_in_range)) ? {
          time_series = try(coalesce(tostring(s.window_based_sli.metric_sum_in_range.time_series)), null)
          range_min   = try(tonumber(s.window_based_sli.metric_sum_in_range.range.min), null)
          range_max   = try(tonumber(s.window_based_sli.metric_sum_in_range.range.max), null)
        } : null
      } : null
    }
  }
}
