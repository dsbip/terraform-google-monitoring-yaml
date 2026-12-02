# -----------------------------------------------------------------------------
# Stage 3 - validate
#
# Produces local.errors: a list of human readable messages, each prefixed with
# the YAML path of the offending value. The root module refuses to plan when
# the list is not empty, so an invalid file never reaches the Google APIs.
#
# Note: Terraform 1.5 does not short-circuit `&&`, so rules guard null values
# with conditionals (`x == null ? false : <check>`) instead.
# -----------------------------------------------------------------------------

locals {
  # ---------------------------------------------------------------------------
  # Every fixed-shape mapping of the document: { path, kind, value }.
  # ---------------------------------------------------------------------------
  nodes = concat(
    [for key_id, entry in local.entries_raw : { path = "monitoring.${key_id}", kind = "entry", value = entry }],

    [for key, d in local.items_raw.dashboards : { path = d.path, kind = "dashboard", value = d.raw }],

    flatten([
      for key, m in local.logging_metrics_raw : [
        for n in [
          { suffix = "", kind = "logging_metric", value = m.raw },
          { suffix = ".metric", kind = "metric", value = m.metric },
          { suffix = ".bucket_options", kind = "bucket_options", value = m.bucket_options },
          { suffix = ".bucket_options.linear_buckets", kind = "linear_buckets", value = try(m.bucket_options.linear_buckets, null) },
          { suffix = ".bucket_options.exponential_buckets", kind = "exponential_buckets", value = try(m.bucket_options.exponential_buckets, null) },
          { suffix = ".bucket_options.explicit_buckets", kind = "explicit_buckets", value = try(m.bucket_options.explicit_buckets, null) },
        ] : { path = "${m.path}${n.suffix}", kind = n.kind, value = n.value } if can(keys(n.value))
      ]
    ]),
    flatten([for key, m in local.logging_metrics_raw : [for l in m.labels : { path = l.path, kind = "metric_label", value = l.raw }]]),

    [for key, c in local.items_raw.notification_channels : { path = c.path, kind = "channel", value = c.raw }],

    [for key, p in local.alert_policies_raw : { path = p.path, kind = "policy", value = p.raw }],
    flatten([for key, p in local.alert_policies_raw : [for c in p.conditions : { path = c.path, kind = "condition", value = c.raw }]]),
    flatten([for key, p in local.alert_policies_raw : [for c in p.conditions : { path = "${c.path}.trigger", kind = "trigger", value = c.trigger } if can(keys(c.trigger))]]),
    flatten([for key, p in local.alert_policies_raw : [for c in p.conditions : [for a in concat(c.aggregations, c.denominator_aggregations) : { path = a.path, kind = "aggregation", value = a.raw }]]]),

    [for key, s in local.items_raw.services : { path = s.path, kind = "service", value = s.raw }],

    flatten([
      for key, s in local.slos_raw : [
        for n in [
          { suffix = "", kind = "slo", value = s.raw },
          { suffix = ".basic_sli", kind = "basic_sli", value = s.basic_sli },
          { suffix = ".request_based_sli", kind = "request_based_sli", value = s.request_based_sli },
          { suffix = ".request_based_sli.total_ratio", kind = "total_ratio", value = try(s.request_based_sli.total_ratio, null) },
          { suffix = ".request_based_sli.distribution_cut", kind = "distribution_cut", value = try(s.request_based_sli.distribution_cut, null) },
          { suffix = ".request_based_sli.distribution_cut.range", kind = "range", value = try(s.request_based_sli.distribution_cut.range, null) },
          { suffix = ".window_based_sli", kind = "window_based_sli", value = s.window_based_sli },
          { suffix = ".window_based_sli.total_ratio_threshold", kind = "total_ratio_threshold", value = try(s.window_based_sli.total_ratio_threshold, null) },
          { suffix = ".window_based_sli.total_ratio_threshold.total_ratio", kind = "total_ratio", value = try(s.window_based_sli.total_ratio_threshold.total_ratio, null) },
          { suffix = ".window_based_sli.total_ratio_threshold.distribution_cut", kind = "distribution_cut", value = try(s.window_based_sli.total_ratio_threshold.distribution_cut, null) },
          { suffix = ".window_based_sli.total_ratio_threshold.distribution_cut.range", kind = "range", value = try(s.window_based_sli.total_ratio_threshold.distribution_cut.range, null) },
          { suffix = ".window_based_sli.metric_mean_in_range", kind = "metric_in_range", value = try(s.window_based_sli.metric_mean_in_range, null) },
          { suffix = ".window_based_sli.metric_mean_in_range.range", kind = "range", value = try(s.window_based_sli.metric_mean_in_range.range, null) },
          { suffix = ".window_based_sli.metric_sum_in_range", kind = "metric_in_range", value = try(s.window_based_sli.metric_sum_in_range, null) },
          { suffix = ".window_based_sli.metric_sum_in_range.range", kind = "range", value = try(s.window_based_sli.metric_sum_in_range.range, null) },
        ] : { path = "${s.path}${n.suffix}", kind = n.kind, value = n.value } if can(keys(n.value))
      ]
    ]),
  )

  # ---------------------------------------------------------------------------
  # Generic, schema driven checks.
  # ---------------------------------------------------------------------------
  errors_unknown_keys = flatten([
    for n in local.nodes : [
      for key in keys(n.value) : "${n.path}: unknown key '${key}' (allowed keys: ${join(", ", keys(local.schemas[n.kind]))})"
      if !contains(keys(local.schemas[n.kind]), key)
    ]
  ])

  errors_required = flatten([
    for n in local.nodes : [
      for field, spec in local.schemas[n.kind] : "${n.path}: '${field}' is required"
      if spec.required && try(coalesce(n.value[field]), null) == null
    ]
  ])

  # An empty value ("" or null) counts as "not set" and is not type checked.
  errors_types = flatten([
    for n in local.nodes : [
      for field, spec in local.schemas[n.kind] : "${n.path}.${field}: ${local.type_descriptions[spec.type]}"
      if try(coalesce(n.value[field]), null) == null ? false : !(
        spec.type == "string" ? can(tostring(n.value[field])) :
        spec.type == "number" ? can(tonumber(n.value[field])) :
        spec.type == "bool" ? can(tobool(n.value[field])) :
        spec.type == "duration" ? try(local.durations[tostring(n.value[field])] != null, false) :
        spec.type == "mapping" ? can(keys(n.value[field])) :
        spec.type == "idmap" ? can(keys(n.value[field])) :
        spec.type == "string_map" ? try(alltrue([for v in values(n.value[field]) : can(tostring(v))]), false) :
        spec.type == "string_list" ? !can(keys(n.value[field])) && try(alltrue([for v in n.value[field] : v == null ? false : can(tostring(v))]), false) :
        spec.type == "number_list" ? !can(keys(n.value[field])) && try(alltrue([for v in n.value[field] : v == null ? false : can(tonumber(v))]), false) :
        false
      )
    ]
  ])

  # Every item of an ID mapping ([DASHBOARD_ID], [CONDITION_ID], ...) must be a
  # mapping itself; anything else (including an empty value) would be ignored.
  errors_idmap_items = flatten([
    for n in local.nodes : [
      for field, spec in local.schemas[n.kind] : [
        for id, item in n.value[field] : "${n.path}.${field}.${id}: must be a mapping"
        if !can(keys(item))
      ] if spec.type == "idmap" && can(keys(n.value[field]))
    ]
  ])

  # ---------------------------------------------------------------------------
  # Document and proc/ops entries.
  # ---------------------------------------------------------------------------
  errors_document = concat(
    local.config_file_exists ? [] : ["${var.config_file}: file not found"],
    !local.config_file_exists || local.document_has_monitoring_key ? [] : ["${var.config_file}: the YAML document must contain a top-level 'monitoring' mapping (see structure.yaml)"],
    # Top-level keys starting with "x-" are free-form, e.g. to hold YAML anchors.
    [
      for key in try(keys(local.document), []) : "unknown top-level key '${key}' (only 'monitoring' is read; prefix a key with 'x-' to keep e.g. YAML anchors there)"
      if key != "monitoring" && !startswith(key, "x-")
    ],
    local.monitoring_raw == null || local.monitoring_is_mapping ? [] : ["monitoring: must be a mapping of [KEY_ID] => entry"],
    [for key_id, entry in local.monitoring : "monitoring.${key_id}: must be a mapping" if !can(keys(entry))],
    [for key_id, e in local.entries : "monitoring.${key_id}: the KEY_ID must not contain '/'" if length(regexall("/", key_id)) > 0],
    [
      for key_id, e in local.entries : "monitoring.${key_id}.proc_project_id: '${e.proc_project_id}' is not a valid project ID or project number"
      if e.proc_project_id == null ? false : !can(regex(local.patterns.project_id, e.proc_project_id))
    ],
    [
      for key_id, e in local.entries : "monitoring.${key_id}.ops_project_id: '${e.ops_project_id}' is not a valid project ID or project number"
      if e.ops_project_id == null ? false : !can(regex(local.patterns.project_id, e.ops_project_id))
    ],
  )

  # ---------------------------------------------------------------------------
  # Dashboards.
  # ---------------------------------------------------------------------------
  errors_dashboards = concat(
    [
      for key, d in local.dashboards : "${d.path}.json_filepath: file '${d.json_file}' does not exist"
      if d.json_file == null ? false : !try(fileexists(d.json_file), false)
    ],
    [
      for key, d in local.dashboards : "${d.path}.json_filepath: '${d.json_file}' must contain a JSON object (a Cloud Monitoring dashboard definition)"
      if d.json_file == null ? false : (try(fileexists(d.json_file), false) && !can(keys(local.dashboard_documents[key])))
    ],
  )

  # ---------------------------------------------------------------------------
  # Logging metrics.
  # ---------------------------------------------------------------------------
  bucket_numbers = flatten([
    for key, m in local.logging_metrics : [
      for spec in [
        { field = "linear_buckets.num_finite_buckets", value = try(m.bucket_options.linear_buckets.num_finite_buckets, null), rule = "positive_integer" },
        { field = "linear_buckets.width", value = try(m.bucket_options.linear_buckets.width, null), rule = "positive" },
        { field = "exponential_buckets.num_finite_buckets", value = try(m.bucket_options.exponential_buckets.num_finite_buckets, null), rule = "positive_integer" },
        { field = "exponential_buckets.growth_factor", value = try(m.bucket_options.exponential_buckets.growth_factor, null), rule = "greater_than_one" },
        { field = "exponential_buckets.scale", value = try(m.bucket_options.exponential_buckets.scale, null), rule = "positive" },
      ] : { path = "${m.path}.bucket_options.${spec.field}", value = spec.value, rule = spec.rule } if spec.value != null
    ]
  ])

  errors_logging_metrics = concat(
    [
      for key, m in local.logging_metrics : "${m.path}.metric.name: '${m.name}' is not a valid metric name (up to 100 characters from A-Z a-z 0-9 _-.,+!*'()%/ and it must not start with '/')"
      if m.name == null ? false : !can(regex(local.patterns.metric_name, m.name))
    ],
    [
      for key, m in local.logging_metrics : "${m.path}.metric.kind: '${m.metric_kind}' is not valid, expected one of ${join(", ", local.enums.metric_kind)}"
      if m.metric_kind == null ? false : !contains(local.enums.metric_kind, m.metric_kind)
    ],
    [
      for key, m in local.logging_metrics : "${m.path}.metric.type: '${m.value_type}' is not valid, expected one of ${join(", ", local.enums.metric_value_type)}"
      if m.value_type == null ? false : !contains(local.enums.metric_value_type, m.value_type)
    ],
    [
      for key, m in local.logging_metrics : "${m.path}.metric.unit: only applicable when metric.type is INT64, DOUBLE or DISTRIBUTION"
      if m.unit == null || m.value_type == null ? false : !contains(["INT64", "DOUBLE", "DISTRIBUTION"], m.value_type)
    ],
    [
      for key, m in local.logging_metrics : "${m.path}.metric.kind: DISTRIBUTION metrics must use kind DELTA"
      if m.value_type == "DISTRIBUTION" && m.metric_kind != null && m.metric_kind != "DELTA"
    ],
    [
      for key, m in local.logging_metrics : "${m.path}: 'value_extractor' is required when metric.type is DISTRIBUTION"
      if m.value_type == "DISTRIBUTION" && m.value_extractor == null
    ],
    [
      for key, m in local.logging_metrics : "${m.path}: 'bucket_options' is required when metric.type is DISTRIBUTION (histogram bucket layout, see README)"
      if m.value_type == "DISTRIBUTION" && m.bucket_options == null
    ],
    [
      for key, m in local.logging_metrics : "${m.path}.bucket_options: only applicable when metric.type is DISTRIBUTION"
      if m.bucket_options != null && m.value_type != null && m.value_type != "DISTRIBUTION"
    ],
    [
      for key, m in local.logging_metrics : "${m.path}.bucket_options: exactly one of linear_buckets, exponential_buckets or explicit_buckets must be set"
      if m.bucket_options == null ? false : length([for b in [m.bucket_options.linear_buckets, m.bucket_options.exponential_buckets, m.bucket_options.explicit_buckets] : b if b != null]) != 1
    ],
    [for b in local.bucket_numbers : "${b.path}: must be a whole number greater than 0" if b.rule == "positive_integer" && !(b.value > 0 && floor(b.value) == b.value)],
    [for b in local.bucket_numbers : "${b.path}: must be greater than 0" if b.rule == "positive" && !(b.value > 0)],
    [for b in local.bucket_numbers : "${b.path}: must be greater than 1" if b.rule == "greater_than_one" && !(b.value > 1)],
    [
      for key, m in local.logging_metrics : "${m.path}.bucket_options.explicit_buckets.bounds: must contain at least one value, in strictly increasing order"
      if try(m.bucket_options.explicit_buckets, null) == null ? false : (
        length(m.bucket_options.explicit_buckets.bounds) == 0 ||
        anytrue([for i in range(1, max(1, length(m.bucket_options.explicit_buckets.bounds))) : m.bucket_options.explicit_buckets.bounds[i] <= m.bucket_options.explicit_buckets.bounds[i - 1]])
      )
    ],
    flatten([
      for key, m in local.logging_metrics : [
        for l in m.labels : "${l.path}.type: '${l.value_type}' is not valid, expected one of ${join(", ", local.enums.label_value_type)}"
        if !contains(local.enums.label_value_type, l.value_type)
      ]
    ]),
    flatten([
      for key, m in local.logging_metrics : [
        for label_key, ids in { for l in m.labels : l.key => l.id... if l.key != null } :
        "${m.path}.metric.labels: label key '${label_key}' is defined more than once (${join(", ", ids)})"
        if length(ids) > 1
      ]
    ]),
    flatten([
      for key, m in local.logging_metrics : [
        for l in m.labels : "${l.path}: label '${l.key}' has no extractor in label_extractor (every metric label needs a matching label_extractor entry)"
        if l.key == null ? false : !contains(keys(m.label_extractors), l.key)
      ]
    ]),
    flatten([
      for key, m in local.logging_metrics : [
        for label_key in keys(m.label_extractors) : "${m.path}.label_extractor.${label_key}: there is no metric label with key '${label_key}' (declare it under metric.labels)"
        if !contains([for l in m.labels : l.key if l.key != null], label_key)
      ]
    ]),
    flatten([
      for key, m in local.logging_metrics : [
        for label_key, extractor in m.label_extractors : "${m.path}.label_extractor.${label_key}: the extractor expression must not be empty"
        if extractor == ""
      ]
    ]),
    [
      for key, m in local.logging_metrics : "${m.path}.bucket_name: must be a full log bucket name like 'projects/<project>/locations/<location>/buckets/<bucket>'"
      if m.bucket_name == null ? false : !can(regex(local.patterns.bucket_name, m.bucket_name))
    ],
    [
      for key, m in local.logging_metrics : "${m.path}.project_id: '${m.project_from_yaml}' is not a valid project ID or project number"
      if m.project_from_yaml == null ? false : !can(regex(local.patterns.project_id, m.project_from_yaml))
    ],
    [
      for project_and_name, paths in { for key, m in local.logging_metrics : "${m.project}/${m.name}" => m.path... if m.project != null && m.name != null } :
      "logging metric '${project_and_name}' is defined more than once (${join(", ", paths)})"
      if length(paths) > 1
    ],
  )

  # ---------------------------------------------------------------------------
  # Notification channels.
  # ---------------------------------------------------------------------------
  errors_channels = concat(
    [
      for key, c in local.notification_channels : "${c.path}.type: '${c.type}' is not valid, expected one of ${join(", ", local.enums.channel_type)}"
      if c.type == null ? false : !contains(local.enums.channel_type, c.type)
    ],
    [for key, c in local.notification_channels : "${c.path}: 'email' is required for channels of type 'email'" if c.type == "email" && c.email == null],
    [for key, c in local.notification_channels : "${c.path}: 'topic' is required for channels of type 'pubsub'" if c.type == "pubsub" && c.topic == null],
    [for key, c in local.notification_channels : "${c.path}: 'webhook_url' is required for channels of type 'webhook_auth_token'" if c.type == "webhook_auth_token" && c.webhook_url == null],
    [
      for key, c in local.notification_channels : "${c.path}: 'auth_token' is required for channels of type 'webhook_auth_token' (set it in the YAML or pass it through the webhook_auth_tokens variable)"
      if c.type == "webhook_auth_token" && !c.has_auth_token
    ],
    [
      for key, c in local.notification_channels : "${c.path}.email: '${c.email}' is not a valid email address"
      if c.email == null ? false : !can(regex(local.patterns.email, c.email))
    ],
    [
      for key, c in local.notification_channels : "${c.path}.topic: '${c.topic}' must be a full topic name like 'projects/<project>/topics/<topic>'"
      if c.topic == null ? false : !can(regex(local.patterns.topic, c.topic))
    ],
    [
      for key, c in local.notification_channels : "${c.path}.webhook_url: must be an http:// or https:// URL"
      if c.webhook_url == null ? false : !can(regex(local.patterns.url, c.webhook_url))
    ],
    [
      for key, c in local.notification_channels : "${c.path}.webhook_url: must not already contain the '${var.webhook_token_query_parameter}' query parameter, provide the token through 'auth_token' instead"
      if c.webhook_url == null ? false : can(regex("[?&]${replace(var.webhook_token_query_parameter, ".", "\\.")}=", c.webhook_url))
    ],
    # Unknown keys are already reported by errors_unknown_keys.
    flatten([
      for key, c in local.notification_channels : [
        for field in c.present_keys : "${c.path}.${field}: not applicable to channels of type '${c.type}'"
        if contains(keys(local.schemas.channel), field) && !contains(local.channel_fields_by_type[c.type], field)
      ] if contains(local.enums.channel_type, coalesce(c.type, "-"))
    ]),
    [
      for key in var.webhook_auth_token_keys : "webhook_auth_tokens: '${key}' does not match a notification channel of type 'webhook_auth_token' (keys must be \"<KEY_ID>/<CHANNEL_ID>\")"
      if try(local.notification_channels[key].type, null) != "webhook_auth_token"
    ],
  )

  # ---------------------------------------------------------------------------
  # User labels (channels, policies, services, SLOs) share the same API rules.
  # ---------------------------------------------------------------------------
  user_label_sets = concat(
    [for key, c in local.notification_channels : { path = "${c.path}.user_labels", labels = c.user_labels }],
    [for key, p in local.alert_policies : { path = "${p.path}.labels", labels = p.user_labels }],
    [for key, s in local.services : { path = "${s.path}.labels", labels = s.user_labels }],
    [for key, s in local.slos : { path = "${s.path}.labels", labels = s.user_labels }],
  )

  errors_user_labels = concat(
    [for set in local.user_label_sets : "${set.path}: at most 64 labels are allowed" if length(set.labels) > 64],
    flatten([
      for set in local.user_label_sets : [
        for k, v in set.labels : "${set.path}.${k}: invalid label key (must start with a lowercase letter and contain only lowercase letters, digits, '_' or '-', max 63 characters)"
        if !can(regex(local.patterns.label_key, k))
      ]
    ]),
    flatten([
      for set in local.user_label_sets : [
        for k, v in set.labels : "${set.path}.${k}: invalid label value '${v}' (only lowercase letters, digits, '_' or '-' are allowed, max 63 characters)"
        if !can(regex(local.patterns.label_value, v))
      ]
    ]),
  )

  # ---------------------------------------------------------------------------
  # Alert policies.
  # ---------------------------------------------------------------------------
  errors_policies = concat(
    [
      for key, p in local.alert_policies : "${p.path}.type: '${p.type}' is not valid, expected one of ${join(", ", local.enums.policy_type)}"
      if p.type == null ? false : !contains(local.enums.policy_type, p.type)
    ],
    [
      for key, p in local.alert_policies : "${p.path}.combiner: '${p.combiner}' is not valid, expected one of ${join(", ", local.enums.combiner)}"
      if p.combiner == null ? false : !contains(local.enums.combiner, p.combiner)
    ],
    [
      for key, p in local.alert_policies : "${p.path}.severity: '${p.severity}' is not valid, expected one of ${join(", ", local.enums.severity)}"
      if p.severity == null ? false : !contains(local.enums.severity, p.severity)
    ],
    [
      for key, p in local.alert_policies : "${p.path}.conditions: a policy must have between 1 and 6 conditions (found ${p.condition_count})"
      if p.condition_count == null ? false : (p.condition_count == 0 || p.condition_count > 6)
    ],
    [
      for key, p in local.alert_policies : "${p.path}.doc_content: the documentation content must not exceed 8192 characters${var.include_policy_description_in_documentation ? " (including the prepended description)" : ""}"
      if p.documentation_content == null ? false : length(p.documentation_content) > 8192
    ],
    [
      for key, p in local.alert_policies : "${p.path}.email_subject: must not exceed 10240 characters"
      if p.email_subject == null ? false : length(p.email_subject) > 10240
    ],
    flatten([
      for key, p in local.alert_policies : [
        for ch in p.channels : "${p.path}.channels: '${ch.ref}' is neither a [CHANNEL_ID] of monitoring.${p.key_id}.notification_channels, a \"<KEY_ID>/<CHANNEL_ID>\" of another entry, nor a channel resource name 'projects/<project>/notificationChannels/<id>'"
        if ch.key == null && ch.name == null
      ]
    ]),
    # Cloud Monitoring only notifies channels of the policy's own project.
    flatten([
      for key, p in local.alert_policies : [
        for ch in p.channels : "${p.path}.channels: channel '${ch.ref}' is created in project '${local.notification_channels[ch.key].project}' but this policy is created in project '${p.project}'; a policy can only use notification channels of its own project"
        if ch.key == null || p.project == null ? false : (
          local.notification_channels[ch.key].project == null ? false : local.notification_channels[ch.key].project != p.project
        )
      ]
    ]),
    [
      for key, p in local.alert_policies : "${p.path}.channels: contains duplicate entries"
      if length(p.channels) != length(distinct([for ch in p.channels : ch.ref]))
    ],
    [
      for key, p in local.alert_policies : "${p.path}: a LOG policy must have exactly one condition (Cloud Monitoring does not allow other conditions next to a log-match condition)"
      if p.type != "LOG" || p.condition_count == null ? false : p.condition_count > 1
    ],
    [
      for key, p in local.alert_policies : "${p.path}: 'incidents_per_duration' is required for policies of type LOG (it sets the notification rate limit)"
      if p.type == "LOG" && !contains(p.present_keys, "incidents_per_duration")
    ],
    [
      for key, p in local.alert_policies : "${p.path}.incidents_per_duration: only applicable to policies of type LOG (Cloud Monitoring only rate-limits log-based alerts)"
      if p.type != null && p.type != "LOG" && contains(p.present_keys, "incidents_per_duration")
    ],
    [
      for key, p in local.alert_policies : "${p.path}.incidents_per_duration: must be a whole number of seconds greater than 0"
      if p.notification_rate_limit == null ? false : !(local.duration_seconds[p.notification_rate_limit] > 0 && floor(local.duration_seconds[p.notification_rate_limit]) == local.duration_seconds[p.notification_rate_limit])
    ],
    [
      for key, p in local.alert_policies : "${p.path}.active_duration: must be a whole number of seconds greater than 0"
      if p.auto_close == null ? false : !(local.duration_seconds[p.auto_close] > 0 && floor(local.duration_seconds[p.auto_close]) == local.duration_seconds[p.auto_close])
    ],
    flatten([
      for key, p in local.alert_policies : [
        for c in p.conditions : "${c.path}.type: conditions of type '${c.type}' are not allowed in a policy of type '${p.type}' (allowed: ${join(", ", local.condition_types_by_policy_type[p.type])})"
        if c.type == null || p.type == null ? false : (
          !contains(local.enums.policy_type, p.type) ? false : (
            contains(local.enums.condition_type, c.type) && !contains(local.condition_types_by_policy_type[p.type], c.type)
          )
        )
      ]
    ]),
  )

  # ---------------------------------------------------------------------------
  # Alert policy conditions.
  # ---------------------------------------------------------------------------
  conditions_flat = flatten([for key, p in local.alert_policies : p.conditions])

  errors_conditions = concat(
    [
      for c in local.conditions_flat : "${c.path}.type: '${c.type}' is not valid, expected one of ${join(", ", local.enums.condition_type)}"
      if c.type == null ? false : !contains(local.enums.condition_type, c.type)
    ],
    flatten([
      for c in local.conditions_flat : [
        for field in local.condition_required_by_type[c.type] : "${c.path}: '${field}' is required for conditions of type '${c.type}'"
        if !contains(c.present_keys, field)
      ] if contains(local.enums.condition_type, coalesce(c.type, "-"))
    ]),
    # Unknown keys are already reported by errors_unknown_keys.
    flatten([
      for c in local.conditions_flat : [
        for field in c.present_keys : "${c.path}.${field}: not applicable to conditions of type '${c.type}'"
        if contains(keys(local.schemas.condition), field) && !contains(local.condition_fields_by_type[c.type], field)
      ] if contains(local.enums.condition_type, coalesce(c.type, "-"))
    ]),
    [
      for c in local.conditions_flat : "${c.path}.filter: must not exceed 2048 characters"
      if !contains(["threshold", "absent"], coalesce(c.type, "-")) || c.filter == null ? false : length(c.filter) > 2048
    ],
    [
      for c in local.conditions_flat : "${c.path}.denominator_filter: must not exceed 2048 characters"
      if c.denominator_filter == null ? false : length(c.denominator_filter) > 2048
    ],
    [
      for c in local.conditions_flat : "${c.path}.comparison: '${c.comparison}' is not supported, expected COMPARISON_GT or COMPARISON_LT (the only comparisons the Cloud Monitoring API accepts for threshold conditions)"
      if c.type != "threshold" || c.comparison == null ? false : !contains(local.enums.comparison, c.comparison)
    ],
    [
      for c in local.conditions_flat : "${c.path}.evaluation_missing_data: '${c.evaluation_missing_data}' is not valid, expected one of ${join(", ", local.enums.evaluation_missing)}"
      if c.type != "threshold" || c.evaluation_missing_data == null ? false : !contains(local.enums.evaluation_missing, c.evaluation_missing_data)
    ],
    [
      for c in local.conditions_flat : "${c.path}.evaluation_missing_data: requires 'duration' to be at least 60s"
      if c.type != "threshold" || c.evaluation_missing_data == null || c.duration == null ? false : local.duration_seconds[c.duration] < 60
    ],
    [
      for c in local.conditions_flat : "${c.path}.duration: must be a multiple of 60 seconds for threshold conditions (e.g. 0s, 60s, 120s)"
      if c.type != "threshold" || c.duration == null ? false : local.duration_seconds[c.duration] % 60 != 0
    ],
    [
      for c in local.conditions_flat : "${c.path}.duration: must be at least 120s and a multiple of 60 seconds for absent conditions"
      if c.type != "absent" || c.duration == null ? false : (local.duration_seconds[c.duration] < 120 || local.duration_seconds[c.duration] % 60 != 0)
    ],
    [
      for c in local.conditions_flat : "${c.path}.evaluation_interval: must be a positive multiple of 30 seconds"
      if c.type != "promql" || c.evaluation_interval == null ? false : !(local.duration_seconds[c.evaluation_interval] > 0 && local.duration_seconds[c.evaluation_interval] % 30 == 0)
    ],
    [
      for c in local.conditions_flat : "${c.path}.alert_rule: '${c.alert_rule}' must be a valid Prometheus label name ([a-zA-Z_][a-zA-Z0-9_]*)"
      if c.type != "promql" || c.alert_rule == null ? false : !can(regex(local.patterns.prom_label, c.alert_rule))
    ],
    [
      for c in local.conditions_flat : "${c.path}.alert_rule: must not exceed 2048 characters"
      if c.type != "promql" || c.alert_rule == null ? false : length(c.alert_rule) > 2048
    ],
    [
      for c in local.conditions_flat : "${c.path}.rule_group: must not exceed 2048 characters"
      if c.type != "promql" || c.rule_group == null ? false : length(c.rule_group) > 2048
    ],
    flatten([
      for c in local.conditions_flat : [
        for k, v in c.labels : "${c.path}.labels.${k}: label names must be valid Prometheus label names ([a-zA-Z_][a-zA-Z0-9_]*)"
        if !can(regex(local.patterns.prom_label, k))
      ] if c.type == "promql"
    ]),
    flatten([
      for c in local.conditions_flat : [
        for label_key, extractor in c.label_extractors : "${c.path}.label_extractors.${label_key}: the extractor expression must not be empty"
        if extractor == ""
      ] if c.type == "matched_log"
    ]),
    [
      for c in local.conditions_flat : "${c.path}.trigger: set either 'count' or 'percent', not both"
      if c.trigger == null ? false : (c.trigger.count != null && c.trigger.percent != null)
    ],
    [
      for c in local.conditions_flat : "${c.path}.trigger.count: must be a whole number greater than 0"
      if try(c.trigger.count, null) == null ? false : !(c.trigger.count > 0 && floor(c.trigger.count) == c.trigger.count)
    ],
    [
      for c in local.conditions_flat : "${c.path}.trigger.percent: must be greater than 0 and at most 100"
      if try(c.trigger.percent, null) == null ? false : !(c.trigger.percent > 0 && c.trigger.percent <= 100)
    ],
    [
      for c in local.conditions_flat : "${c.path}.denominator_aggregations: requires 'denominator_filter' (the denominator time series of the ratio)"
      if c.type == "threshold" && length(c.denominator_aggregations) > 0 && c.denominator_filter == null
    ],
  )

  # ---------------------------------------------------------------------------
  # Aggregations (aggregations and denominator_aggregations).
  # ---------------------------------------------------------------------------
  aggregations_flat = flatten([for c in local.conditions_flat : concat(c.aggregations, c.denominator_aggregations)])

  errors_aggregations = concat(
    [
      for a in local.aggregations_flat : "${a.path}.per_series_aligner: '${a.per_series_aligner}' is not valid, expected one of ${join(", ", local.enums.per_series_aligner)}"
      if a.per_series_aligner == null ? false : !contains(local.enums.per_series_aligner, a.per_series_aligner)
    ],
    [
      for a in local.aggregations_flat : "${a.path}.cross_series_reducer: '${a.cross_series_reducer}' is not valid, expected one of ${join(", ", local.enums.cross_series_reducer)}"
      if a.cross_series_reducer == null ? false : !contains(local.enums.cross_series_reducer, a.cross_series_reducer)
    ],
    [
      for a in local.aggregations_flat : "${a.path}.alignment_period: must be a whole number of seconds between 60s and 90000s (25 hours) for alerting policies"
      if a.alignment_period == null ? false : !(local.duration_seconds[a.alignment_period] >= 60 && local.duration_seconds[a.alignment_period] <= 90000 && floor(local.duration_seconds[a.alignment_period]) == local.duration_seconds[a.alignment_period])
    ],
    [
      for a in local.aggregations_flat : "${a.path}: 'alignment_period' is required when per_series_aligner is set to something other than ALIGN_NONE"
      if a.per_series_aligner == null || a.per_series_aligner == "ALIGN_NONE" ? false : !contains(a.present_keys, "alignment_period")
    ],
    [
      for a in local.aggregations_flat : "${a.path}: cross_series_reducer requires per_series_aligner to be set to something other than ALIGN_NONE"
      if a.cross_series_reducer == null || a.cross_series_reducer == "REDUCE_NONE" ? false : (a.per_series_aligner == null || a.per_series_aligner == "ALIGN_NONE")
    ],
    [
      for a in local.aggregations_flat : "${a.path}: cross_series_reducer requires 'alignment_period'"
      if a.cross_series_reducer == null || a.cross_series_reducer == "REDUCE_NONE" ? false : !contains(a.present_keys, "alignment_period")
    ],
  )

  # ---------------------------------------------------------------------------
  # SLOs.
  # ---------------------------------------------------------------------------
  slo_ranges = flatten([
    for key, s in local.slos : [
      for r in [
        { path = "${s.path}.request_based_sli.distribution_cut.range", spec = try(s.request_based_sli.distribution_cut, null) },
        { path = "${s.path}.window_based_sli.total_ratio_threshold.distribution_cut.range", spec = try(s.windows_based_sli.good_total_ratio_threshold.distribution_cut, null) },
        { path = "${s.path}.window_based_sli.metric_mean_in_range.range", spec = try(s.windows_based_sli.metric_mean_in_range, null) },
        { path = "${s.path}.window_based_sli.metric_sum_in_range.range", spec = try(s.windows_based_sli.metric_sum_in_range, null) },
      ] : { path = r.path, min = r.spec.range_min, max = r.spec.range_max } if r.spec != null
    ]
  ])

  errors_slos = concat(
    [
      for key, s in local.slos : "${s.path}.goal: must be greater than 0 and at most 0.9999"
      if s.goal == null ? false : !(s.goal > 0 && s.goal <= 0.9999)
    ],
    [
      for key, s in local.slos : "${s.path}: exactly one of 'rolling_days' or 'calendar_period' must be set"
      if contains(s.present_keys, "rolling_days") == contains(s.present_keys, "calendar_period")
    ],
    [
      for key, s in local.slos : "${s.path}.rolling_days: must be a whole number between 1 and 30"
      if s.rolling_period_days == null ? false : !(s.rolling_period_days >= 1 && s.rolling_period_days <= 30 && floor(s.rolling_period_days) == s.rolling_period_days)
    ],
    [
      for key, s in local.slos : "${s.path}.calendar_period: '${s.calendar_period}' is not valid, expected one of ${join(", ", local.enums.calendar_period)}"
      if s.calendar_period == null ? false : !contains(local.enums.calendar_period, s.calendar_period)
    ],
    [
      for key, s in local.slos : "${s.path}.service: '${s.service_ref}' is neither a [SERVICE_ID] of monitoring.${s.key_id}.services, a \"<KEY_ID>/<SERVICE_ID>\" of another entry, nor a service resource name 'projects/<project>/services/<id>'"
      if s.service_ref == null ? false : (s.service_key == null && s.external_service_id == null)
    ],
    # Basic SLIs only exist for service types Cloud Monitoring detects itself
    # (App Engine, Istio, ...). Services defined in the file are custom services.
    [
      for key, s in local.slos : "${s.path}.basic_sli: a basic SLI is only available for services Cloud Monitoring detects automatically (e.g. App Engine or Istio services, referenced by their full name), but '${s.service_ref}' is a custom service defined in this file; use request_based_sli or window_based_sli instead"
      if s.service_key != null && s.basic_sli != null
    ],
    [
      for key, s in local.slos : "${s.path}: exactly one of 'basic_sli', 'request_based_sli' or 'window_based_sli' must be set"
      if length([for f in ["basic_sli", "request_based_sli", "window_based_sli"] : f if contains(s.present_keys, f)]) != 1
    ],
    [
      for key, s in local.slos : "${s.path}.basic_sli.threshold: must be greater than 0s"
      if try(s.basic_sli.latency_threshold, null) == null ? false : !(local.duration_seconds[s.basic_sli.latency_threshold] > 0)
    ],
    [
      for key, s in local.slos : "${s.path}.request_based_sli: exactly one of 'total_ratio' or 'distribution_cut' must be set"
      if s.request_based_sli == null ? false : length([for x in [s.request_based_sli.good_total_ratio, s.request_based_sli.distribution_cut] : x if x != null]) != 1
    ],
    [
      for key, s in local.slos : "${s.path}.window_based_sli: exactly one of 'good_bad_metric_filter', 'total_ratio_threshold', 'metric_mean_in_range' or 'metric_sum_in_range' must be set"
      if s.windows_based_sli == null ? false : length([
        for x in [
          s.windows_based_sli.good_bad_metric_filter,
          s.windows_based_sli.good_total_ratio_threshold,
          s.windows_based_sli.metric_mean_in_range,
          s.windows_based_sli.metric_sum_in_range,
        ] : x if x != null
      ]) != 1
    ],
    [
      for key, s in local.slos : "${s.path}.window_based_sli.period: must be a whole number of seconds, at least 60s, that divides a day evenly (e.g. 60s, 300s, 3600s)"
      if try(s.windows_based_sli.window_period, null) == null ? false : (
        # Nested conditionals keep the modulo away from 0 (Terraform 1.5 does not short-circuit &&).
        local.duration_seconds[s.windows_based_sli.window_period] < 60 ? true : (
          floor(local.duration_seconds[s.windows_based_sli.window_period]) != local.duration_seconds[s.windows_based_sli.window_period] ||
          86400 % local.duration_seconds[s.windows_based_sli.window_period] != 0
        )
      )
    ],
    [
      for key, s in local.slos : "${s.path}.window_based_sli.total_ratio_threshold: exactly one of 'total_ratio' or 'distribution_cut' must be set"
      if try(s.windows_based_sli.good_total_ratio_threshold, null) == null ? false : length([
        for x in [s.windows_based_sli.good_total_ratio_threshold.good_total_ratio, s.windows_based_sli.good_total_ratio_threshold.distribution_cut] : x if x != null
      ]) != 1
    ],
    [
      for key, s in local.slos : "${s.path}.window_based_sli.total_ratio_threshold.threshold: must be between 0 and 1"
      if try(s.windows_based_sli.good_total_ratio_threshold.threshold, null) == null ? false : !(s.windows_based_sli.good_total_ratio_threshold.threshold >= 0 && s.windows_based_sli.good_total_ratio_threshold.threshold <= 1)
    ],
    [for r in local.slo_ranges : "${r.path}: at least one of 'min' or 'max' must be set (a range is required here)" if r.min == null && r.max == null],
    [for r in local.slo_ranges : "${r.path}: 'min' must be less than or equal to 'max'" if r.min == null || r.max == null ? false : r.min > r.max],
  )

  # ---------------------------------------------------------------------------
  # All errors.
  # ---------------------------------------------------------------------------
  errors = distinct(concat(
    local.errors_document,
    local.errors_unknown_keys,
    local.errors_types,
    local.errors_idmap_items,
    local.errors_required,
    local.errors_dashboards,
    local.errors_logging_metrics,
    local.errors_channels,
    local.errors_user_labels,
    local.errors_policies,
    local.errors_conditions,
    local.errors_aggregations,
    local.errors_slos,
  ))
}
