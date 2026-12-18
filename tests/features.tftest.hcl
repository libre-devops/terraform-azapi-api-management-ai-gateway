# Plan-time tests of each opt-in feature, with mocked providers: the pool, session affinity, retry,
# token metrics, LLM logging, semantic caching with an external cache, content safety, team token
# limits, the compatibility modes, imports, products, extra policy XML and a user-assigned identity.

mock_provider "azurerm" {}

mock_provider "azapi" {}

variables {
  api_management_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ApiManagement/service/apim-ldo-uks-tst-001"
  principal_id      = "11111111-1111-1111-1111-111111111111"

  accounts = {
    uks    = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.CognitiveServices/accounts/ais-ldo-uks-tst-001" }
    swc    = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.CognitiveServices/accounts/ais-ldo-swc-tst-001", custom_subdomain_name = "ldo-swc-models" }
    safety = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.CognitiveServices/accounts/cs-ldo-uks-tst-001" }
  }

  apis = {
    llm = {
      path = "openai"
      backends = {
        primary   = { account = "uks", priority = 1, weight = 3 }
        secondary = { account = "swc", priority = 1, weight = 1 }
        spill     = { account = "swc", priority = 2 }
      }
    }
  }
}

run "several_backends_make_a_pool" {
  command = plan

  assert {
    condition = (
      length(azurerm_api_management_backend.this) == 3 &&
      azapi_resource.pool["llm"].name == "llm-pool" &&
      azapi_resource.pool["llm"].type == "Microsoft.ApiManagement/service/backends@2024-05-01" &&
      azapi_resource.pool["llm"].parent_id == var.api_management_id &&
      azapi_resource.pool["llm"].body.properties.type == "Pool"
    )
    error_message = "Three backends give three model backends and one Pool backend on the instance."
  }

  assert {
    condition = (
      length(azapi_resource.pool["llm"].body.properties.pool.services) == 3 &&
      azapi_resource.pool["llm"].body.properties.pool.services[0].id == "${var.api_management_id}/backends/llm-primary" &&
      azapi_resource.pool["llm"].body.properties.pool.services[0].weight == 3 &&
      azapi_resource.pool["llm"].body.properties.pool.services[2].id == "${var.api_management_id}/backends/llm-spill" &&
      azapi_resource.pool["llm"].body.properties.pool.services[2].priority == 2
    )
    error_message = "The pool lists each model backend by id with its priority and weight."
  }

  assert {
    condition     = !can(azapi_resource.pool["llm"].body.properties.pool.sessionAffinity)
    error_message = "No session affinity unless asked for."
  }

  assert {
    condition = (
      output.backend_names["llm"] == "llm-pool" &&
      strcontains(output.api_policy_xml["llm"], "<set-backend-service backend-id=\"llm-pool\" />") &&
      contains(keys(output.pool_ids), "llm")
    )
    error_message = "The policy routes to the pool."
  }

  assert {
    condition = (
      azurerm_api_management_backend.this["llm/secondary"].url == "https://ldo-swc-models.openai.azure.com/openai" &&
      length(azurerm_role_assignment.this) == 2
    )
    error_message = "custom_subdomain_name forms the URL, and an account used twice gets one role assignment."
  }
}

run "session_affinity_needs_a_newer_api_version" {
  command = plan

  variables {
    backend_api_version = "2024-10-01-preview"
    apis = {
      llm = {
        path             = "openai"
        session_affinity = {}
        backends = {
          primary   = { account = "uks" }
          secondary = { account = "swc" }
        }
      }
    }
  }

  assert {
    condition = (
      azapi_resource.pool["llm"].type == "Microsoft.ApiManagement/service/backends@2024-10-01-preview" &&
      azapi_resource.pool["llm"].body.properties.pool.sessionAffinity.sessionId.source == "Cookie" &&
      azapi_resource.pool["llm"].body.properties.pool.sessionAffinity.sessionId.name == "SessionId"
    )
    error_message = "session_affinity sets a cookie session id on the pool."
  }
}

run "retry_moves_to_another_backend" {
  command = plan

  variables {
    apis = {
      llm = {
        path  = "openai"
        retry = { status_codes = [429, 503] }
        backends = {
          primary   = { account = "uks" }
          secondary = { account = "swc" }
        }
      }
    }
  }

  assert {
    condition     = strcontains(output.api_policy_xml["llm"], "<retry condition=\"@(context.Response.StatusCode == 429 || context.Response.StatusCode == 503)\" count=\"2\" interval=\"0\" first-fast-retry=\"true\">")
    error_message = "retry retries on each listed status code."
  }

  assert {
    condition     = strcontains(output.api_policy_xml["llm"], "<forward-request buffer-request-body=\"true\" />")
    error_message = "The request body is buffered so it can be sent again."
  }
}

run "a_circuit_breaker_can_be_turned_off" {
  command = plan

  variables {
    apis = {
      llm = {
        path            = "openai"
        circuit_breaker = { enabled = false }
        backends        = { primary = { account = "uks" } }
      }
    }
  }

  assert {
    condition     = length(azurerm_api_management_backend.this["llm/primary"].circuit_breaker_rule) == 0
    error_message = "circuit_breaker.enabled = false leaves the rule off."
  }
}

run "token_metrics_go_through_application_insights" {
  command = plan

  variables {
    application_insights_logger_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ApiManagement/service/apim-ldo-uks-tst-001/loggers/appi"
    apis = {
      llm = {
        path         = "openai"
        token_metric = { custom_dimensions = { Team = "@(context.Product.Name)" } }
        backends     = { primary = { account = "uks" } }
      }
    }
  }

  assert {
    condition = (
      strcontains(output.api_policy_xml["llm"], "<llm-emit-token-metric namespace=\"llm\">") &&
      strcontains(output.api_policy_xml["llm"], "<dimension name=\"API ID\" />") &&
      strcontains(output.api_policy_xml["llm"], "<dimension name=\"Subscription ID\" />") &&
      strcontains(output.api_policy_xml["llm"], "<dimension name=\"Team\" value=\"@(context.Product.Name)\" />")
    )
    error_message = "The policy emits token metrics with the default and custom dimensions."
  }

  assert {
    condition = (
      azurerm_api_management_api_diagnostic.this["llm"].identifier == "applicationinsights" &&
      azurerm_api_management_api_diagnostic.this["llm"].metrics_enabled == true &&
      azurerm_api_management_api_diagnostic.this["llm"].api_management_logger_id == var.application_insights_logger_id &&
      azurerm_api_management_api_diagnostic.this["llm"].sampling_percentage == 100 &&
      azurerm_api_management_api_diagnostic.this["llm"].log_client_ip == false
    )
    error_message = "The API's applicationinsights diagnostic has metrics on, pointed at the given logger."
  }

  assert {
    condition     = length(azurerm_api_management_api_diagnostic.this["llm"].frontend_request) == 0 && length(azurerm_api_management_api_diagnostic.this["llm"].backend_response) == 0
    error_message = "No request or response bodies are logged to Application Insights."
  }
}

run "llm_logging_defaults_to_usage_only" {
  command = plan

  variables {
    apis = {
      llm = {
        path        = "openai"
        llm_logging = {}
        backends    = { primary = { account = "uks" } }
      }
    }
  }

  assert {
    condition = (
      azapi_resource.llm_diagnostic["llm"].name == "azuremonitor" &&
      azapi_resource.llm_diagnostic["llm"].type == "Microsoft.ApiManagement/service/apis/diagnostics@2024-06-01-preview" &&
      azapi_resource.llm_diagnostic["llm"].body.properties.loggerId == "${var.api_management_id}/loggers/azuremonitor" &&
      azapi_resource.llm_diagnostic["llm"].body.properties.largeLanguageModel.logs == "enabled"
    )
    error_message = "llm_logging turns on LLM logs on the API's azuremonitor diagnostic."
  }

  assert {
    condition = (
      !can(azapi_resource.llm_diagnostic["llm"].body.properties.largeLanguageModel.requests) &&
      !can(azapi_resource.llm_diagnostic["llm"].body.properties.largeLanguageModel.responses)
    )
    error_message = "Prompts and completions stay out of the logs unless asked for."
  }
}

run "llm_logging_can_carry_messages" {
  command = plan

  variables {
    apis = {
      llm = {
        path        = "openai"
        llm_logging = { prompts = true, completions = true, max_message_bytes = 8192 }
        backends    = { primary = { account = "uks" } }
      }
    }
  }

  assert {
    condition = (
      azapi_resource.llm_diagnostic["llm"].body.properties.largeLanguageModel.requests.messages == "all" &&
      azapi_resource.llm_diagnostic["llm"].body.properties.largeLanguageModel.requests.maxSizeInBytes == 8192 &&
      azapi_resource.llm_diagnostic["llm"].body.properties.largeLanguageModel.responses.messages == "all"
    )
    error_message = "prompts and completions log the messages up to max_message_bytes."
  }
}

run "semantic_caching_with_a_key_vault_backed_cache" {
  command = plan

  variables {
    external_cache = {
      key_vault_secret_id = "https://kv-ldo-uks-tst-001.vault.azure.net/secrets/redis-connection-string"
    }
    apis = {
      llm = {
        path           = "openai"
        semantic_cache = { embeddings_account = "uks", embeddings_deployment = "text-embedding-3-small" }
        backends       = { primary = { account = "uks" } }
      }
    }
  }

  assert {
    condition = (
      azapi_resource.identity_backend["llm/embeddings"].name == "llm-embeddings" &&
      azapi_resource.identity_backend["llm/embeddings"].body.properties.url == "https://ais-ldo-uks-tst-001.openai.azure.com/openai/deployments/text-embedding-3-small/embeddings" &&
      azapi_resource.identity_backend["llm/embeddings"].body.properties.credentials.managedIdentity.resource == "https://cognitiveservices.azure.com" &&
      azapi_resource.identity_backend["llm/embeddings"].schema_validation_enabled == false
    )
    error_message = "The embeddings backend points at the deployment's embeddings URL with a managed identity credential."
  }

  assert {
    condition = (
      strcontains(output.api_policy_xml["llm"], "<llm-semantic-cache-lookup score-threshold=\"0.05\" embeddings-backend-id=\"llm-embeddings\" embeddings-backend-auth=\"system-assigned\" ignore-system-messages=\"true\">") &&
      strcontains(output.api_policy_xml["llm"], "<vary-by>@(context.Subscription.Id)</vary-by>") &&
      strcontains(output.api_policy_xml["llm"], "<llm-semantic-cache-store duration=\"60\" />")
    )
    error_message = "The policy looks up and stores in the cache, partitioned by subscription."
  }

  assert {
    condition = (
      azurerm_api_management_named_value.external_cache["ai-gateway-external-cache"].secret == true &&
      azurerm_api_management_named_value.external_cache["ai-gateway-external-cache"].value_from_key_vault[0].secret_id == var.external_cache.key_vault_secret_id &&
      azurerm_api_management_redis_cache.this["default"].connection_string == "{{ai-gateway-external-cache}}" &&
      azurerm_api_management_redis_cache.this["default"].cache_location == "default"
    )
    error_message = "The cache's connection string is a reference to a Key Vault-backed secret named value."
  }

  assert {
    condition     = length(azurerm_role_assignment.this) == 1 && azurerm_role_assignment.this["uks/openai-user"].scope == var.accounts["uks"].id
    error_message = "The embeddings account needs the same OpenAI User grant as the model, made once."
  }
}

run "an_existing_named_value_can_hold_the_connection_string" {
  command = plan

  variables {
    external_cache = { named_value = "redis-connection", cache_location = "uksouth" }
  }

  assert {
    condition = (
      length(azurerm_api_management_named_value.external_cache) == 0 &&
      azurerm_api_management_redis_cache.this["uksouth"].connection_string == "{{redis-connection}}" &&
      azurerm_api_management_redis_cache.this["uksouth"].name == "uksouth"
    )
    error_message = "named_value is referenced as is, and the cache is named after its location."
  }
}

run "content_safety_checks_prompts" {
  command = plan

  variables {
    apis = {
      llm = {
        path           = "openai"
        content_safety = { account = "safety", categories = { Hate = 2, Violence = 4 }, blocklists = ["ldo-terms"] }
        backends       = { primary = { account = "uks" } }
      }
    }
  }

  assert {
    condition = (
      azapi_resource.identity_backend["llm/content-safety"].body.properties.url == "https://cs-ldo-uks-tst-001.cognitiveservices.azure.com" &&
      azapi_resource.identity_backend["llm/content-safety"].body.properties.credentials.managedIdentity.resource == "https://cognitiveservices.azure.com" &&
      contains(keys(output.content_safety_backend_ids), "llm")
    )
    error_message = "The content safety backend points at the account's Cognitive Services endpoint with a managed identity credential."
  }

  assert {
    condition = (
      strcontains(output.api_policy_xml["llm"], "<llm-content-safety backend-id=\"llm-content-safety\" shield-prompt=\"true\" enforce-on-completions=\"false\">") &&
      strcontains(output.api_policy_xml["llm"], "<categories output-type=\"FourSeverityLevels\">") &&
      strcontains(output.api_policy_xml["llm"], "<category name=\"Hate\" threshold=\"2\" />") &&
      strcontains(output.api_policy_xml["llm"], "<id>ldo-terms</id>")
    )
    error_message = "The policy checks prompts with the given categories and blocklists."
  }

  assert {
    condition     = length(split("<llm-content-safety", output.api_policy_xml["llm"])[0]) < length(split("<authentication-managed-identity", output.api_policy_xml["llm"])[0])
    error_message = "Content safety runs before anything else is done with the request."
  }

  assert {
    condition = (
      azurerm_role_assignment.this["safety/cognitive-services-user"].role_definition_id == "/providers/Microsoft.Authorization/roleDefinitions/a97b65f3-24c7-4388-baec-2e87135dc908" &&
      azurerm_role_assignment.this["safety/cognitive-services-user"].scope == var.accounts["safety"].id
    )
    error_message = "The gateway gets Cognitive Services User on the content safety account."
  }
}

run "team_quotas_render_product_policies" {
  command = plan

  variables {
    team_quotas = {
      team-a = { tokens_per_minute = 5000 }
      team-b = { token_quota = 1000000, token_quota_period = "Monthly", counter_key = "@(context.Product.Id)", remaining_quota_tokens_header = "x-quota-remaining" }
    }
  }

  assert {
    condition     = strcontains(output.product_policy_xml["team-a"], "<llm-token-limit counter-key=\"@(context.Subscription.Id)\" tokens-per-minute=\"5000\" estimate-prompt-tokens=\"false\" remaining-tokens-header-name=\"x-ratelimit-remaining-tokens\" />")
    error_message = "A per-minute limit counts by subscription and reports the remaining tokens."
  }

  assert {
    condition     = strcontains(output.product_policy_xml["team-b"], "<llm-token-limit counter-key=\"@(context.Product.Id)\" token-quota=\"1000000\" token-quota-period=\"Monthly\" estimate-prompt-tokens=\"false\" remaining-quota-tokens-header-name=\"x-quota-remaining\" />")
    error_message = "A quota-only limit has no per-minute header."
  }
}

run "compatibility_sets_the_backend_url_and_role" {
  command = plan

  variables {
    apis = {
      models = {
        path          = "models"
        compatibility = "azure-ai"
        backends      = { primary = { account = "uks" } }
      }
      v1 = {
        path          = "openai/v1"
        compatibility = "openai-v1"
        backends      = { primary = { account = "swc", url = "https://ldo-swc-models.openai.azure.com/openai/v1/" } }
      }
    }
  }

  assert {
    condition = (
      azurerm_api_management_backend.this["models/primary"].url == "https://ais-ldo-uks-tst-001.services.ai.azure.com/models" &&
      azurerm_api_management_backend.this["v1/primary"].url == "https://ldo-swc-models.openai.azure.com/openai/v1/"
    )
    error_message = "azure-ai uses the account's model inference endpoint; url overrides the derived URL."
  }

  assert {
    condition = (
      azurerm_role_assignment.this["uks/cognitive-services-user"].role_definition_id == "/providers/Microsoft.Authorization/roleDefinitions/a97b65f3-24c7-4388-baec-2e87135dc908" &&
      azurerm_role_assignment.this["swc/openai-user"].role_definition_id == "/providers/Microsoft.Authorization/roleDefinitions/5e0bd9bd-7b93-4f28-af87-19fc36ad61bd"
    )
    error_message = "azure-ai needs Cognitive Services User; openai-v1 needs OpenAI User."
  }
}

run "an_import_replaces_the_wildcard_operations" {
  command = plan

  variables {
    apis = {
      llm = {
        path     = "openai"
        import   = { content_format = "openapi-link", content_value = "https://example.org/inference.json" }
        backends = { primary = { account = "uks" } }
        products = { team-a = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ApiManagement/service/apim-ldo-uks-tst-001/products/team-a" }
      }
    }
  }

  assert {
    condition     = length(azurerm_api_management_api_operation.this) == 0 && azurerm_api_management_api.this["llm"].import[0].content_format == "openapi-link"
    error_message = "With import, the operations come from the definition."
  }

  assert {
    condition     = azurerm_api_management_product_api.this["llm/team-a"].product_id == "team-a" && azurerm_api_management_product_api.this["llm/team-a"].api_name == "llm"
    error_message = "The API is added to each product, by the name parsed from its id."
  }
}

run "extra_policy_xml_goes_after_the_module_policies" {
  command = plan

  variables {
    apis = {
      llm = {
        path     = "openai"
        backends = { primary = { account = "uks" } }
        extra_policy_xml = {
          inbound  = "<rate-limit calls=\"100\" renewal-period=\"60\" />"
          outbound = "<set-header name=\"x-gateway\" exists-action=\"override\"><value>ldo</value></set-header>"
        }
      }
    }
  }

  assert {
    condition = (
      strcontains(output.api_policy_xml["llm"], "    <rate-limit calls=\"100\" renewal-period=\"60\" />\n  </inbound>") &&
      strcontains(output.api_policy_xml["llm"], "<value>ldo</value></set-header>\n  </outbound>")
    )
    error_message = "Extra XML lands at the end of its section."
  }
}

run "a_user_assigned_identity" {
  command = plan

  variables {
    identity_client_id = "44444444-4444-4444-4444-444444444444"
    principal_id       = "55555555-5555-5555-5555-555555555555"
  }

  assert {
    condition     = strcontains(output.api_policy_xml["llm"], "client-id=\"44444444-4444-4444-4444-444444444444\"")
    error_message = "The policy authenticates with the user-assigned identity."
  }

  assert {
    condition     = azurerm_role_assignment.this["uks/openai-user"].principal_id == "55555555-5555-5555-5555-555555555555"
    error_message = "Its principal gets the grant."
  }
}

run "warns_when_a_priority_pool_has_no_circuit_breaker" {
  command = plan

  variables {
    apis = {
      llm = {
        path            = "openai"
        circuit_breaker = { enabled = false }
        backends = {
          primary = { account = "uks", priority = 1 }
          spill   = { account = "swc", priority = 2 }
        }
      }
    }
  }

  expect_failures = [check.priority_pools_have_circuit_breakers]
}

run "warns_when_semantic_caching_has_no_external_cache" {
  command = plan

  variables {
    apis = {
      llm = {
        path           = "openai"
        semantic_cache = { embeddings_account = "uks", embeddings_deployment = "text-embedding-3-small" }
        backends       = { primary = { account = "uks" } }
      }
    }
  }

  expect_failures = [check.semantic_cache_has_an_external_cache]
}
