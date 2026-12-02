# -----------------------------------------------------------------------------
# Schema of the YAML file.
#
# Every fixed-shape mapping in the YAML has a "kind" below listing the keys it
# accepts, their type and whether they are required. Unknown keys, wrong types
# and missing required keys are reported generically from this table (see
# validate.tf); rules that depend on other values (for example "email is
# required when type is email") are written out explicitly in validate.tf.
#
# Types:
#   string       scalar (numbers/booleans are converted to strings)
#   number       number (or numeric string)
#   bool         true/false
#   duration     seconds as a number (60) or a string ("60s", "0.5s")
#   mapping      a nested mapping with its own kind
#   idmap        mapping of user chosen IDs to mappings ([DASHBOARD_ID], [CONDITION_ID] ...)
#   string_map   mapping of keys to scalar values (labels, extractors)
#   string_list  list of scalars
#   number_list  list of numbers
# -----------------------------------------------------------------------------

locals {
  schemas = {
    # monitoring.[KEY_ID]
    entry = {
      proc_project_id       = { type = "string", required = true }
      ops_project_id        = { type = "string", required = true }
      ignore_linkage        = { type = "bool", required = false }
      dashboards            = { type = "idmap", required = false }
      logging_metrics       = { type = "idmap", required = false }
      notification_channels = { type = "idmap", required = false }
      alert_policies        = { type = "idmap", required = false }
      services              = { type = "idmap", required = false }
      slos                  = { type = "idmap", required = false }
    }

    # monitoring.[KEY_ID].dashboards.[DASHBOARD_ID]
    dashboard = {
      json_filepath = { type = "string", required = true }
    }

    # monitoring.[KEY_ID].logging_metrics.[METRIC_ID]
    logging_metric = {
      filter          = { type = "string", required = true }
      description     = { type = "string", required = false }
      project_id      = { type = "string", required = false }
      bucket_name     = { type = "string", required = false }
      metric          = { type = "mapping", required = true }
      value_extractor = { type = "string", required = false }
      label_extractor = { type = "string_map", required = false }
      bucket_options  = { type = "mapping", required = false } # module extension (histogram buckets for DISTRIBUTION metrics)
    }
    metric = {
      name   = { type = "string", required = true }
      kind   = { type = "string", required = true }
      type   = { type = "string", required = true }
      unit   = { type = "string", required = false }
      labels = { type = "idmap", required = false }
    }
    metric_label = {
      key         = { type = "string", required = true }
      description = { type = "string", required = true }
      type        = { type = "string", required = false }
    }
    bucket_options = {
      linear_buckets      = { type = "mapping", required = false }
      exponential_buckets = { type = "mapping", required = false }
      explicit_buckets    = { type = "mapping", required = false }
    }
    linear_buckets = {
      num_finite_buckets = { type = "number", required = true }
      width              = { type = "number", required = true }
      offset             = { type = "number", required = true }
    }
    exponential_buckets = {
      num_finite_buckets = { type = "number", required = true }
      growth_factor      = { type = "number", required = true }
      scale              = { type = "number", required = true }
    }
    explicit_buckets = {
      bounds = { type = "number_list", required = true }
    }

    # monitoring.[KEY_ID].notification_channels.[CHANNEL_ID]
    channel = {
      name        = { type = "string", required = true }
      description = { type = "string", required = true }
      type        = { type = "string", required = true }
      email       = { type = "string", required = false }
      topic       = { type = "string", required = false }
      webhook_url = { type = "string", required = false }
      auth_token  = { type = "string", required = false }
      enabled     = { type = "bool", required = false }
      user_labels = { type = "string_map", required = false }
    }

    # monitoring.[KEY_ID].alert_policies.[POLICY_ID]
    policy = {
      name                   = { type = "string", required = true }
      type                   = { type = "string", required = true }
      description            = { type = "string", required = true }
      combiner               = { type = "string", required = true }
      doc_content            = { type = "string", required = true }
      email_subject          = { type = "string", required = false }
      incidents_per_duration = { type = "duration", required = false }
      enabled                = { type = "bool", required = false }
      severity               = { type = "string", required = false }
      active_duration        = { type = "duration", required = false }
      channels               = { type = "string_list", required = false }
      labels                 = { type = "string_map", required = false }
      conditions             = { type = "idmap", required = true }
    }
    condition = {
      name                     = { type = "string", required = true }
      type                     = { type = "string", required = true }
      filter                   = { type = "string", required = false }
      threshold_value          = { type = "number", required = false }
      query                    = { type = "string", required = false }
      duration                 = { type = "duration", required = false }
      comparison               = { type = "string", required = false }
      label_extractors         = { type = "string_map", required = false }
      evaluation_missing_data  = { type = "string", required = false }
      evaluation_interval      = { type = "duration", required = false }
      labels                   = { type = "string_map", required = false }
      rule_group               = { type = "string", required = false }
      alert_rule               = { type = "string", required = false }
      trigger                  = { type = "mapping", required = false }
      aggregations             = { type = "idmap", required = false }
      denominator_filter       = { type = "string", required = false } # module extension (ratio conditions)
      denominator_aggregations = { type = "idmap", required = false }
    }
    trigger = {
      count   = { type = "number", required = false }
      percent = { type = "number", required = false }
    }
    aggregation = {
      alignment_period     = { type = "duration", required = false }
      per_series_aligner   = { type = "string", required = false }
      group_by_fields      = { type = "string_list", required = false }
      cross_series_reducer = { type = "string", required = false }
    }

    # monitoring.[KEY_ID].services.[SERVICE_ID]
    service = {
      name          = { type = "string", required = true }
      resource_name = { type = "string", required = true }
      labels        = { type = "string_map", required = false }
    }

    # monitoring.[KEY_ID].slos.[SLO_ID]
    slo = {
      name              = { type = "string", required = true }
      goal              = { type = "number", required = true }
      service           = { type = "string", required = true }
      rolling_days      = { type = "number", required = false }
      calendar_period   = { type = "string", required = false }
      labels            = { type = "string_map", required = false }
      basic_sli         = { type = "mapping", required = false }
      request_based_sli = { type = "mapping", required = false }
      window_based_sli  = { type = "mapping", required = false }
    }
    basic_sli = {
      threshold = { type = "duration", required = true }
    }
    request_based_sli = {
      total_ratio      = { type = "mapping", required = false }
      distribution_cut = { type = "mapping", required = false }
    }
    total_ratio = {
      good_service_filter = { type = "string", required = true }
      bad_service_filter  = { type = "string", required = true }
    }
    distribution_cut = {
      filter = { type = "string", required = true }
      range  = { type = "mapping", required = false }
    }
    range = {
      min = { type = "number", required = false }
      max = { type = "number", required = false }
    }
    window_based_sli = {
      period                 = { type = "duration", required = true }
      good_bad_metric_filter = { type = "string", required = false }
      total_ratio_threshold  = { type = "mapping", required = false }
      metric_mean_in_range   = { type = "mapping", required = false }
      metric_sum_in_range    = { type = "mapping", required = false }
    }
    total_ratio_threshold = {
      threshold        = { type = "number", required = true }
      total_ratio      = { type = "mapping", required = false }
      distribution_cut = { type = "mapping", required = false }
    }
    metric_in_range = {
      time_series = { type = "string", required = true }
      range       = { type = "mapping", required = false }
    }
  }

  type_descriptions = {
    string      = "must be a string"
    number      = "must be a number"
    bool        = "must be a boolean (true or false)"
    duration    = "must be a duration in seconds, e.g. 60 or \"60s\" (up to 9 decimal places)"
    mapping     = "must be a mapping"
    idmap       = "must be a mapping of IDs to mappings"
    string_map  = "must be a mapping of keys to scalar values"
    string_list = "must be a list of strings"
    number_list = "must be a list of numbers"
  }

  enums = {
    metric_kind          = ["DELTA", "GAUGE", "CUMULATIVE"]
    metric_value_type    = ["BOOL", "INT64", "DOUBLE", "STRING", "DISTRIBUTION", "MONEY"]
    label_value_type     = ["STRING", "BOOL", "INT64"]
    channel_type         = ["email", "pubsub", "webhook_auth_token"]
    policy_type          = ["QUERY", "METRICS", "LOG"]
    combiner             = ["AND", "OR", "AND_WITH_MATCHING_RESOURCE"]
    severity             = ["CRITICAL", "ERROR", "WARNING"]
    condition_type       = ["absent", "threshold", "matched_log", "promql"]
    comparison           = ["COMPARISON_GT", "COMPARISON_LT"]
    evaluation_missing   = ["EVALUATION_MISSING_DATA_INACTIVE", "EVALUATION_MISSING_DATA_ACTIVE", "EVALUATION_MISSING_DATA_NO_OP"]
    calendar_period      = ["DAY", "WEEK", "FORTNIGHT", "MONTH"]
    per_series_aligner   = ["ALIGN_NONE", "ALIGN_DELTA", "ALIGN_RATE", "ALIGN_INTERPOLATE", "ALIGN_NEXT_OLDER", "ALIGN_MIN", "ALIGN_MAX", "ALIGN_MEAN", "ALIGN_COUNT", "ALIGN_SUM", "ALIGN_STDDEV", "ALIGN_COUNT_TRUE", "ALIGN_COUNT_FALSE", "ALIGN_FRACTION_TRUE", "ALIGN_PERCENTILE_99", "ALIGN_PERCENTILE_95", "ALIGN_PERCENTILE_50", "ALIGN_PERCENTILE_05", "ALIGN_PERCENT_CHANGE"]
    cross_series_reducer = ["REDUCE_NONE", "REDUCE_MEAN", "REDUCE_MIN", "REDUCE_MAX", "REDUCE_SUM", "REDUCE_STDDEV", "REDUCE_COUNT", "REDUCE_COUNT_TRUE", "REDUCE_COUNT_FALSE", "REDUCE_FRACTION_TRUE", "REDUCE_PERCENTILE_99", "REDUCE_PERCENTILE_95", "REDUCE_PERCENTILE_50", "REDUCE_PERCENTILE_05"]
  }

  # Module channel type => Cloud Monitoring channel type.
  channel_gcp_types = {
    email              = "email"
    pubsub             = "pubsub"
    webhook_auth_token = "webhook_tokenauth"
  }

  # Keys a channel may set, per channel type.
  channel_fields_by_type = {
    email              = ["name", "description", "type", "email", "enabled", "user_labels"]
    pubsub             = ["name", "description", "type", "topic", "enabled", "user_labels"]
    webhook_auth_token = ["name", "description", "type", "webhook_url", "auth_token", "enabled", "user_labels"]
  }

  # Condition types a policy may contain, per policy type.
  condition_types_by_policy_type = {
    METRICS = ["threshold", "absent"]
    LOG     = ["matched_log"]
    QUERY   = ["promql"]
  }

  # Keys a condition may set / must set, per condition type.
  condition_fields_by_type = {
    threshold   = ["name", "type", "filter", "threshold_value", "duration", "comparison", "evaluation_missing_data", "trigger", "aggregations", "denominator_filter", "denominator_aggregations"]
    absent      = ["name", "type", "filter", "duration", "trigger", "aggregations"]
    matched_log = ["name", "type", "filter", "label_extractors"]
    promql      = ["name", "type", "query", "duration", "evaluation_interval", "labels", "rule_group", "alert_rule"]
  }
  condition_required_by_type = {
    threshold   = ["filter", "duration", "comparison"]
    absent      = ["filter", "duration"]
    matched_log = ["filter"]
    promql      = ["query", "duration"]
  }

  patterns = {
    duration     = "^[0-9]+(\\.[0-9]{1,9})?s?$"
    project_id   = "^(([a-z][a-z0-9.-]*:)?[a-z][a-z0-9-]{4,28}[a-z0-9]|[0-9]+)$"
    metric_name  = "^[A-Za-z0-9_.,+!*'()%-][A-Za-z0-9_.,+!*'()%/-]{0,99}$"
    bucket_name  = "^projects/[^/]+/locations/[^/]+/buckets/[^/]+$"
    email        = "^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$"
    topic        = "^projects/[^/]+/topics/[^/]+$"
    url          = "^https?://[^\\s]+$"
    channel_name = "^projects/[^/]+/notificationChannels/[^/]+$"
    service_name = "^projects/([^/]+)/services/([^/]+)$"
    label_key    = "^\\p{Ll}[\\p{Ll}\\p{N}_-]{0,62}$"
    label_value  = "^[\\p{Ll}\\p{N}_-]{0,63}$"
    prom_label   = "^[a-zA-Z_][a-zA-Z0-9_]*$"
  }
}
