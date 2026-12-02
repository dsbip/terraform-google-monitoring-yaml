# -----------------------------------------------------------------------------
# Dashboards, created in the ops project from JSON files. The [DASHBOARD_ID]
# becomes the dashboard's display name; "name" and "etag" of dashboards
# exported from the console are ignored.
# -----------------------------------------------------------------------------
resource "google_monitoring_dashboard" "this" {
  for_each = module.config.dashboards

  project        = each.value.project
  dashboard_json = each.value.dashboard_json

  depends_on = [terraform_data.config_validation]
}
