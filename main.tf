# -------------------------------------------------------------------------------------------------
# An AI gateway on an existing API Management instance, for Azure OpenAI and Microsoft Foundry
# models: a backend per model account (with a circuit breaker), a load-balanced pool when an API
# has more than one, the API itself, its policy (managed identity to the model, and the opt-in
# token metrics, semantic cache and content safety), its diagnostics, and the role assignments the
# gateway's identity needs. Products and subscriptions stay in the api-management-config module;
# this module renders the per-team token limit policies for it.
#
# azurerm covers everything except three things, which go through azapi: the Pool backend
# (azurerm's backend takes protocol http or soap only), the backends that authenticate with a
# managed identity credential (content safety and embeddings), and the Azure Monitor diagnostic
# with largeLanguageModel settings.
# -------------------------------------------------------------------------------------------------

locals {
  apim = provider::azurerm::parse_resource_id(var.api_management_id)

  apim_name = local.apim.resource_name
  rg_name   = local.apim.resource_group_name

  # Built-in role definitions, by id so no lookup is needed.
  roles = {
    openai-user             = "5e0bd9bd-7b93-4f28-af87-19fc36ad61bd" # Cognitive Services OpenAI User
    cognitive-services-user = "a97b65f3-24c7-4388-baec-2e87135dc908" # Cognitive Services User
  }

  # The account's custom subdomain: given, or the account name, which is what the cognitive-account
  # module sets it to.
  subdomains = {
    for k, a in var.accounts : k => coalesce(a.custom_subdomain_name, provider::azurerm::parse_resource_id(a.id).resource_name)
  }

  # One azurerm backend per model account per API, keyed "api/backend".
  model_backends = merge([
    for api_key, api in var.apis : {
      for backend_key, b in api.backends : "${api_key}/${backend_key}" => {
        api_key  = api_key
        name     = "${api_key}-${backend_key}"
        account  = b.account
        priority = b.priority
        weight   = b.weight
        url = coalesce(b.url, (
          api.compatibility == "azure-ai" ? "https://${local.subdomains[b.account]}.services.ai.azure.com/models" :
          api.compatibility == "openai-v1" ? "https://${local.subdomains[b.account]}.openai.azure.com/openai/v1" :
          "https://${local.subdomains[b.account]}.openai.azure.com/openai"
        ))
        circuit_breaker = api.circuit_breaker
      }
    }
  ]...)

  # APIs with more than one backend get a pool; with one, the policy points at the backend itself.
  pools = { for k, api in var.apis : k => api if length(api.backends) > 1 }

  backend_names = {
    for k, api in var.apis : k => (
      length(api.backends) > 1 ? "${k}-pool" : "${k}-${one(keys(api.backends))}"
    )
  }

  # Backends that authenticate with the instance's managed identity through a backend credential:
  # what llm-content-safety and llm-semantic-cache-lookup call.
  identity_backends = merge(
    {
      for k, api in var.apis : "${k}/content-safety" => {
        api_key     = k
        name        = "${k}-content-safety"
        url         = "https://${local.subdomains[api.content_safety.account]}.cognitiveservices.azure.com"
        description = "Azure AI Content Safety for the ${k} API's llm-content-safety policy."
      } if api.content_safety != null
    },
    {
      for k, api in var.apis : "${k}/embeddings" => {
        api_key     = k
        name        = "${k}-embeddings"
        url         = "https://${local.subdomains[api.semantic_cache.embeddings_account]}.openai.azure.com/openai/deployments/${api.semantic_cache.embeddings_deployment}/embeddings"
        description = "Embeddings deployment for the ${k} API's semantic cache."
      } if api.semantic_cache != null
    },
  )

  # Wildcard operations for APIs that import no definition, keyed "api/method".
  operations = merge([
    for api_key, api in var.apis : {
      for method in api.operations : "${api_key}/${method}" => {
        api_key = api_key
        method  = method
      }
    } if api.import == null
  ]...)

  product_links = merge([
    for api_key, api in var.apis : {
      for product_key, product_id in api.products : "${api_key}/${product_key}" => {
        api_key    = api_key
        product_id = product_id
      }
    }
  ]...)

  # The roles each account needs, one assignment per (account, role) however many APIs use it.
  role_needs = distinct(flatten([
    for api in values(var.apis) : concat(
      [for b in values(api.backends) : { account = b.account, role = api.compatibility == "azure-ai" ? "cognitive-services-user" : "openai-user" }],
      api.semantic_cache != null ? [{ account = api.semantic_cache.embeddings_account, role = "openai-user" }] : [],
      api.content_safety != null ? [{ account = api.content_safety.account, role = "cognitive-services-user" }] : [],
    )
  ]))

  role_assignments = var.role_assignments_enabled ? { for n in local.role_needs : "${n.account}/${n.role}" => n } : {}

  external_cache_named_value = var.external_cache == null ? null : coalesce(var.external_cache.named_value, "ai-gateway-external-cache")

  # Each API's policy, rendered here so it is known at plan and can be read back from an output.
  api_policies = {
    for k, api in var.apis : k => templatefile("${path.module}/templates/api-policy.xml.tftpl", {
      backend_id              = local.backend_names[k]
      client_id               = var.identity_client_id
      subscription_key_header = api.subscription_key_header
      subscription_key_query  = api.subscription_key_query
      retry                   = api.retry
      extra                   = api.extra_policy_xml
      token_metric            = api.token_metric

      content_safety = api.content_safety == null ? null : {
        backend_id             = "${k}-content-safety"
        shield_prompt          = api.content_safety.shield_prompt
        enforce_on_completions = api.content_safety.enforce_on_completions
        output_type            = api.content_safety.output_type
        categories             = api.content_safety.categories
        blocklists             = api.content_safety.blocklists
      }

      semantic_cache = api.semantic_cache == null ? null : {
        backend_id             = "${k}-embeddings"
        score_threshold        = api.semantic_cache.score_threshold
        duration               = api.semantic_cache.duration
        vary_by                = api.semantic_cache.vary_by
        ignore_system_messages = api.semantic_cache.ignore_system_messages
        max_message_count      = api.semantic_cache.max_message_count
      }
    })
  }

  product_policies = {
    for k, t in var.team_quotas : k => templatefile("${path.module}/templates/product-policy.xml.tftpl", {
      counter_key            = t.counter_key
      tokens_per_minute      = t.tokens_per_minute
      token_quota            = t.token_quota
      token_quota_period     = t.token_quota_period
      estimate_prompt_tokens = t.estimate_prompt_tokens
      # The remaining-tokens header reports against tokens_per_minute, so it only goes with one.
      remaining_tokens_header       = t.tokens_per_minute != null ? t.remaining_tokens_header : null
      remaining_quota_tokens_header = t.token_quota != null ? t.remaining_quota_tokens_header : null
      tokens_consumed_header        = t.tokens_consumed_header
    })
  }
}

# --- Backends ------------------------------------------------------------------------------------

resource "azurerm_api_management_backend" "this" {
  for_each = local.model_backends

  resource_group_name = local.rg_name
  api_management_name = local.apim_name

  name        = each.value.name
  title       = each.value.name
  protocol    = "http"
  url         = each.value.url
  description = "Model account ${each.value.account} for the ${each.value.api_key} API."

  tls {
    validate_certificate_chain = true
    validate_certificate_name  = true
  }

  # A 429 from Azure OpenAI can carry a Retry-After of minutes or more; accepting it keeps the
  # backend out of rotation for exactly that long, and a tripped backend is what moves a pool on to
  # its next priority.
  dynamic "circuit_breaker_rule" {
    for_each = each.value.circuit_breaker.enabled ? [each.value.circuit_breaker] : []
    content {
      name                       = "trip-on-throttling"
      trip_duration              = circuit_breaker_rule.value.trip_duration
      accept_retry_after_enabled = circuit_breaker_rule.value.accept_retry_after

      failure_condition {
        count             = circuit_breaker_rule.value.count
        interval_duration = circuit_breaker_rule.value.interval

        dynamic "status_code_range" {
          for_each = circuit_breaker_rule.value.status_code_ranges
          content {
            min = status_code_range.value.min
            max = status_code_range.value.max
          }
        }
      }
    }
  }

  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    update = var.timeouts.update
    delete = var.timeouts.delete
  }
}

resource "azapi_resource" "pool" {
  for_each = local.pools

  type      = "Microsoft.ApiManagement/service/backends@${var.backend_api_version}"
  name      = "${each.key}-pool"
  parent_id = var.api_management_id

  body = {
    properties = {
      type        = "Pool"
      description = "Load-balanced pool of the ${each.key} API's model backends."
      pool = merge(
        {
          services = [
            for backend_key in sort(keys(each.value.backends)) : {
              id       = "${var.api_management_id}/backends/${azurerm_api_management_backend.this["${each.key}/${backend_key}"].name}"
              priority = each.value.backends[backend_key].priority
              weight   = each.value.backends[backend_key].weight
            }
          ]
        },
        each.value.session_affinity == null ? {} : {
          sessionAffinity = {
            sessionId = {
              source = "Cookie"
              name   = each.value.session_affinity.cookie_name
            }
          }
        },
      )
    }
  }

  schema_validation_enabled = var.schema_validation_enabled

  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    update = var.timeouts.update
    delete = var.timeouts.delete
  }

  # A pool names its members by id; it is created after them and deleted before them.
  depends_on = [azurerm_api_management_backend.this]
}

resource "azapi_resource" "identity_backend" {
  for_each = local.identity_backends

  type      = "Microsoft.ApiManagement/service/backends@${var.backend_api_version}"
  name      = each.value.name
  parent_id = var.api_management_id

  body = {
    properties = {
      url         = each.value.url
      protocol    = "http"
      description = each.value.description
      tls = {
        validateCertificateChain = true
        validateCertificateName  = true
      }
      # The managed identity credential Microsoft's llm-content-safety and semantic caching set-up
      # asks for. It is not in the published backend schema at any api-version (azapi 2.14 refuses
      # it), so this resource is never schema-validated.
      credentials = {
        managedIdentity = {
          resource = "https://cognitiveservices.azure.com"
        }
      }
    }
  }

  schema_validation_enabled = false

  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    update = var.timeouts.update
    delete = var.timeouts.delete
  }
}

# --- External cache (semantic caching) -----------------------------------------------------------

resource "azurerm_api_management_named_value" "external_cache" {
  # Keyed on whether named_value is set rather than on key_vault_secret_id, so a secret id known
  # only after apply still plans.
  for_each = var.external_cache != null && try(var.external_cache.named_value, null) == null ? { (local.external_cache_named_value) = var.external_cache } : {}

  resource_group_name = local.rg_name
  api_management_name = local.apim_name

  name         = each.key
  display_name = each.key
  secret       = true
  tags         = ["ai-gateway", "external-cache"]

  value_from_key_vault {
    secret_id          = each.value.key_vault_secret_id
    identity_client_id = each.value.identity_client_id
  }

  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    update = var.timeouts.update
    delete = var.timeouts.delete
  }
}

resource "azurerm_api_management_redis_cache" "this" {
  for_each = var.external_cache != null ? { (var.external_cache.cache_location) = var.external_cache } : {}

  api_management_id = var.api_management_id

  # The cache's id is its location: default, or a region.
  name           = each.key
  cache_location = each.value.cache_location
  description    = each.value.description
  redis_cache_id = each.value.redis_cache_id

  # A named value reference, so the access key stays in Key Vault (or in a secret named value).
  connection_string = "{{${local.external_cache_named_value}}}"

  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    update = var.timeouts.update
    delete = var.timeouts.delete
  }

  depends_on = [azurerm_api_management_named_value.external_cache]
}

# --- APIs ----------------------------------------------------------------------------------------

resource "azurerm_api_management_api" "this" {
  for_each = var.apis

  resource_group_name = local.rg_name
  api_management_name = local.apim_name

  name                  = each.key
  revision              = "1"
  display_name          = coalesce(each.value.display_name, each.key)
  description           = each.value.description
  path                  = each.value.path
  protocols             = ["https"]
  api_type              = "http"
  subscription_required = each.value.subscription_required

  subscription_key_parameter_names {
    header = each.value.subscription_key_header
    query  = each.value.subscription_key_query
  }

  dynamic "import" {
    for_each = each.value.import != null ? [each.value.import] : []
    content {
      content_format = import.value.content_format
      content_value  = import.value.content_value
    }
  }

  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    update = var.timeouts.update
    delete = var.timeouts.delete
  }
}

# Wildcard operations (/*), one per method, so any model route passes through without a spec.
resource "azurerm_api_management_api_operation" "this" {
  for_each = local.operations

  resource_group_name = local.rg_name
  api_management_name = local.apim_name
  api_name            = azurerm_api_management_api.this[each.value.api_key].name

  operation_id = "${lower(each.value.method)}-all"
  display_name = "${each.value.method} /*"
  method       = each.value.method
  url_template = "/*"
  description  = "Passes every ${each.value.method} request through to the model backend."

  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    update = var.timeouts.update
    delete = var.timeouts.delete
  }
}

resource "azurerm_api_management_api_policy" "this" {
  for_each = var.apis

  resource_group_name = local.rg_name
  api_management_name = local.apim_name
  api_name            = azurerm_api_management_api.this[each.key].name

  xml_content = local.api_policies[each.key]

  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    update = var.timeouts.update
    delete = var.timeouts.delete
  }

  # API Management checks every backend a policy names when the policy is saved, and refuses to
  # delete a backend a policy still names: the policy goes in after the backends and comes out
  # before them. The external cache must be in place before semantic caching is switched on.
  depends_on = [
    azurerm_api_management_backend.this,
    azapi_resource.pool,
    azapi_resource.identity_backend,
    azurerm_api_management_redis_cache.this,
  ]
}

resource "azurerm_api_management_product_api" "this" {
  for_each = local.product_links

  resource_group_name = local.rg_name
  api_management_name = local.apim_name

  api_name   = azurerm_api_management_api.this[each.value.api_key].name
  product_id = provider::azurerm::parse_resource_id(each.value.product_id).resource_name

  # A product link has no update; it is replaced.
  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    delete = var.timeouts.delete
  }
}

# --- Diagnostics ---------------------------------------------------------------------------------

# Token metrics: llm-emit-token-metric only reaches Application Insights through an applicationinsights
# diagnostic on the API with custom metrics on.
resource "azurerm_api_management_api_diagnostic" "this" {
  for_each = { for k, api in var.apis : k => api.token_metric if api.token_metric != null }

  resource_group_name = local.rg_name
  api_management_name = local.apim_name
  api_name            = azurerm_api_management_api.this[each.key].name

  identifier               = "applicationinsights"
  api_management_logger_id = var.application_insights_logger_id
  metrics_enabled          = true

  sampling_percentage       = each.value.sampling_percentage
  always_log_errors         = true
  log_client_ip             = false
  verbosity                 = "error"
  http_correlation_protocol = "W3C"
  operation_name_format     = "Name"

  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    update = var.timeouts.update
    delete = var.timeouts.delete
  }
}

# Token usage, and optionally prompts and completions, to the instance's built-in Azure Monitor
# logger, which lands them in ApiManagementGatewayLlmLog through the instance's diagnostic setting.
resource "azapi_resource" "llm_diagnostic" {
  for_each = { for k, api in var.apis : k => api.llm_logging if api.llm_logging != null }

  type      = "Microsoft.ApiManagement/service/apis/diagnostics@${var.diagnostic_api_version}"
  name      = "azuremonitor"
  parent_id = "${var.api_management_id}/apis/${azurerm_api_management_api.this[each.key].name}"

  body = {
    properties = {
      loggerId    = "${var.api_management_id}/loggers/azuremonitor"
      alwaysLog   = "allErrors"
      logClientIp = false
      verbosity   = "error"
      sampling = {
        samplingType = "fixed"
        percentage   = each.value.sampling_percentage
      }
      largeLanguageModel = merge(
        { logs = "enabled" },
        each.value.prompts ? { requests = { messages = "all", maxSizeInBytes = each.value.max_message_bytes } } : {},
        each.value.completions ? { responses = { messages = "all", maxSizeInBytes = each.value.max_message_bytes } } : {},
      )
    }
  }

  schema_validation_enabled = var.schema_validation_enabled

  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    update = var.timeouts.update
    delete = var.timeouts.delete
  }
}

# --- Role assignments ----------------------------------------------------------------------------

resource "azurerm_role_assignment" "this" {
  for_each = local.role_assignments

  scope              = var.accounts[each.value.account].id
  role_definition_id = "/providers/Microsoft.Authorization/roleDefinitions/${local.roles[each.value.role]}"
  principal_id       = var.principal_id
  principal_type     = "ServicePrincipal"
  description        = "API Management AI gateway ${local.apim_name}: calls the models on this account with its managed identity."

  # The identity is a managed identity, which can lag in Entra replication just after it is created.
  skip_service_principal_aad_check = true

  timeouts {
    create = var.timeouts.create
    read   = var.timeouts.read
    update = var.timeouts.update
    delete = var.timeouts.delete
  }
}
