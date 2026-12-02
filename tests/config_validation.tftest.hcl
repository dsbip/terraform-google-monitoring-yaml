# -----------------------------------------------------------------------------
# Validation tests of the YAML parser (modules/config).
#
# Every invalid fixture in tests/fixtures must produce exactly the messages
# listed in tests/fixtures/expected/<fixture>.json: no message may be missing
# and no unexpected message may appear. Valid files must produce no message.
#
# Run from the repository root:  terraform init && terraform test
# -----------------------------------------------------------------------------

# --- Valid files --------------------------------------------------------------

run "example_basic_is_valid" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "examples/basic/monitoring.yaml"
  }
  assert {
    condition     = length(output.errors) == 0
    error_message = "examples/basic/monitoring.yaml is invalid:\n${join("\n", output.errors)}"
  }
}

run "example_complete_is_valid" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file             = "examples/complete/monitoring.yaml"
    webhook_auth_token_keys = ["payments/payments-webhook"]
  }
  assert {
    condition     = length(output.errors) == 0
    error_message = "examples/complete/monitoring.yaml is invalid:\n${join("\n", output.errors)}"
  }
}

run "example_multi_project_is_valid" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "examples/multi-project/monitoring.yaml"
  }
  assert {
    condition     = length(output.errors) == 0
    error_message = "examples/multi-project/monitoring.yaml is invalid:\n${join("\n", output.errors)}"
  }
}

run "normalization_fixture_is_valid" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file             = "tests/fixtures/normalization.yaml"
    webhook_auth_token_keys = ["main/hook-var"]
  }
  assert {
    condition     = length(output.errors) == 0
    error_message = "tests/fixtures/normalization.yaml is invalid:\n${join("\n", output.errors)}"
  }
}

run "empty_monitoring_key_is_valid" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/empty_monitoring.yaml"
  }
  assert {
    condition     = length(output.errors) == 0 && length(output.entries) == 0 && length(output.alert_policies) == 0
    error_message = "An empty monitoring key must be valid and create nothing."
  }
}

# --- Invalid files ------------------------------------------------------------

run "missing_file" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/does-not-exist.yaml"
  }
  assert {
    condition     = jsonencode(output.errors) == jsonencode(["tests/fixtures/does-not-exist.yaml: file not found"])
    error_message = "Unexpected errors: ${jsonencode(output.errors)}"
  }
}

run "empty_file" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/empty.yaml"
  }
  assert {
    condition     = toset(output.errors) == toset(jsondecode(file("tests/fixtures/expected/empty.json")))
    error_message = "Unexpected: ${jsonencode(setsubtract(output.errors, jsondecode(file("tests/fixtures/expected/empty.json"))))}\nMissing: ${jsonencode(setsubtract(jsondecode(file("tests/fixtures/expected/empty.json")), output.errors))}"
  }
}

run "comments_only_file" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/comments_only.yaml"
  }
  assert {
    condition     = toset(output.errors) == toset(jsondecode(file("tests/fixtures/expected/comments_only.json")))
    error_message = "Unexpected: ${jsonencode(setsubtract(output.errors, jsondecode(file("tests/fixtures/expected/comments_only.json"))))}\nMissing: ${jsonencode(setsubtract(jsondecode(file("tests/fixtures/expected/comments_only.json")), output.errors))}"
  }
}

run "monitoring_is_a_list" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/invalid_monitoring_list.yaml"
  }
  assert {
    condition     = toset(output.errors) == toset(jsondecode(file("tests/fixtures/expected/invalid_monitoring_list.json")))
    error_message = "Unexpected: ${jsonencode(setsubtract(output.errors, jsondecode(file("tests/fixtures/expected/invalid_monitoring_list.json"))))}\nMissing: ${jsonencode(setsubtract(jsondecode(file("tests/fixtures/expected/invalid_monitoring_list.json")), output.errors))}"
  }
}

run "invalid_document" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/invalid_document.yaml"
  }
  assert {
    condition     = length(output.errors) == length(jsondecode(file("tests/fixtures/expected/invalid_document.json")))
    error_message = "Expected ${length(jsondecode(file("tests/fixtures/expected/invalid_document.json")))} errors, got ${length(output.errors)}:\n${join("\n", output.errors)}"
  }
  assert {
    condition     = toset(output.errors) == toset(jsondecode(file("tests/fixtures/expected/invalid_document.json")))
    error_message = "Unexpected: ${jsonencode(setsubtract(output.errors, jsondecode(file("tests/fixtures/expected/invalid_document.json"))))}\nMissing: ${jsonencode(setsubtract(jsondecode(file("tests/fixtures/expected/invalid_document.json")), output.errors))}"
  }
}

run "invalid_logging_metrics" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/invalid_logging_metrics.yaml"
  }
  assert {
    condition     = length(output.errors) == length(jsondecode(file("tests/fixtures/expected/invalid_logging_metrics.json")))
    error_message = "Expected ${length(jsondecode(file("tests/fixtures/expected/invalid_logging_metrics.json")))} errors, got ${length(output.errors)}:\n${join("\n", output.errors)}"
  }
  assert {
    condition     = toset(output.errors) == toset(jsondecode(file("tests/fixtures/expected/invalid_logging_metrics.json")))
    error_message = "Unexpected: ${jsonencode(setsubtract(output.errors, jsondecode(file("tests/fixtures/expected/invalid_logging_metrics.json"))))}\nMissing: ${jsonencode(setsubtract(jsondecode(file("tests/fixtures/expected/invalid_logging_metrics.json")), output.errors))}"
  }
}

run "invalid_channels" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/invalid_channels.yaml"
    # Tokens passed for a non-webhook channel and for an unknown channel.
    webhook_auth_token_keys = ["e/c1", "e/missing"]
  }
  assert {
    condition     = length(output.errors) == length(jsondecode(file("tests/fixtures/expected/invalid_channels.json")))
    error_message = "Expected ${length(jsondecode(file("tests/fixtures/expected/invalid_channels.json")))} errors, got ${length(output.errors)}:\n${join("\n", output.errors)}"
  }
  assert {
    condition     = toset(output.errors) == toset(jsondecode(file("tests/fixtures/expected/invalid_channels.json")))
    error_message = "Unexpected: ${jsonencode(setsubtract(output.errors, jsondecode(file("tests/fixtures/expected/invalid_channels.json"))))}\nMissing: ${jsonencode(setsubtract(jsondecode(file("tests/fixtures/expected/invalid_channels.json")), output.errors))}"
  }
}

run "invalid_policies" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/invalid_policies.yaml"
  }
  assert {
    condition     = length(output.errors) == length(jsondecode(file("tests/fixtures/expected/invalid_policies.json")))
    error_message = "Expected ${length(jsondecode(file("tests/fixtures/expected/invalid_policies.json")))} errors, got ${length(output.errors)}:\n${join("\n", output.errors)}"
  }
  assert {
    condition     = toset(output.errors) == toset(jsondecode(file("tests/fixtures/expected/invalid_policies.json")))
    error_message = "Unexpected: ${jsonencode(setsubtract(output.errors, jsondecode(file("tests/fixtures/expected/invalid_policies.json"))))}\nMissing: ${jsonencode(setsubtract(jsondecode(file("tests/fixtures/expected/invalid_policies.json")), output.errors))}"
  }
}

run "invalid_conditions" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/invalid_conditions.yaml"
  }
  assert {
    condition     = length(output.errors) == length(jsondecode(file("tests/fixtures/expected/invalid_conditions.json")))
    error_message = "Expected ${length(jsondecode(file("tests/fixtures/expected/invalid_conditions.json")))} errors, got ${length(output.errors)}:\n${join("\n", output.errors)}"
  }
  assert {
    condition     = toset(output.errors) == toset(jsondecode(file("tests/fixtures/expected/invalid_conditions.json")))
    error_message = "Unexpected: ${jsonencode(setsubtract(output.errors, jsondecode(file("tests/fixtures/expected/invalid_conditions.json"))))}\nMissing: ${jsonencode(setsubtract(jsondecode(file("tests/fixtures/expected/invalid_conditions.json")), output.errors))}"
  }
}

run "invalid_slos" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/invalid_slos.yaml"
  }
  assert {
    condition     = length(output.errors) == length(jsondecode(file("tests/fixtures/expected/invalid_slos.json")))
    error_message = "Expected ${length(jsondecode(file("tests/fixtures/expected/invalid_slos.json")))} errors, got ${length(output.errors)}:\n${join("\n", output.errors)}"
  }
  assert {
    condition     = toset(output.errors) == toset(jsondecode(file("tests/fixtures/expected/invalid_slos.json")))
    error_message = "Unexpected: ${jsonencode(setsubtract(output.errors, jsondecode(file("tests/fixtures/expected/invalid_slos.json"))))}\nMissing: ${jsonencode(setsubtract(jsondecode(file("tests/fixtures/expected/invalid_slos.json")), output.errors))}"
  }
}

run "invalid_types" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/invalid_types.yaml"
  }
  assert {
    condition     = length(output.errors) == length(jsondecode(file("tests/fixtures/expected/invalid_types.json")))
    error_message = "Expected ${length(jsondecode(file("tests/fixtures/expected/invalid_types.json")))} errors, got ${length(output.errors)}:\n${join("\n", output.errors)}"
  }
  assert {
    condition     = toset(output.errors) == toset(jsondecode(file("tests/fixtures/expected/invalid_types.json")))
    error_message = "Unexpected: ${jsonencode(setsubtract(output.errors, jsondecode(file("tests/fixtures/expected/invalid_types.json"))))}\nMissing: ${jsonencode(setsubtract(jsondecode(file("tests/fixtures/expected/invalid_types.json")), output.errors))}"
  }
}

run "invalid_lengths" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file = "tests/fixtures/invalid_lengths.yaml"
  }
  assert {
    condition     = length(output.errors) == length(jsondecode(file("tests/fixtures/expected/invalid_lengths.json")))
    error_message = "Expected ${length(jsondecode(file("tests/fixtures/expected/invalid_lengths.json")))} errors, got ${length(output.errors)}:\n${join("\n", output.errors)}"
  }
  assert {
    condition     = toset(output.errors) == toset(jsondecode(file("tests/fixtures/expected/invalid_lengths.json")))
    error_message = "Unexpected: ${jsonencode(setsubtract(output.errors, jsondecode(file("tests/fixtures/expected/invalid_lengths.json"))))}\nMissing: ${jsonencode(setsubtract(jsondecode(file("tests/fixtures/expected/invalid_lengths.json")), output.errors))}"
  }
}

# The 8192 character limit applies to the final documentation, so prepending
# the description pushes the 8190 character doc_content of "near-limit" over.
run "invalid_lengths_with_description_in_documentation" {
  command = plan
  module {
    source = "./modules/config"
  }
  variables {
    config_file                                 = "tests/fixtures/invalid_lengths.yaml"
    include_policy_description_in_documentation = true
  }
  assert {
    condition     = length(output.errors) == length(jsondecode(file("tests/fixtures/expected/invalid_lengths.json"))) + 1
    error_message = "Unexpected errors:\n${join("\n", output.errors)}"
  }
  assert {
    condition = alltrue([
      contains(output.errors, "monitoring.e.alert_policies.long-doc.doc_content: the documentation content must not exceed 8192 characters (including the prepended description)"),
      contains(output.errors, "monitoring.e.alert_policies.near-limit.doc_content: the documentation content must not exceed 8192 characters (including the prepended description)"),
    ])
    error_message = "Missing documentation length errors:\n${join("\n", output.errors)}"
  }
}
