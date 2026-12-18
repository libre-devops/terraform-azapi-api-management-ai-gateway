# Plan-time tests that the variable validations refuse what would build a broken gateway, with mocked
# providers.

mock_provider "azurerm" {}

mock_provider "azapi" {}

variables {
  api_management_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ApiManagement/service/apim-ldo-uks-tst-001"

  accounts = {
    uks = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.CognitiveServices/accounts/ais-ldo-uks-tst-001" }
  }

  principal_id = "11111111-1111-1111-1111-111111111111"
}

run "rejects_a_backend_on_an_unknown_account" {
  command = plan

  variables {
    apis = { llm = { path = "openai", backends = { primary = { account = "nope" } } } }
  }

  expect_failures = [var.apis]
}

run "rejects_an_api_without_backends" {
  command = plan

  variables {
    apis = { llm = { path = "openai", backends = {} } }
  }

  expect_failures = [var.apis]
}

run "rejects_an_unknown_compatibility" {
  command = plan

  variables {
    apis = { llm = { path = "openai", compatibility = "bedrock", backends = { primary = { account = "uks" } } } }
  }

  expect_failures = [var.apis]
}

run "rejects_a_priority_out_of_range" {
  command = plan

  variables {
    apis = { llm = { path = "openai", backends = { primary = { account = "uks", priority = 101 } } } }
  }

  expect_failures = [var.apis]
}

run "rejects_session_affinity_on_an_old_api_version" {
  command = plan

  variables {
    apis = {
      llm = {
        path             = "openai"
        session_affinity = {}
        backends         = { a = { account = "uks" }, b = { account = "uks" } }
      }
    }
  }

  expect_failures = [var.apis]
}

run "rejects_token_metrics_without_a_logger" {
  command = plan

  variables {
    apis = { llm = { path = "openai", token_metric = {}, backends = { primary = { account = "uks" } } } }
  }

  expect_failures = [var.apis]
}

run "rejects_more_than_five_metric_dimensions" {
  command = plan

  variables {
    application_insights_logger_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ApiManagement/service/apim-ldo-uks-tst-001/loggers/appi"
    apis = {
      llm = {
        path = "openai"
        token_metric = {
          dimensions        = ["API ID", "Operation ID", "Product ID", "Subscription ID", "Location"]
          custom_dimensions = { Team = "@(context.Product.Name)" }
        }
        backends = { primary = { account = "uks" } }
      }
    }
  }

  expect_failures = [var.apis]
}

run "rejects_an_unknown_default_dimension" {
  command = plan

  variables {
    application_insights_logger_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ApiManagement/service/apim-ldo-uks-tst-001/loggers/appi"
    apis = {
      llm = {
        path         = "openai"
        token_metric = { dimensions = ["Model"] }
        backends     = { primary = { account = "uks" } }
      }
    }
  }

  expect_failures = [var.apis]
}

run "rejects_oversized_llm_log_messages" {
  command = plan

  variables {
    apis = { llm = { path = "openai", llm_logging = { prompts = true, max_message_bytes = 300000 }, backends = { primary = { account = "uks" } } } }
  }

  expect_failures = [var.apis]
}

run "rejects_a_content_safety_threshold_out_of_range" {
  command = plan

  variables {
    apis = { llm = { path = "openai", content_safety = { account = "uks", categories = { Hate = 8 } }, backends = { primary = { account = "uks" } } } }
  }

  expect_failures = [var.apis]
}

run "rejects_semantic_cache_with_a_user_assigned_identity" {
  command = plan

  variables {
    identity_client_id = "44444444-4444-4444-4444-444444444444"
    apis = {
      llm = {
        path           = "openai"
        semantic_cache = { embeddings_account = "uks", embeddings_deployment = "text-embedding-3-small" }
        backends       = { primary = { account = "uks" } }
      }
    }
  }

  expect_failures = [var.apis]
}

run "rejects_a_semantic_cache_threshold_above_one" {
  command = plan

  variables {
    apis = {
      llm = {
        path           = "openai"
        semantic_cache = { embeddings_account = "uks", embeddings_deployment = "text-embedding-3-small", score_threshold = 1.5 }
        backends       = { primary = { account = "uks" } }
      }
    }
  }

  expect_failures = [var.apis]
}

run "rejects_wildcard_operations_in_lower_case" {
  command = plan

  variables {
    apis = { llm = { path = "openai", operations = ["post"], backends = { primary = { account = "uks" } } } }
  }

  expect_failures = [var.apis]
}

run "rejects_a_path_with_a_leading_slash" {
  command = plan

  variables {
    apis = { llm = { path = "/openai", backends = { primary = { account = "uks" } } } }
  }

  expect_failures = [var.apis]
}

run "rejects_an_external_cache_with_both_sources" {
  command = plan

  variables {
    external_cache = {
      key_vault_secret_id = "https://kv-ldo-uks-tst-001.vault.azure.net/secrets/redis"
      named_value         = "redis"
    }
  }

  expect_failures = [var.external_cache]
}

run "rejects_a_quota_without_a_period" {
  command = plan

  variables {
    team_quotas = { team-a = { token_quota = 1000 } }
  }

  expect_failures = [var.team_quotas]
}

run "rejects_a_team_quota_with_no_limit" {
  command = plan

  variables {
    team_quotas = { team-a = {} }
  }

  expect_failures = [var.team_quotas]
}

run "rejects_role_assignments_without_a_principal" {
  command = plan

  variables {
    principal_id = null
  }

  expect_failures = [var.principal_id]
}

run "rejects_a_malformed_api_version" {
  command = plan

  variables {
    backend_api_version = "latest"
  }

  expect_failures = [var.backend_api_version]
}

run "rejects_an_account_id_of_another_type" {
  command = plan

  variables {
    accounts = { uks = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.KeyVault/vaults/kv" } }
  }

  expect_failures = [var.accounts]
}
