# -----------------------------------------------------------------------------
# Metrics-scope linkage: adds every proc project to the metrics scope of its
# ops project, so dashboards, alert policies and SLOs in the ops project can
# use the proc project's metrics. One link per distinct ops <- proc pair;
# entries with `ignore_linkage: true` (or proc == ops) create no link.
# -----------------------------------------------------------------------------
resource "google_monitoring_monitored_project" "this" {
  for_each = module.config.monitored_projects

  metrics_scope = each.value.metrics_scope
  name          = each.value.name

  depends_on = [terraform_data.config_validation]
}
