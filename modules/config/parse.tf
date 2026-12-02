# -----------------------------------------------------------------------------
# Stage 1 - parse
#
# Loads the YAML document and flattens it into raw collections. Nothing here
# interprets values: every item keeps its raw YAML value (`raw`) together with
# a human readable `path` that is used in validation messages.
#
# Resource maps are keyed "<KEY_ID>/<ID>". KEY_IDs may not contain "/"
# (enforced by validation), which keeps those composite keys unambiguous.
# Nested items (conditions, aggregations, labels) are kept as lists inside
# their parent so they can never collide.
# -----------------------------------------------------------------------------

locals {
  config_file_exists  = try(fileexists(var.config_file), false)
  config_file_content = local.config_file_exists ? file(var.config_file) : ""

  # yamldecode() rejects a document without any content ("missing start of
  # document"), so a file holding only blank lines and comments is treated as
  # an empty document (reported by validation).
  config_file_is_blank = trimspace(replace(local.config_file_content, "/(?m)^[ \\t]*#.*$/", "")) == ""

  # A YAML syntax error surfaces here with Terraform's own line/column diagnostics.
  document = local.config_file_is_blank ? null : yamldecode(local.config_file_content)

  document_has_monitoring_key = can(keys(local.document)) && can(local.document.monitoring)
  monitoring_raw              = try(local.document.monitoring, null)
  monitoring_is_mapping       = can(keys(local.monitoring_raw))

  # KEY_ID => raw entry (every entry, including invalid non-mapping ones which validation reports).
  monitoring = try({ for key_id, entry in local.monitoring_raw : key_id => entry if local.monitoring_is_mapping }, {})

  # KEY_ID => raw entry, only entries that are mappings.
  entries_raw = { for key_id, entry in local.monitoring : key_id => entry if can(keys(entry)) }

  section_names = ["dashboards", "logging_metrics", "notification_channels", "alert_policies", "services", "slos"]

  # section => { "<KEY_ID>/<ID>" => { key_id, id, path, raw } }
  # Items that are not mappings are dropped here; validation reports them on the parent.
  items_raw = {
    for section in local.section_names : section => merge([
      for key_id, entry in local.entries_raw : {
        for id, item in try({ for k, v in entry[section] : k => v if can(keys(entry[section])) && can(keys(v)) }, {}) :
        "${key_id}/${id}" => {
          key_id = key_id
          id     = id
          path   = "monitoring.${key_id}.${section}.${id}"
          raw    = item
        }
      }
    ]...)
  }

  logging_metrics_raw = {
    for key, m in local.items_raw.logging_metrics : key => merge(m, {
      metric         = try(m.raw.metric, null)
      bucket_options = try(m.raw.bucket_options, null)
      labels = [
        for label_id, label in try({ for k, v in m.raw.metric.labels : k => v if can(keys(m.raw.metric.labels)) && can(keys(v)) }, {}) : {
          id   = label_id
          path = "${m.path}.metric.labels.${label_id}"
          raw  = label
        }
      ]
    })
  }

  alert_policies_raw = {
    for key, p in local.items_raw.alert_policies : key => merge(p, {
      channels = try(p.raw.channels, null)
      conditions = [
        for condition_id, c in try({ for k, v in p.raw.conditions : k => v if can(keys(p.raw.conditions)) && can(keys(v)) }, {}) : {
          id      = condition_id
          path    = "${p.path}.conditions.${condition_id}"
          raw     = c
          trigger = try(c.trigger, null)
          aggregations = [
            for agg_id, a in try({ for k, v in c.aggregations : k => v if can(keys(c.aggregations)) && can(keys(v)) }, {}) : {
              id   = agg_id
              path = "${p.path}.conditions.${condition_id}.aggregations.${agg_id}"
              raw  = a
            }
          ]
          denominator_aggregations = [
            for agg_id, a in try({ for k, v in c.denominator_aggregations : k => v if can(keys(c.denominator_aggregations)) && can(keys(v)) }, {}) : {
              id   = agg_id
              path = "${p.path}.conditions.${condition_id}.denominator_aggregations.${agg_id}"
              raw  = a
            }
          ]
        }
      ]
    })
  }

  slos_raw = {
    for key, s in local.items_raw.slos : key => merge(s, {
      basic_sli         = try(s.raw.basic_sli, null)
      request_based_sli = try(s.raw.request_based_sli, null)
      window_based_sli  = try(s.raw.window_based_sli, null)
    })
  }
}
