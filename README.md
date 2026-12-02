# terraform-google-monitoring-yaml

A Terraform module that creates Google Cloud Monitoring resources from a single
YAML file. It covers metrics-scope links, dashboards, logs-based metrics,
notification channels, alert policies, custom services and SLOs, for any number
of proc (ingestion) / ops (monitoring) project pairs.

The YAML file is validated at plan time. Every problem is reported at once,
with its path in the file, and nothing is sent to Google Cloud until the file
is valid.

- [Quick start](#quick-start)
- [Requirements](#requirements)
- [What gets created](#what-gets-created)
- [Inputs](#inputs)
- [Outputs](#outputs)
- [The YAML file](#the-yaml-file)
  - [General rules](#general-rules)
  - [Proc/ops entries and metrics scopes](#procops-entries-and-metrics-scopes)
  - [Dashboards](#dashboards)
  - [Logging metrics](#logging-metrics)
  - [Notification channels](#notification-channels)
  - [Alert policies](#alert-policies)
  - [Services and SLOs](#services-and-slos)
  - [Labels](#labels)
- [Validation](#validation)
- [Extensions and differences from the original structure](#extensions-and-differences-from-the-original-structure)
- [Operational notes](#operational-notes)
- [Examples](#examples)
- [GitLab CI/CD](#gitlab-cicd)
- [Testing](#testing)
- [Repository layout](#repository-layout)

## Quick start

```hcl
provider "google" {}

module "monitoring" {
  source = "git::https://github.com/dsbip/terraform-google-monitoring-yaml.git?ref=v1.0.0"

  config_file = "${path.module}/monitoring.yaml"
}
```

The provider needs no default project: every resource takes its project from
the YAML file. A minimal `monitoring.yaml`:

```yaml
monitoring:
  shop:                                 # [KEY_ID]: a name for this proc/ops pair
    proc_project_id: acme-shop-proc     # project that produces the logs and metrics
    ops_project_id: acme-shop-ops       # project that holds dashboards, channels and alerts

    notification_channels:
      shop-team:                        # [CHANNEL_ID]
        name: Shop team
        description: Shop team mailing list
        type: email
        email: shop-team@example.com

    alert_policies:
      orders-5xx:                       # [POLICY_ID]
        name: Orders service returns server errors
        type: METRICS
        description: More than 10 server errors per minute
        combiner: OR
        doc_content: The orders service is returning 5xx responses. Check its logs.
        channels: [shop-team]
        conditions:
          too-many-5xx:                 # [CONDITION_ID]
            name: More than 10 5xx responses per minute
            type: threshold
            filter: 'metric.type="run.googleapis.com/request_count" AND resource.type="cloud_run_revision" AND resource.labels.service_name="orders" AND metric.labels.response_code_class="5xx"'
            comparison: COMPARISON_GT
            threshold_value: 10
            duration: 60s
            aggregations:
              per-minute:               # [AGG_ID]
                alignment_period: 60s
                per_series_aligner: ALIGN_SUM
```

Then run `terraform init`, `terraform plan` and `terraform apply` as usual.

[`structure.yaml`](structure.yaml) documents every key the file accepts. The
[examples](#examples) are complete, commented input files.

## Requirements

| Component | Version |
|---|---|
| Terraform | `>= 1.5.0` (`>= 1.7.0` to run the test suite) |
| [hashicorp/google](https://registry.terraform.io/providers/hashicorp/google) | `>= 6.0, < 9.0` |

Tested with Terraform 1.5.7, 1.7.5 and 1.17.3 and with google provider
versions 6.0.0, 6.50.0, 7.46.2 and 8.12.0.

**APIs.** The Cloud Monitoring API (`monitoring.googleapis.com`) must be
enabled in the ops projects and in the proc projects linked to them. The Cloud
Logging API (`logging.googleapis.com`) must be enabled in the projects that
host logs-based metrics.

**IAM.** The identity that runs Terraform needs:

| Role | On | For |
|---|---|---|
| `roles/monitoring.editor` | each ops project | dashboards, notification channels, alert policies, services, SLOs |
| `roles/monitoring.admin`, or the narrower `roles/monitoring.metricsScopesAdmin` | each ops project **and** each proc project linked to it | metrics-scope links |
| `roles/logging.configWriter` | each project that hosts a logs-based metric (the proc project by default) | logs-based metrics |

An SLO for a service of another project (see [Services and SLOs](#services-and-slos))
is created in that project, so the identity also needs `roles/monitoring.editor` there.

## What gets created

| YAML | Resource | Created in | Instance key |
|---|---|---|---|
| `monitoring.<KEY_ID>` with `proc_project_id` different from `ops_project_id` | `google_monitoring_monitored_project` | the metrics scope of `ops_project_id` | `<ops_project_id>/<proc_project_id>` |
| `dashboards.<DASHBOARD_ID>` | `google_monitoring_dashboard` | `ops_project_id` | `<KEY_ID>/<DASHBOARD_ID>` |
| `logging_metrics.<METRIC_ID>` | `google_logging_metric` | `project_id`, default `proc_project_id` | `<KEY_ID>/<METRIC_ID>` |
| `notification_channels.<CHANNEL_ID>` | `google_monitoring_notification_channel` | `ops_project_id` | `<KEY_ID>/<CHANNEL_ID>` |
| `alert_policies.<POLICY_ID>` | `google_monitoring_alert_policy` | `ops_project_id` | `<KEY_ID>/<POLICY_ID>` |
| `services.<SERVICE_ID>` | `google_monitoring_custom_service` | `ops_project_id` | `<KEY_ID>/<SERVICE_ID>` |
| `slos.<SLO_ID>` | `google_monitoring_slo` | the project of the referenced service | `<KEY_ID>/<SLO_ID>` |

Every resource type is a single `for_each` resource named `this`, for example
`module.monitoring.google_monitoring_alert_policy.this["shop/orders-5xx"]`.
The module also creates two kinds of `terraform_data` helpers, which create
nothing in Google Cloud:

- `config_validation` holds the validation check.
- `logging_metric_identity`, one per logs-based metric, makes Terraform replace
  a metric whose name or project changes (see [Logging metrics](#logging-metrics)).

Alert policies and SLOs are created after the logs-based metrics and
metrics-scope links, because their filters may use those metrics.

## Inputs

| Name | Description | Type | Default |
|---|---|---|---|
| `config_file` | Path to the YAML file. Use `"${path.module}/<file>.yaml"`: Terraform resolves relative paths from the directory it runs in, not from the calling module. | `string` | required |
| `dashboard_base_dir` | Directory that relative dashboard `json_filepath` values are resolved from. `null` means the directory that contains `config_file`. | `string` | `null` |
| `webhook_auth_tokens` | Tokens of `webhook_auth_token` channels, keyed `"<KEY_ID>/<CHANNEL_ID>"`. They take precedence over `auth_token` in the YAML file, which keeps secrets out of version control. Sensitive. | `map(string)` | `{}` |
| `webhook_token_query_parameter` | Name of the URL query parameter that carries the webhook token. Letters, digits, `_`, `.`, `~` and `-` only. | `string` | `"auth_token"` |
| `include_policy_description_in_documentation` | When `true`, an alert policy's `description` is prepended to its `doc_content` in the documentation sent with notifications. | `bool` | `false` |

## Outputs

Every output is a map. Keys are `"<KEY_ID>/<ID>"`, and `"<ops_project_id>/<proc_project_id>"` for `monitored_projects`.

| Name | Value per key |
|---|---|
| `monitored_projects` | `id`, `metrics_scope`, `name` |
| `dashboards` | `id`, `project` |
| `logging_metrics` | `id`, `name`, `project`, `metric_type` (`logging.googleapis.com/user/<name>`, for use in monitoring filters) |
| `notification_channels` | `id`, `name` (`projects/<project>/notificationChannels/<id>`), `type`, `display_name` |
| `alert_policies` | `id`, `name`, `display_name`, `description` (from the YAML file) |
| `services` | `id`, `name`, `service_id` (generated by Cloud Monitoring) |
| `slos` | `id`, `name`, `slo_id` (generated by Cloud Monitoring) |

## The YAML file

[`structure.yaml`](structure.yaml) is the field-by-field reference: every key,
whether it is required, its allowed values and its default. The file has this
shape:

```yaml
x-anything:                  # optional: free-form keys starting with "x-" (e.g. for YAML anchors)
monitoring:
  <KEY_ID>:                  # one entry per proc/ops project pair
    proc_project_id: ...
    ops_project_id: ...
    ignore_linkage: false
    dashboards:              { <DASHBOARD_ID>: {...} }
    logging_metrics:         { <METRIC_ID>: {...} }
    notification_channels:   { <CHANNEL_ID>: {...} }
    alert_policies:          { <POLICY_ID>: { ..., conditions: { <CONDITION_ID>: { ..., aggregations: { <AGG_ID>: {...} } } } } }
    services:                { <SERVICE_ID>: {...} }
    slos:                    { <SLO_ID>: {...} }
```

### General rules

- **IDs are mapping keys.** Every `<..._ID>` level is a YAML mapping keyed by
  an ID you choose, not a list. The only list is `alert_policies.<POLICY_ID>.channels`.
  A `<KEY_ID>` must not contain `/`, because Terraform keys every resource as
  `"<KEY_ID>/<ID>"`.
- **Order follows the IDs.** Terraform iterates mappings in lexical key order,
  so conditions and aggregations are sent in `<CONDITION_ID>` / `<AGG_ID>`
  order. Aggregations are applied in sequence, so name them to sort correctly,
  for example `1-align` and `2-reduce`.
- **Enumerated values are case-insensitive.** `threshold`, `align_sum` and
  `month` are accepted and sent as the API expects them.
- **Durations** are seconds, written as a number (`60`, `0.5`) or a string
  (`"60"`, `60s`, `0.5s`, up to 9 decimal places). They are converted to the
  API's canonical form (`60s`, `0.500s`), so plans show no spurious changes.
- **Empty means not set.** A key without a value, `""` or `~` counts as
  absent. `0` and `false` are values.
- **Unknown keys are errors**, which catches typos. The message lists the
  allowed keys. At the top level only `monitoring` is read; other keys must
  start with `x-`. They are ignored and can hold YAML anchors:

  ```yaml
  x-templates:
    policy: &policy-defaults
      type: METRICS
      combiner: OR
      severity: WARNING

  monitoring:
    shop:
      alert_policies:
        orders-5xx:
          <<: *policy-defaults        # merge key: copies type, combiner and severity
          name: Orders service returns server errors
          ...
  ```

- **YAML 1.1 rules apply.** Terraform's `yamldecode` reads unquoted `yes`, `no`,
  `on` and `off` as booleans, so a label value written `on` becomes `"true"`.
  Quote such values, and quote anything that must stay a string, such as `"007"`
  or `"1.10"`. Monitoring and logging filters contain double quotes, so wrap
  them in single quotes. Long filters can use a folded block scalar, whose lines
  are joined with spaces:

  ```yaml
  filter: >-
    resource.type="cloud_run_revision"
    AND severity>=ERROR
  ```

- An empty file, or one that only contains comments, is reported as missing
  the `monitoring` mapping. `monitoring:` with nothing under it is valid and
  creates nothing.

### Proc/ops entries and metrics scopes

Each `monitoring.<KEY_ID>` entry pairs a **proc** project, where the workload
writes logs and metrics, with an **ops** project, which holds the dashboards,
notification channels, alert policies, services and SLOs. Both accept a project
ID or a project number.

The module adds the proc project to the
[metrics scope](https://cloud.google.com/monitoring/settings/multiple-projects)
of the ops project (`google_monitoring_monitored_project`). Dashboards, alerts
and SLOs in the ops project can then use the proc project's metrics.

- Entries that share the same ops/proc pair create a single link.
- No link is created when `proc_project_id` equals `ops_project_id` (a project
  is always in its own metrics scope), or when `ignore_linkage: true`.
- Set `ignore_linkage: true` when the link is managed elsewhere. Creating a
  link that already exists fails, so either import it or ignore it.
- Several entries can share an ops project, so one ops project can monitor many
  proc projects. By default, a metrics scope holds up to 375 projects.

### Dashboards

```yaml
dashboards:
  Shop overview:                       # [DASHBOARD_ID] = the dashboard's display name
    json_filepath: dashboards/shop-overview.json
```

- `json_filepath` is resolved from the directory of the YAML file, or from
  `dashboard_base_dir` when it is set. Absolute paths are used as they are.
- The file must contain a JSON object in the Cloud Monitoring
  [dashboard format](https://cloud.google.com/monitoring/api/ref_v3/rest/v1/projects.dashboards).
  An export from the console's JSON editor, or from
  `gcloud monitoring dashboards describe --format=json`, works as it is:
  `displayName` is replaced by the `<DASHBOARD_ID>`, and the server-managed
  `name` and `etag` keys are dropped.

### Logging metrics

```yaml
logging_metrics:
  Order errors:                        # [METRIC_ID] = the metric's display name
    filter: 'resource.type="cloud_run_revision" AND severity>=ERROR'
    metric:
      name: order_errors               # metric type: logging.googleapis.com/user/order_errors
      kind: DELTA
      type: INT64
```

- The metric is created in `project_id`, which defaults to `proc_project_id`.
  `bucket_name` must be a full log bucket name
  (`projects/<project>/locations/<location>/buckets/<bucket>`) in that project.
- `metric.name` becomes the metric type `logging.googleapis.com/user/<name>`.
  The `logging_metrics` output returns it as `metric_type`. The name has up to
  100 characters from ``A-Z a-z 0-9 _ - . , + ! * ' ( ) % /`` and must not
  start with `/`. The same name may not be used twice in one project.
- **Labels and extractors come in pairs.** Every `metric.labels.<LABEL_ID>.key`
  needs a `label_extractor` entry with the same key, and every extractor needs
  a label. Label keys must be unique. A label's `type` is `STRING` (default),
  `BOOL` or `INT64`.
- `unit` only applies to `INT64`, `DOUBLE` and `DISTRIBUTION` metrics.
- **`DISTRIBUTION` metrics** need `kind: DELTA`, a `value_extractor` and a
  `bucket_options` histogram layout. `bucket_options` is a module extension;
  set exactly one of:

  ```yaml
  bucket_options:
    exponential_buckets: { num_finite_buckets: 64, growth_factor: 2, scale: 0.01 }
    # linear_buckets:    { num_finite_buckets: 10, width: 100, offset: 0 }
    # explicit_buckets:  { bounds: [0, 10, 100, 1000] }
  ```

- **Changing a metric.** The API cannot change the `metric.kind` or
  `metric.type` of an existing metric, so such a change fails at apply time.
  Give the metric a new `metric.name` instead.
- **A new `metric.name` or `project_id` replaces the metric**: the old one is
  deleted and a new one is created. On its own, the google provider would
  update the name in place, which creates a second metric and leaves the old
  one behind; the module forces the replacement.
- **Label changes can also replace the metric**, because the provider treats a
  label's key and type as unchangeable. Check the plan for `must be replaced`.

### Notification channels

| `type` | Required field | Cloud Monitoring channel type |
|---|---|---|
| `email` | `email` | `email` (label `email_address`) |
| `pubsub` | `topic` (`projects/<project>/topics/<topic>`) | `pubsub` (label `topic`) |
| `webhook_auth_token` | `webhook_url` and a token | `webhook_tokenauth` (label `url`) |

Channels are created in the ops project. `enabled` defaults to `true`. A field
that belongs to another channel type, such as `topic` on an `email` channel, is
rejected.

**Pub/Sub.** Cloud Monitoring publishes as
`service-<OPS_PROJECT_NUMBER>@gcp-sa-monitoring-notification.iam.gserviceaccount.com`.
Grant that account `roles/pubsub.publisher` on the topic, or notifications are
not delivered. The module does not manage this binding.

**Webhooks with token authentication.** Cloud Monitoring's
[token authentication](https://cloud.google.com/monitoring/support/notification-options#webhooks)
sends the token as a query parameter of the endpoint URL. The module builds the
channel's `url` as `webhook_url` plus `?` (or `&` if the URL already has a
query) plus `auth_token=<URL-encoded token>`:

```
webhook_url: https://hooks.example.com/alerts   ->   https://hooks.example.com/alerts?auth_token=s3cr3t
```

- The token comes from `auth_token` in the YAML file or from the
  `webhook_auth_tokens` variable, keyed `"<KEY_ID>/<CHANNEL_ID>"`. The variable
  wins, so the YAML file can stay free of secrets:

  ```sh
  export TF_VAR_webhook_auth_tokens='{"payments/payments-webhook":"<token>"}'
  ```

- Every key of `webhook_auth_tokens` must name a `webhook_auth_token` channel.
  `webhook_url` must not already contain the token parameter.
- Rename the parameter with `webhook_token_query_parameter`.
- Plans show the URL as `(sensitive value)`, but the Terraform state stores it
  in plain text. Keep state in a protected backend.
- HTTP Basic authentication (`webhook_basicauth`) is not supported.

### Alert policies

| Policy `type` | Allowed condition types | Conditions |
|---|---|---|
| `METRICS` | `threshold`, `absent` | 1 to 6 |
| `QUERY` | `promql` | 1 to 6 |
| `LOG` | `matched_log` | exactly 1 |

| YAML | Sent as |
|---|---|
| `name` | `display_name` |
| `combiner` | `combiner`: `AND`, `OR` or `AND_WITH_MATCHING_RESOURCE` |
| `doc_content` | `documentation.content`, Markdown (`text/markdown`), at most 8192 characters |
| `email_subject` | `documentation.subject`, at most 10240 characters |
| `description` | Not an API field. Returned by the `alert_policies` output, and prepended to `doc_content` when `include_policy_description_in_documentation = true` |
| `severity` | `severity`: `CRITICAL`, `ERROR` or `WARNING` |
| `enabled` | `enabled`, default `true` |
| `active_duration` | `alert_strategy.auto_close` |
| `incidents_per_duration` | `alert_strategy.notification_rate_limit.period`. Required for `LOG` policies and rejected for other types, because Cloud Monitoring only rate-limits log-based alerts |
| `labels` | `user_labels` |
| `channels` | `notification_channels`; see below |

**Channel references.** Each entry of `channels` is resolved, in this order, as:

1. a `<CHANNEL_ID>` of the same entry;
2. `"<KEY_ID>/<CHANNEL_ID>"`, a channel of another entry;
3. the full name of an existing channel, `projects/<project>/notificationChannels/<id>`.

A policy can only notify channels in its own project. A channel of another
entry must therefore belong to an entry with the same `ops_project_id`.
Duplicate entries are rejected.

**Conditions.** `name` and `type` are always required. The other keys depend on
the type, and keys of other types are rejected:

| `type` | Provider block | Required | Optional |
|---|---|---|---|
| `threshold` | `condition_threshold` | `filter`, `duration`, `comparison` | `threshold_value`, `evaluation_missing_data`, `trigger`, `aggregations`, `denominator_filter`, `denominator_aggregations` |
| `absent` | `condition_absent` | `filter`, `duration` | `trigger`, `aggregations` |
| `matched_log` | `condition_matched_log` | `filter` | `label_extractors` |
| `promql` | `condition_prometheus_query_language` | `query`, `duration` | `evaluation_interval`, `labels`, `rule_group`, `alert_rule` |

- `threshold`: `comparison` is `COMPARISON_GT` or `COMPARISON_LT`, the only
  comparisons the API accepts for threshold conditions. `duration` must be a
  multiple of 60s. `evaluation_missing_data` needs a `duration` of at least 60s.
- `absent`: `duration` must be at least 120s and a multiple of 60s.
- `promql`: `evaluation_interval` must be a positive multiple of 30s.
  `alert_rule` and the keys of `labels` must be valid Prometheus label names.
- `filter` (for `threshold` and `absent`), `denominator_filter`, `rule_group`
  and `alert_rule` are limited to 2048 characters.
- `trigger` takes either `count`, a whole number above 0, or `percent`, above 0
  and at most 100. Never both.
- **Ratio conditions** (module extension): `denominator_filter` selects the
  denominator time series and `filter` the numerator. `denominator_aggregations`
  requires `denominator_filter`.

**Aggregations** (`aggregations` and `denominator_aggregations`):

- `alignment_period` is a whole number of seconds between 60s and 90000s.
- A `per_series_aligner` other than `ALIGN_NONE` requires `alignment_period`.
- A `cross_series_reducer` other than `REDUCE_NONE` requires a
  `per_series_aligner` other than `ALIGN_NONE`, and an `alignment_period`.
- `ALIGN_NONE` and `REDUCE_NONE` are sent as "not set", which is what they mean
  to the API. This avoids perpetual plan differences.

### Services and SLOs

`services.<SERVICE_ID>` creates a custom service
(`google_monitoring_custom_service`) in the ops project. `resource_name` is
sent as `telemetry.resource_name`, and Cloud Monitoring generates the service
ID.

The `service` of an SLO is resolved, in this order, as:

1. a `<SERVICE_ID>` of the same entry;
2. `"<KEY_ID>/<SERVICE_ID>"`, a service of another entry, in which case the SLO
   is created in that entry's ops project;
3. the full name of an existing service, `projects/<project>/services/<id>`,
   in which case the SLO is created in `<project>`.

Rules:

- `goal`: `0 < goal <= 0.9999`.
- Exactly one of `rolling_days` (a whole number from 1 to 30) or
  `calendar_period` (`DAY`, `WEEK`, `FORTNIGHT` or `MONTH`).
- Exactly one of `basic_sli`, `request_based_sli` or `window_based_sli`. Inside
  them, exactly one of the alternatives that [`structure.yaml`](structure.yaml)
  numbers (2.1/2.2, 3.1 to 3.4, 3.2.a/3.2.b).
- `basic_sli` only works on services that Cloud Monitoring detects
  automatically, such as App Engine or Istio services, referenced by their full
  name. It is rejected for the custom services defined under `services`.
  `threshold` must be above 0s.
- `window_based_sli.period` is a whole number of seconds, at least 60s, that
  divides a day evenly (60s, 300s, 3600s, 86400s, ...).
- `total_ratio_threshold.threshold` is between 0 and 1.
- Every `range` needs `min`, `max` or both, with `min <= max`.

YAML to provider mapping:

| YAML | `google_monitoring_slo` |
|---|---|
| `rolling_days` | `rolling_period_days` |
| `basic_sli.threshold` | `basic_sli.latency.threshold` |
| `request_based_sli.total_ratio` | `request_based_sli.good_total_ratio` |
| `request_based_sli.distribution_cut.filter` | `request_based_sli.distribution_cut.distribution_filter` |
| `window_based_sli` | `windows_based_sli` |
| `window_based_sli.period` | `windows_based_sli.window_period` |
| `window_based_sli.total_ratio_threshold` | `windows_based_sli.good_total_ratio_threshold` (with `total_ratio` / `distribution_cut` under `performance`) |
| `window_based_sli.metric_mean_in_range` / `metric_sum_in_range` | `windows_based_sli.metric_mean_in_range` / `metric_sum_in_range` |

### Labels

`user_labels` (channels) and `labels` (alert policies, services, SLOs) follow
the Cloud Monitoring rules:

- at most 64 labels;
- keys start with a lowercase letter and contain only lowercase letters,
  digits, `_` and `-`, up to 63 characters;
- values contain only lowercase letters, digits, `_` and `-`, up to 63
  characters, and may be empty.

PromQL condition `labels` are different: they are Prometheus labels, whose
keys must be valid Prometheus label names.

## Validation

The submodule [`modules/config`](modules/config) parses the YAML file,
normalizes it and checks it. The root module turns any problem into a single
plan error before Google Cloud is contacted:

```
Error: Resource precondition failed

The monitoring configuration in "./monitoring.yaml" is invalid (5 problem(s)):
  - monitoring.shop.notification_channels.shop-team.type: 'emial' is not valid, expected one of email, pubsub, webhook_auth_token
  - monitoring.shop.alert_policies.order-errors.channels: 'ops-team' is neither a [CHANNEL_ID] of monitoring.shop.notification_channels, a "<KEY_ID>/<CHANNEL_ID>" of another entry, nor a channel resource name 'projects/<project>/notificationChannels/<id>'
  - monitoring.shop.alert_policies.order-errors.conditions.too-many-errors.comparison: 'COMPARISON_GE' is not supported, expected COMPARISON_GT or COMPARISON_LT (the only comparisons the Cloud Monitoring API accepts for threshold conditions)
  - monitoring.shop.alert_policies.order-errors.conditions.too-many-errors.duration: must be a multiple of 60 seconds for threshold conditions (e.g. 0s, 60s, 120s)
  - monitoring.shop.alert_policies.order-errors.conditions.too-many-errors.aggregations.per-5-minutes: 'alignment_period' is required when per_series_aligner is set to something other than ALIGN_NONE
```

A missing `config_file` fails the variable's own validation. A YAML syntax
error is reported by Terraform's `yamldecode`, with line and column.

What is checked:

- **Structure**: unknown keys, missing required keys, value types (string,
  number, boolean, duration, mapping, list), ID levels that are not mappings,
  the top-level `monitoring` mapping and `x-` keys, `/` in a `<KEY_ID>`.
- **Projects and names**: project IDs and numbers, full topic, log bucket,
  channel and service names, email addresses, `http(s)://` webhook URLs,
  logs-based metric names, label keys and values, Prometheus label names.
- **Allowed values** of every enumerated field (case-insensitive).
- **Type-specific fields**: fields that only apply to another channel or
  condition type, condition types that don't match the policy type, `unit` and
  `bucket_options` on the wrong metric types.
- **References**: channel and SLO service references resolve, channels are in
  the policy's project, `webhook_auth_tokens` keys match webhook channels, every
  webhook channel has a token.
- **Cross-field rules**: DISTRIBUTION metrics, labels with extractors, exactly
  one bucket layout, ratio conditions, aligner/reducer/period combinations,
  exactly one SLO period, SLI and criterion, basic SLIs only on auto-detected
  services, LOG policies with one condition and a rate limit.
- **API limits**: 1 to 6 conditions, filter and documentation lengths, duration
  multiples and minimums, alignment period range, SLO goal, rolling days,
  window period, trigger and range bounds, 64 labels, duplicate logs-based
  metric names in one project, duplicate channel references.

Not checked, and reported by the API at apply time: the syntax of monitoring
filters, logging queries and PromQL; whether referenced metric types exist;
the dashboard JSON beyond being an object; whether existing channels and
services referenced by full name exist; IAM permissions and enabled APIs.

The fixtures in [`tests/fixtures`](tests/fixtures) trigger each rule. The exact
messages they produce are in [`tests/fixtures/expected`](tests/fixtures/expected).

## Extensions and differences from the original structure

`structure.yaml` follows the original structure specification. These
additions are marked `- extension` there:

| Extension | Why |
|---|---|
| `logging_metrics.<METRIC_ID>.bucket_options` | The API requires a histogram layout for `DISTRIBUTION` metrics, and the original structure has no field for it. |
| `conditions.<CONDITION_ID>.denominator_filter` | `denominator_aggregations` only means something together with a denominator time series. |
| `"<KEY_ID>/<CHANNEL_ID>"` and full channel names in `channels` | Share a channel between entries with the same ops project, or use channels managed elsewhere. |
| `"<KEY_ID>/<SERVICE_ID>"` and full service names in `slos.<SLO_ID>.service` | SLOs on services of other entries, and on auto-detected services, which basic SLIs need. |
| Top-level `x-` keys | A place for YAML anchors shared by several entries. |
| Durations as numbers | `duration: 60` is accepted as `60s`. |
| Inputs `webhook_auth_tokens`, `webhook_token_query_parameter`, `include_policy_description_in_documentation`, `dashboard_base_dir` | Keep webhook tokens out of the YAML file, control how the token and the description are sent, and choose where dashboard files are read from. |

Where the original structure and the Cloud Monitoring API disagree, the
module follows the API:

| Field | Original structure | This module |
|---|---|---|
| condition `filter` | required for `matched_log`, optional for `absent` and `threshold` | required for all three; the API rejects threshold and absent conditions without a filter |
| `comparison` | not specified | `COMPARISON_GT` or `COMPARISON_LT`; the API rejects other comparisons for threshold conditions |
| SLO `goal` | `0 < goal <= 0.999` | `0 < goal <= 0.9999`, the API's limit |
| `rolling_days`, `calendar_period` | both marked required | exactly one; an SLO has a single compliance period |
| SLI `range` | optional | required, with at least one of `min` and `max` |
| `incidents_per_duration` | required for `matched_log` | required for `LOG` policies, rejected for other types |
| `basic_sli` | no restriction | rejected for custom services, which have no basic SLI |
| alert policy `description` | a policy field | Cloud Monitoring has no such field: it is returned by the `alert_policies` output, or prepended to the documentation |
| `<KEY_ID>` | any name | any name without `/` |

## Operational notes

- **Renaming an ID replaces the resource.** Instance keys are
  `"<KEY_ID>/<ID>"`, so renaming a `<KEY_ID>` or an ID destroys the resource
  and creates a new one. Use a `moved` block in the calling module to keep it:

  ```hcl
  moved {
    from = module.monitoring.google_monitoring_alert_policy.this["shop/orders-5xx"]
    to   = module.monitoring.google_monitoring_alert_policy.this["shop/orders-server-errors"]
  }
  ```

  For dashboards and logging metrics, the ID is also the display name. With a
  `moved` block, the new name is applied as an in-place update.
- **Logs-based metrics**: `kind` and `type` cannot be changed. A new name or
  project replaces the metric, and label changes can too. See
  [Logging metrics](#logging-metrics).
- **Alert timing.** The module only checks that `active_duration` and
  `incidents_per_duration` are positive whole seconds. Typical values are 1800s
  (30 minutes) or more for auto-close, and 300s (5 minutes) or more between
  notifications. The API reports values it does not accept at apply time.
- **Existing metrics-scope links** cannot be created again: import them, or set
  `ignore_linkage: true`.
- **Secrets in state**: webhook URLs, which include their token, are stored in
  the Terraform state.
- **Pub/Sub channels** need the publisher grant described in
  [Notification channels](#notification-channels).

## Examples

| Example | Shows |
|---|---|
| [`examples/basic`](examples/basic) | One proc/ops pair with a dashboard, a logs-based metric, an email channel and a threshold alert on that metric. |
| [`examples/complete`](examples/complete) | Every supported field, with comments: counter and distribution metrics, the three channel types (webhook token from a variable), threshold with ratio, absent, log-match and PromQL policies, a custom service and SLOs covering every SLI variant. |
| [`examples/multi-project`](examples/multi-project) | Several entries sharing an ops project, a shared channel referenced as `"<KEY_ID>/<CHANNEL_ID>"`, `ignore_linkage`, proc equal to ops, and YAML anchors under an `x-` key. |

The complete example needs its webhook token:

```sh
cd examples/complete
export TF_VAR_webhook_auth_tokens='{"payments/payments-webhook":"<token>"}'
terraform init && terraform plan
```

## GitLab CI/CD

[`gitlab/`](gitlab) runs the module from a GitLab pipeline. Every merge request
checks the YAML file and shows the plan. A manual job on the default branch
applies it. State is kept in GitLab-managed Terraform state, and the pipeline
signs in to Google Cloud with workload identity federation, a service account
key or the runner's identity. The module itself needs no changes; see
[`gitlab/README.md`](gitlab/README.md) for the setup.

## Testing

```sh
terraform init
terraform test
```

The suite needs Terraform 1.7 or later. It needs no Google Cloud credentials:
the submodule tests only evaluate data, and the root module tests use a mocked
google provider.

| File | Runs | Covers |
|---|---|---|
| [`tests/config_validation.tftest.hcl`](tests/config_validation.tftest.hcl) | 18 | The examples and valid fixtures produce no errors. Each invalid fixture produces exactly the messages in `tests/fixtures/expected/`. |
| [`tests/config_normalization.tftest.hcl`](tests/config_normalization.tftest.hcl) | 7 | Normalized values: defaults, durations, enum case, label maps, dashboards JSON, references, linkage. |
| [`tests/module.tftest.hcl`](tests/module.tftest.hcl) | 8 | Resource arguments with a mocked provider: references between resources, webhook URLs and token precedence, documentation, the examples, and failures for invalid YAML, a missing file and a bad query parameter name. |
| [`tests/lifecycle.tftest.hcl`](tests/lifecycle.tftest.hcl) | 3 | Consecutive applies with a mocked provider: renaming a logs-based metric replaces it, while a description change is an in-place update. |

[CI](.github/workflows/ci.yml) runs `terraform fmt -check`, `terraform test` on
Terraform 1.7.5 and the latest release, and plans every example against the
real provider on Terraform 1.5.7 and the latest release. It also checks the
GitLab setup: the pipeline file against GitLab's schema, the scripts with
ShellCheck, `gitlab/deployment` with its `monitoring.yaml` check, and the plan
report script.

## Repository layout

```
.
├── main.tf                     # config submodule call, validation gate, webhook URLs
├── monitored_projects.tf       # google_monitoring_monitored_project
├── dashboards.tf               # google_monitoring_dashboard
├── logging_metrics.tf          # google_logging_metric
├── notification_channels.tf    # google_monitoring_notification_channel
├── alert_policies.tf           # google_monitoring_alert_policy
├── services.tf                 # google_monitoring_custom_service
├── slos.tf                     # google_monitoring_slo
├── variables.tf, outputs.tf, versions.tf
├── structure.yaml              # field-by-field reference of the YAML file
├── modules/config/             # parse.tf -> normalize.tf -> validate.tf (schema.tf: keys, types, enums)
├── examples/                   # basic, complete, multi-project
├── tests/                      # terraform test suites, fixtures and expected errors
├── gitlab/                     # GitLab CI/CD: pipeline, deployment (monitoring.yaml), scripts
└── .github/workflows/ci.yml    # GitHub Actions CI
```
