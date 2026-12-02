# -----------------------------------------------------------------------------
# Lifecycle of logs-based metrics across applies (mocked google provider).
#
# Renaming a metric (metric.name) must replace it: the provider would update it
# in place, which creates a metric under the new name and leaves the old one
# behind. Other changes, such as the description, stay in-place updates.
# A mocked resource only gets a new random ID when it is created, which tells
# the two cases apart.
# -----------------------------------------------------------------------------

mock_provider "google" {}

run "create" {
  variables {
    config_file = "tests/fixtures/metric_lifecycle_1_created.yaml"
  }

  assert {
    condition     = google_logging_metric.this["e/Errors"].name == "errors"
    error_message = "Unexpected metric name: ${google_logging_metric.this["e/Errors"].name}"
  }
}

run "rename_replaces_the_metric" {
  variables {
    config_file = "tests/fixtures/metric_lifecycle_2_renamed.yaml"
  }

  assert {
    condition     = google_logging_metric.this["e/Errors"].name == "errors_v2"
    error_message = "The metric was not renamed."
  }

  assert {
    condition     = output.logging_metrics["e/Errors"].id != run.create.logging_metrics["e/Errors"].id
    error_message = "Renaming a metric must replace it, not update it in place."
  }
}

run "description_change_updates_in_place" {
  variables {
    config_file = "tests/fixtures/metric_lifecycle_3_described.yaml"
  }

  assert {
    condition     = google_logging_metric.this["e/Errors"].description == "Error log entries"
    error_message = "The description was not updated."
  }

  assert {
    condition     = output.logging_metrics["e/Errors"].id == run.rename_replaces_the_metric.logging_metrics["e/Errors"].id
    error_message = "Changing the description must update the metric in place, not replace it."
  }
}
