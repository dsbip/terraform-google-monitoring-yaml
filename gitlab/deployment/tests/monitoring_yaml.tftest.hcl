# -----------------------------------------------------------------------------
# Checks monitoring.yaml without any Google Cloud access: the google provider
# is mocked, so no credentials are needed and nothing is created.
#
#   terraform init -backend=false
#   terraform test
#
# If the file has a mistake, the run fails with the module's validation
# messages (one line per problem, with the path of the offending value). The
# check-config job runs this in every pipeline, merge requests included.
# -----------------------------------------------------------------------------

mock_provider "google" {}

variables {
  # The real webhook tokens are only given to the plan and apply jobs. Pass a
  # placeholder for every webhook_auth_token channel in monitoring.yaml so the
  # check does not report them as missing.
  # Malformed parts are skipped here; the module reports them.
  webhook_auth_tokens = merge(flatten([
    for key_id, entry in try({ for k, v in yamldecode(file("monitoring.yaml")).monitoring : k => v if can(keys(v)) }, {}) : [
      for channel_id, channel in try({ for k, v in entry.notification_channels : k => v if can(keys(v)) }, {}) :
      { "${key_id}/${channel_id}" = "placeholder-token" }
      if try(lower(channel.type), "") == "webhook_auth_token"
    ]
  ])...)
}

run "monitoring_yaml_is_valid" {
  # A mocked apply: evaluates every resource the YAML file defines.
  command = apply
}
