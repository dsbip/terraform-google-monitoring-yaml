# -----------------------------------------------------------------------------
# Notification channels, created in the ops project.
#   email              -> type "email",             label email_address
#   pubsub             -> type "pubsub",            label topic
#   webhook_auth_token -> type "webhook_tokenauth", label url (token appended
#                         as a query parameter, see main.tf)
# -----------------------------------------------------------------------------
resource "google_monitoring_notification_channel" "this" {
  for_each = module.config.notification_channels

  project      = each.value.project
  type         = each.value.gcp_type
  display_name = each.value.display_name
  description  = each.value.description
  enabled      = each.value.enabled
  user_labels  = each.value.user_labels
  labels       = merge(each.value.labels, try(local.webhook_labels[each.key], {}))

  depends_on = [terraform_data.config_validation]
}
