# Plan-time tests with mocked azurerm and azapi providers: no cloud, no credentials, nothing deployed.
#   terraform init -backend=false && terraform test
#
# This file pins the pass-ids interface and the defaults: one model backend with a circuit breaker
# and no pool, wildcard operations, a policy that authenticates with the managed identity and strips
# the subscription key, every billed extra off, and the role assignment. azapi's embedded schema
# validation runs even with a mocked provider.

mock_provider "azurerm" {}

mock_provider "azapi" {}

variables {
  api_management_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ApiManagement/service/apim-ldo-uks-tst-001"
  principal_id      = "11111111-1111-1111-1111-111111111111"

  accounts = {
    uks = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.CognitiveServices/accounts/ais-ldo-uks-tst-001" }
  }

  apis = {
    llm = {
      path     = "openai"
      backends = { primary = { account = "uks" } }
    }
  }
}

run "follows_the_pass_ids_standard" {
  command = plan

  assert {
    condition = (
      azurerm_api_management_api.this["llm"].api_management_name == "apim-ldo-uks-tst-001" &&
      azurerm_api_management_api.this["llm"].resource_group_name == "rg-ldo-uks-tst-001" &&
      azurerm_api_management_backend.this["llm/primary"].api_management_name == "apim-ldo-uks-tst-001"
    )
    error_message = "The instance name and resource group are parsed from api_management_id."
  }

  assert {
    condition     = azurerm_role_assignment.this["uks/openai-user"].scope == var.accounts["uks"].id
    error_message = "The role assignment is scoped to the account passed by id."
  }
}

run "the_api_defaults_hold" {
  command = plan

  assert {
    condition = (
      azurerm_api_management_api.this["llm"].path == "openai" &&
      azurerm_api_management_api.this["llm"].display_name == "llm" &&
      tolist(azurerm_api_management_api.this["llm"].protocols) == tolist(["https"]) &&
      azurerm_api_management_api.this["llm"].subscription_required == true
    )
    error_message = "An API defaults to its key as display name, https only, and subscription required."
  }

  assert {
    condition = (
      azurerm_api_management_api.this["llm"].subscription_key_parameter_names[0].header == "api-key" &&
      azurerm_api_management_api.this["llm"].subscription_key_parameter_names[0].query == "subscription-key"
    )
    error_message = "The subscription key header defaults to api-key, what the Azure OpenAI SDKs send."
  }

  assert {
    condition = (
      length(azurerm_api_management_api_operation.this) == 2 &&
      azurerm_api_management_api_operation.this["llm/GET"].url_template == "/*" &&
      azurerm_api_management_api_operation.this["llm/POST"].operation_id == "post-all" &&
      azurerm_api_management_api_operation.this["llm/POST"].method == "POST"
    )
    error_message = "Without import, the API gets GET and POST wildcard operations."
  }

  assert {
    condition     = length(azurerm_api_management_api.this["llm"].import) == 0
    error_message = "No definition is imported by default."
  }
}

run "one_backend_needs_no_pool" {
  command = plan

  assert {
    condition     = length(azapi_resource.pool) == 0 && output.pool_ids == {}
    error_message = "An API with one backend gets no pool."
  }

  assert {
    condition = (
      azurerm_api_management_backend.this["llm/primary"].name == "llm-primary" &&
      azurerm_api_management_backend.this["llm/primary"].url == "https://ais-ldo-uks-tst-001.openai.azure.com/openai" &&
      azurerm_api_management_backend.this["llm/primary"].protocol == "http"
    )
    error_message = "The model backend is named api-backend and its URL is the account's Azure OpenAI endpoint, from the account name."
  }

  assert {
    condition     = output.backend_names["llm"] == "llm-primary"
    error_message = "The policy routes to the single backend."
  }

  assert {
    condition     = strcontains(output.api_policy_xml["llm"], "<set-backend-service backend-id=\"llm-primary\" />")
    error_message = "The policy sets the single backend."
  }

  assert {
    condition = (
      azurerm_api_management_backend.this["llm/primary"].tls[0].validate_certificate_chain == true &&
      azurerm_api_management_backend.this["llm/primary"].tls[0].validate_certificate_name == true
    )
    error_message = "Backend TLS validation is on."
  }
}

run "a_circuit_breaker_is_on_by_default" {
  command = plan

  assert {
    condition = (
      azurerm_api_management_backend.this["llm/primary"].circuit_breaker_rule[0].trip_duration == "PT1M" &&
      azurerm_api_management_backend.this["llm/primary"].circuit_breaker_rule[0].accept_retry_after_enabled == true &&
      azurerm_api_management_backend.this["llm/primary"].circuit_breaker_rule[0].failure_condition[0].count == 1 &&
      azurerm_api_management_backend.this["llm/primary"].circuit_breaker_rule[0].failure_condition[0].interval_duration == "PT1M" &&
      azurerm_api_management_backend.this["llm/primary"].circuit_breaker_rule[0].failure_condition[0].status_code_range[0].min == 429 &&
      azurerm_api_management_backend.this["llm/primary"].circuit_breaker_rule[0].failure_condition[0].status_code_range[0].max == 429
    )
    error_message = "Every model backend trips on one 429 a minute for a minute, or the backend's Retry-After."
  }
}

run "the_policy_authenticates_with_the_managed_identity" {
  command = plan

  assert {
    condition     = strcontains(output.api_policy_xml["llm"], "<authentication-managed-identity resource=\"https://cognitiveservices.azure.com\" output-token-variable-name=\"ai-gateway-token\" ignore-error=\"false\" />")
    error_message = "The policy gets a token for Cognitive Services with the system-assigned identity (no client-id)."
  }

  assert {
    condition     = strcontains(output.api_policy_xml["llm"], "<value>@(\"Bearer \" + (string)context.Variables[\"ai-gateway-token\"])</value>")
    error_message = "The token is sent as a bearer Authorization header."
  }

  assert {
    condition = (
      strcontains(output.api_policy_xml["llm"], "<set-header name=\"api-key\" exists-action=\"delete\" />") &&
      strcontains(output.api_policy_xml["llm"], "<set-query-parameter name=\"subscription-key\" exists-action=\"delete\" />")
    )
    error_message = "The subscription key is removed before the request reaches the model."
  }

  assert {
    condition     = azurerm_api_management_api_policy.this["llm"].xml_content == output.api_policy_xml["llm"]
    error_message = "The rendered policy is the one applied."
  }
}

run "every_billed_extra_is_off_by_default" {
  command = plan

  assert {
    condition = (
      !strcontains(output.api_policy_xml["llm"], "llm-emit-token-metric") &&
      !strcontains(output.api_policy_xml["llm"], "llm-semantic-cache") &&
      !strcontains(output.api_policy_xml["llm"], "llm-content-safety") &&
      !strcontains(output.api_policy_xml["llm"], "<retry")
    )
    error_message = "No token metric, semantic cache, content safety or retry unless asked for."
  }

  assert {
    condition = (
      length(azurerm_api_management_api_diagnostic.this) == 0 &&
      length(azapi_resource.llm_diagnostic) == 0 &&
      length(azapi_resource.identity_backend) == 0 &&
      length(azurerm_api_management_redis_cache.this) == 0 &&
      length(azurerm_api_management_named_value.external_cache) == 0
    )
    error_message = "No diagnostics, auxiliary backends or external cache are created by default."
  }

  assert {
    condition     = output.product_policy_xml == {} && output.external_cache_id == null
    error_message = "No product policies or cache by default."
  }

  assert {
    condition     = strcontains(output.api_policy_xml["llm"], "<backend>\n    <base />\n  </backend>")
    error_message = "Without retry the backend section inherits the forward-request."
  }
}

run "the_gateway_identity_is_granted_on_the_account" {
  command = plan

  assert {
    condition = (
      length(azurerm_role_assignment.this) == 1 &&
      azurerm_role_assignment.this["uks/openai-user"].role_definition_id == "/providers/Microsoft.Authorization/roleDefinitions/5e0bd9bd-7b93-4f28-af87-19fc36ad61bd" &&
      azurerm_role_assignment.this["uks/openai-user"].principal_type == "ServicePrincipal" &&
      azurerm_role_assignment.this["uks/openai-user"].skip_service_principal_aad_check == true
    )
    error_message = "The gateway gets Cognitive Services OpenAI User on the account, as a service principal."
  }

  assert {
    condition     = azurerm_role_assignment.this["uks/openai-user"].principal_id == var.principal_id
    error_message = "The role goes to the principal passed in."
  }
}

run "role_assignments_can_be_left_to_the_caller" {
  command = plan

  variables {
    role_assignments_enabled = false
    principal_id             = null
  }

  assert {
    condition     = length(azurerm_role_assignment.this) == 0 && output.role_assignment_ids == {}
    error_message = "role_assignments_enabled = false creates no grants and needs no principal."
  }
}

run "timeouts_reach_every_resource" {
  command = plan

  variables {
    timeouts = { create = "45m", delete = "30m" }
  }

  assert {
    condition = (
      azurerm_api_management_api.this["llm"].timeouts.create == "45m" &&
      azurerm_api_management_backend.this["llm/primary"].timeouts.delete == "30m" &&
      azurerm_role_assignment.this["uks/openai-user"].timeouts.create == "45m" &&
      azurerm_api_management_api.this["llm"].timeouts.read == null
    )
    error_message = "Set timeouts reach the resources; unset ones stay null for the provider default."
  }
}
