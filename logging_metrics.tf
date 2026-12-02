# -----------------------------------------------------------------------------
# Logs-based metrics, created in `project_id` (defaults to the proc project).
# The metric's type is logging.googleapis.com/user/<metric.name>; the
# [METRIC_ID] becomes the metric descriptor's display name.
# -----------------------------------------------------------------------------

# The provider applies a change of `name` as an in-place update, which makes
# the Logging API create a metric under the new name and leaves the old one
# behind. Any change of this value replaces the metric instead, so renaming a
# metric deletes the old one.
resource "terraform_data" "logging_metric_identity" {
  for_each = module.config.logging_metrics

  input = {
    project = each.value.project
    name    = each.value.name
  }

  depends_on = [terraform_data.config_validation]
}

resource "google_logging_metric" "this" {
  for_each = module.config.logging_metrics

  project          = each.value.project
  name             = each.value.name
  filter           = each.value.filter
  description      = each.value.description
  bucket_name      = each.value.bucket_name
  value_extractor  = each.value.value_extractor
  label_extractors = each.value.label_extractors

  metric_descriptor {
    display_name = each.value.display_name
    metric_kind  = each.value.metric_kind
    value_type   = each.value.value_type
    unit         = each.value.unit

    dynamic "labels" {
      for_each = each.value.labels
      content {
        key         = labels.value.key
        description = labels.value.description
        value_type  = labels.value.value_type
      }
    }
  }

  # Histogram layout, required for DISTRIBUTION metrics (module extension).
  dynamic "bucket_options" {
    for_each = each.value.bucket_options[*]
    content {
      dynamic "linear_buckets" {
        for_each = bucket_options.value.linear_buckets[*]
        content {
          num_finite_buckets = linear_buckets.value.num_finite_buckets
          width              = linear_buckets.value.width
          offset             = linear_buckets.value.offset
        }
      }

      dynamic "exponential_buckets" {
        for_each = bucket_options.value.exponential_buckets[*]
        content {
          num_finite_buckets = exponential_buckets.value.num_finite_buckets
          growth_factor      = exponential_buckets.value.growth_factor
          scale              = exponential_buckets.value.scale
        }
      }

      dynamic "explicit_buckets" {
        for_each = bucket_options.value.explicit_buckets[*]
        content {
          bounds = explicit_buckets.value.bounds
        }
      }
    }
  }

  lifecycle {
    replace_triggered_by = [terraform_data.logging_metric_identity[each.key]]
  }

  depends_on = [terraform_data.config_validation]
}
