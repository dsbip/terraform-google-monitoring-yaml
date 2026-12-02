# -----------------------------------------------------------------------------
# Alert policies, created in the ops project.
#
# Condition types map to the Cloud Monitoring condition blocks:
#   threshold   -> condition_threshold                  (policy type METRICS)
#   absent      -> condition_absent                     (policy type METRICS)
#   matched_log -> condition_matched_log                (policy type LOG)
#   promql      -> condition_prometheus_query_language  (policy type QUERY)
#
# ALIGN_NONE / REDUCE_NONE are sent as "not set" (their API meaning), which
# keeps plans free of perpetual diffs.
# -----------------------------------------------------------------------------
resource "google_monitoring_alert_policy" "this" {
  for_each = module.config.alert_policies

  project      = each.value.project
  display_name = each.value.display_name
  combiner     = each.value.combiner
  enabled      = each.value.enabled
  severity     = each.value.severity
  user_labels  = each.value.user_labels

  # A [CHANNEL_ID] of the same entry or a "<KEY_ID>/<CHANNEL_ID>" of another
  # entry (both created by this module), or the full name of an existing channel.
  notification_channels = [
    for channel in each.value.channels :
    channel.key != null ? google_monitoring_notification_channel.this[channel.key].name : channel.name
  ]

  documentation {
    content   = each.value.documentation_content
    mime_type = "text/markdown"
    subject   = each.value.email_subject
  }

  dynamic "alert_strategy" {
    for_each = each.value.notification_rate_limit != null || each.value.auto_close != null ? [each.value] : []
    content {
      auto_close = alert_strategy.value.auto_close

      dynamic "notification_rate_limit" {
        for_each = alert_strategy.value.notification_rate_limit[*]
        content {
          period = notification_rate_limit.value
        }
      }
    }
  }

  dynamic "conditions" {
    for_each = each.value.conditions
    content {
      display_name = conditions.value.display_name

      dynamic "condition_threshold" {
        for_each = conditions.value.type == "threshold" ? [conditions.value] : []
        content {
          filter                  = condition_threshold.value.filter
          threshold_value         = condition_threshold.value.threshold_value
          duration                = condition_threshold.value.duration
          comparison              = condition_threshold.value.comparison
          evaluation_missing_data = condition_threshold.value.evaluation_missing_data
          denominator_filter      = condition_threshold.value.denominator_filter

          dynamic "trigger" {
            for_each = condition_threshold.value.trigger[*]
            content {
              count   = trigger.value.count
              percent = trigger.value.percent
            }
          }

          dynamic "aggregations" {
            for_each = condition_threshold.value.aggregations
            content {
              alignment_period     = aggregations.value.alignment_period
              per_series_aligner   = aggregations.value.per_series_aligner == "ALIGN_NONE" ? null : aggregations.value.per_series_aligner
              cross_series_reducer = aggregations.value.cross_series_reducer == "REDUCE_NONE" ? null : aggregations.value.cross_series_reducer
              group_by_fields      = aggregations.value.group_by_fields
            }
          }

          dynamic "denominator_aggregations" {
            for_each = condition_threshold.value.denominator_aggregations
            content {
              alignment_period     = denominator_aggregations.value.alignment_period
              per_series_aligner   = denominator_aggregations.value.per_series_aligner == "ALIGN_NONE" ? null : denominator_aggregations.value.per_series_aligner
              cross_series_reducer = denominator_aggregations.value.cross_series_reducer == "REDUCE_NONE" ? null : denominator_aggregations.value.cross_series_reducer
              group_by_fields      = denominator_aggregations.value.group_by_fields
            }
          }
        }
      }

      dynamic "condition_absent" {
        for_each = conditions.value.type == "absent" ? [conditions.value] : []
        content {
          filter   = condition_absent.value.filter
          duration = condition_absent.value.duration

          dynamic "trigger" {
            for_each = condition_absent.value.trigger[*]
            content {
              count   = trigger.value.count
              percent = trigger.value.percent
            }
          }

          dynamic "aggregations" {
            for_each = condition_absent.value.aggregations
            content {
              alignment_period     = aggregations.value.alignment_period
              per_series_aligner   = aggregations.value.per_series_aligner == "ALIGN_NONE" ? null : aggregations.value.per_series_aligner
              cross_series_reducer = aggregations.value.cross_series_reducer == "REDUCE_NONE" ? null : aggregations.value.cross_series_reducer
              group_by_fields      = aggregations.value.group_by_fields
            }
          }
        }
      }

      dynamic "condition_matched_log" {
        for_each = conditions.value.type == "matched_log" ? [conditions.value] : []
        content {
          filter           = condition_matched_log.value.filter
          label_extractors = condition_matched_log.value.label_extractors
        }
      }

      dynamic "condition_prometheus_query_language" {
        for_each = conditions.value.type == "promql" ? [conditions.value] : []
        content {
          query               = condition_prometheus_query_language.value.query
          duration            = condition_prometheus_query_language.value.duration
          evaluation_interval = condition_prometheus_query_language.value.evaluation_interval
          labels              = condition_prometheus_query_language.value.labels
          rule_group          = condition_prometheus_query_language.value.rule_group
          alert_rule          = condition_prometheus_query_language.value.alert_rule
        }
      }
    }
  }

  # Conditions may reference logs-based metrics and metrics of linked proc
  # projects, which must exist before the policy is created.
  depends_on = [
    terraform_data.config_validation,
    google_logging_metric.this,
    google_monitoring_monitored_project.this,
  ]
}
