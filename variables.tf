variable "accounts" {
  description = <<DESC
The Azure OpenAI and Microsoft Foundry (Cognitive Services) accounts the gateway sends traffic to,
keyed by a name of your choosing. APIs, embeddings and content safety refer to an account by this
key, so one account used in several places gets one role assignment per role.

- id: the account's resource id (pass the cognitive-account module's ids output).
- custom_subdomain_name: the account's custom subdomain, which forms its endpoints
  (https://<subdomain>.openai.azure.com, .services.ai.azure.com, .cognitiveservices.azure.com).
  Defaults to the account name in id, which is what the cognitive-account module sets.
DESC
  type = map(object({
    id                    = string
    custom_subdomain_name = optional(string)
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for a in values(var.accounts) :
      can(regex("^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.CognitiveServices/accounts/[^/]+$", a.id))
    ])
    error_message = "Each accounts[*].id must be a Cognitive Services account id: /subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.CognitiveServices/accounts/<name>."
  }

  validation {
    condition = alltrue([
      for a in values(var.accounts) : a.custom_subdomain_name == null || can(regex("^[a-z0-9][a-z0-9-]{0,62}[a-z0-9]$", coalesce(a.custom_subdomain_name, "x")))
    ])
    error_message = "custom_subdomain_name must be 2 to 64 lower-case letters, digits and hyphens, starting and ending with a letter or digit."
  }
}

variable "api_management_id" {
  description = "Resource id of the API Management instance to turn into an AI gateway. The instance name and resource group are parsed from it (pass the api-management module's ids output)."
  type        = string

  validation {
    condition     = can(regex("^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.ApiManagement/service/[^/]+$", var.api_management_id))
    error_message = "api_management_id must be an API Management instance id: /subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.ApiManagement/service/<name>."
  }
}

variable "apis" {
  description = <<DESC
Language model APIs to create on the instance, keyed by API name (1 to 40 letters, digits and
hyphens; backend names are built from it).

- path: the URL suffix under the gateway, for example openai.
- compatibility: how clients call the API, and so the backend URL each account gets.
  azure-openai (default): /deployments/<deployment>/chat/completions, backend
  https://<subdomain>.openai.azure.com/openai. azure-ai: the Azure AI Model Inference API with the
  model in the body, backend https://<subdomain>.services.ai.azure.com/models. openai-v1: the Azure
  OpenAI v1 API, backend https://<subdomain>.openai.azure.com/openai/v1.
- display_name (default the key), description, subscription_required (default true).
- subscription_key_header (default api-key, what the Azure OpenAI SDKs send) and
  subscription_key_query (default subscription-key). The gateway deletes both before calling the
  model, so the subscription key never reaches the backend.
- operations: HTTP methods to accept on a /* wildcard operation (default GET and POST), so new
  model routes work without a spec. Or set import to an OpenAPI document (content_format and
  content_value, for example the Azure OpenAI inference spec read with file()) and the operations
  come from it instead.
- backends: the model accounts, keyed by a name of your choosing (1 to 30 letters, digits and
  hyphens). account is a key in var.accounts. With more than one, the module puts them in a
  load-balanced pool: priority (0 to 100, lower is tried first) and weight (0 to 100, the share
  within a priority). url overrides the derived backend URL.
- circuit_breaker: set on every model backend (default: trip after 1 failure with status 429 in
  PT1M, for PT1M or the backend's Retry-After). A tripped backend is what moves a pool to the next
  priority. enabled = false turns it off, which the Consumption tier needs (it has no circuit
  breakers).
- session_affinity: pool only; keeps a client's session on one backend with a cookie (default
  name SessionId). Needs backend_api_version 2024-10-01-preview or later.
- retry: retry the request on another backend when the model answers with one of status_codes
  (default 429), up to count times (default 2) after interval seconds (default 0). Off by default.
- token_metric: emit token counts to Application Insights with llm-emit-token-metric (namespace,
  default llm; dimensions from API ID, Operation ID, Product ID, User ID, Subscription ID,
  Location, Gateway ID, Backend ID, default API ID and Subscription ID; custom_dimensions maps a
  name to a policy expression; at most 5 in all). Needs application_insights_logger_id. The
  module sets metrics on the API's applicationinsights diagnostic, with sampling_percentage
  (default 100) of request telemetry. Off by default (billed, see the README).
- llm_logging: send token usage and model names to the instance's Azure Monitor logger
  (ApiManagementGatewayLlmLog), and with prompts and completions set, the messages too, each up
  to max_message_bytes (default 32768, at most 262144). Needs a diagnostic setting on the
  instance with the GatewayLlmLogs category (the diagnostic-settings module). Off by default
  (billed, see the README).
- semantic_cache: answer similar prompts from an external Redis cache (llm-semantic-cache-lookup
  and -store). embeddings_account (a key in var.accounts) and embeddings_deployment name the
  embeddings model; score_threshold (default 0.05, 0 to 1, lower means closer), duration
  (seconds, default 60), vary_by (policy expressions that partition the cache, default the
  subscription), ignore_system_messages (default true), max_message_count. Needs
  external_cache, or an external cache set up elsewhere. Off by default (billed, see the README).
- content_safety: check prompts with Azure AI Content Safety (llm-content-safety). account is a
  key in var.accounts (a ContentSafety or AIServices account); shield_prompt (default true),
  enforce_on_completions (default false), output_type (FourSeverityLevels or
  EightSeverityLevels), categories (Hate, SelfHarm, Sexual, Violence to a threshold of 0 to 7;
  default 4 each), blocklists. Off by default (billed, see the README).
- extra_policy_xml: policy XML inserted into the inbound, outbound and on-error sections after the
  module's own policies.
- products: products to add the API to, keyed by a name of your choosing, valued by the product's
  resource id (pass the api-management-config module's product_ids output).
DESC
  type = map(object({
    path                    = string
    compatibility           = optional(string, "azure-openai")
    display_name            = optional(string)
    description             = optional(string)
    subscription_required   = optional(bool, true)
    subscription_key_header = optional(string, "api-key")
    subscription_key_query  = optional(string, "subscription-key")
    operations              = optional(list(string), ["GET", "POST"])

    import = optional(object({
      content_format = string
      content_value  = string
    }))

    backends = map(object({
      account  = string
      priority = optional(number, 1)
      weight   = optional(number, 1)
      url      = optional(string)
    }))

    circuit_breaker = optional(object({
      enabled            = optional(bool, true)
      count              = optional(number, 1)
      interval           = optional(string, "PT1M")
      trip_duration      = optional(string, "PT1M")
      accept_retry_after = optional(bool, true)
      status_code_ranges = optional(list(object({
        min = number
        max = number
      })), [{ min = 429, max = 429 }])
    }), {})

    session_affinity = optional(object({
      cookie_name = optional(string, "SessionId")
    }))

    retry = optional(object({
      count        = optional(number, 2)
      interval     = optional(number, 0)
      status_codes = optional(list(number), [429])
    }))

    token_metric = optional(object({
      namespace           = optional(string, "llm")
      dimensions          = optional(list(string), ["API ID", "Subscription ID"])
      custom_dimensions   = optional(map(string), {})
      sampling_percentage = optional(number, 100)
    }))

    llm_logging = optional(object({
      prompts             = optional(bool, false)
      completions         = optional(bool, false)
      max_message_bytes   = optional(number, 32768)
      sampling_percentage = optional(number, 100)
    }))

    semantic_cache = optional(object({
      embeddings_account     = string
      embeddings_deployment  = string
      score_threshold        = optional(number, 0.05)
      duration               = optional(number, 60)
      vary_by                = optional(list(string), ["@(context.Subscription.Id)"])
      ignore_system_messages = optional(bool, true)
      max_message_count      = optional(number)
    }))

    content_safety = optional(object({
      account                = string
      shield_prompt          = optional(bool, true)
      enforce_on_completions = optional(bool, false)
      output_type            = optional(string, "FourSeverityLevels")
      categories             = optional(map(number), { Hate = 4, SelfHarm = 4, Sexual = 4, Violence = 4 })
      blocklists             = optional(list(string), [])
    }))

    extra_policy_xml = optional(object({
      inbound  = optional(string, "")
      outbound = optional(string, "")
      on_error = optional(string, "")
    }), {})

    products = optional(map(string), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for k in keys(var.apis) : can(regex("^[A-Za-z0-9][A-Za-z0-9-]{0,39}$", k))])
    error_message = "Each API key must be 1 to 40 letters, digits and hyphens, starting with a letter or digit (backend names are built from it, and API Management allows 80 characters)."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : can(regex("^[A-Za-z0-9][A-Za-z0-9/_.-]*[A-Za-z0-9]$|^[A-Za-z0-9]$", a.path))])
    error_message = "Each API path must be letters, digits, /, _, . and -, without a leading or trailing slash, for example openai."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : contains(["azure-openai", "azure-ai", "openai-v1"], a.compatibility)])
    error_message = "compatibility must be azure-openai, azure-ai or openai-v1."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : length(a.backends) > 0])
    error_message = "Each API needs at least one backend."
  }

  validation {
    condition     = alltrue(flatten([for a in values(var.apis) : [for k in keys(a.backends) : can(regex("^[A-Za-z0-9][A-Za-z0-9-]{0,29}$", k))]]))
    error_message = "Each backend key must be 1 to 30 letters, digits and hyphens, starting with a letter or digit."
  }

  validation {
    condition     = alltrue(flatten([for a in values(var.apis) : [for b in values(a.backends) : contains(keys(var.accounts), b.account)]]))
    error_message = "Each backend's account must be a key in var.accounts."
  }

  validation {
    condition = alltrue(flatten([
      for a in values(var.apis) : [
        for b in values(a.backends) : b.priority >= 0 && b.priority <= 100 && b.weight >= 0 && b.weight <= 100 && floor(b.priority) == b.priority && floor(b.weight) == b.weight
      ]
    ]))
    error_message = "A backend's priority and weight must be whole numbers from 0 to 100."
  }

  validation {
    condition = alltrue([
      for a in values(var.apis) : a.import != null || (
        length(a.operations) > 0 &&
        length(distinct(a.operations)) == length(a.operations) &&
        alltrue([for m in a.operations : contains(["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"], m)])
      )
    ])
    error_message = "Without import, operations must list distinct HTTP methods in upper case (GET, POST, PUT, PATCH, DELETE, HEAD, OPTIONS)."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : a.import == null || contains(["openapi", "openapi+json", "openapi-link", "openapi+json-link", "swagger-json", "swagger-link-json"], try(a.import.content_format, ""))])
    error_message = "import.content_format must be an OpenAPI or Swagger format: openapi, openapi+json, openapi-link, openapi+json-link, swagger-json or swagger-link-json."
  }

  validation {
    condition = alltrue([
      for a in values(var.apis) : !a.circuit_breaker.enabled || (
        can(regex("^P(T[0-9]+[HMS]|[0-9]+D)", try(a.circuit_breaker.interval, ""))) &&
        can(regex("^P(T[0-9]+[HMS]|[0-9]+D)", try(a.circuit_breaker.trip_duration, ""))) &&
        try(a.circuit_breaker.count, 0) >= 1 &&
        length(try(a.circuit_breaker.status_code_ranges, [])) > 0 &&
        alltrue([for r in try(a.circuit_breaker.status_code_ranges, []) : r.min >= 100 && r.max <= 599 && r.min <= r.max])
      )
    ])
    error_message = "circuit_breaker needs ISO 8601 interval and trip_duration (for example PT1M), a count of at least 1, and status_code_ranges within 100 to 599 with min no greater than max."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : a.session_affinity == null || tonumber(replace(substr(var.backend_api_version, 0, 10), "-", "")) >= 20241001])
    error_message = "session_affinity needs backend_api_version 2024-10-01-preview or later; earlier versions have no sessionAffinity on a pool."
  }

  validation {
    condition = alltrue([
      for a in values(var.apis) : a.retry == null || (
        try(a.retry.count, 0) >= 1 && try(a.retry.count, 0) <= 10 && try(a.retry.interval, -1) >= 0 &&
        length(try(a.retry.status_codes, [])) > 0 &&
        alltrue([for c in try(a.retry.status_codes, []) : c >= 400 && c <= 599 && floor(c) == c])
      )
    ])
    error_message = "retry needs a count from 1 to 10, an interval of 0 or more seconds, and status_codes between 400 and 599."
  }

  validation {
    condition = alltrue([
      for a in values(var.apis) : a.token_metric == null || alltrue([
        for d in try(a.token_metric.dimensions, []) : contains(["API ID", "Operation ID", "Product ID", "User ID", "Subscription ID", "Location", "Gateway ID", "Backend ID"], d)
      ])
    ])
    error_message = "token_metric.dimensions must be default dimension names: API ID, Operation ID, Product ID, User ID, Subscription ID, Location, Gateway ID or Backend ID. Put anything else in custom_dimensions with a policy expression."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : a.token_metric == null || length(try(a.token_metric.dimensions, [])) + length(try(a.token_metric.custom_dimensions, {})) <= 5])
    error_message = "token_metric takes at most 5 dimensions in all, the most llm-emit-token-metric allows."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : a.token_metric == null || can(regex("^[A-Za-z0-9][A-Za-z0-9 ._-]*$", try(a.token_metric.namespace, "")))])
    error_message = "token_metric.namespace must be letters, digits, spaces, dots, underscores and hyphens."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : a.token_metric == null || (try(a.token_metric.sampling_percentage, -1) >= 0 && try(a.token_metric.sampling_percentage, 101) <= 100)])
    error_message = "token_metric.sampling_percentage must be from 0 to 100."
  }

  validation {
    condition = alltrue([
      for a in values(var.apis) : a.llm_logging == null || (
        try(a.llm_logging.max_message_bytes, 0) >= 1 && try(a.llm_logging.max_message_bytes, 0) <= 262144 &&
        try(a.llm_logging.sampling_percentage, -1) >= 0 && try(a.llm_logging.sampling_percentage, 101) <= 100
      )
    ])
    error_message = "llm_logging.max_message_bytes must be from 1 to 262144, and sampling_percentage from 0 to 100."
  }

  validation {
    condition = alltrue([
      for a in values(var.apis) : a.semantic_cache == null || (
        contains(keys(var.accounts), try(a.semantic_cache.embeddings_account, "")) &&
        try(a.semantic_cache.score_threshold, -1) >= 0 && try(a.semantic_cache.score_threshold, 2) <= 1 &&
        try(a.semantic_cache.duration, 0) >= 1 &&
        (try(a.semantic_cache.max_message_count, null) == null ? true : try(a.semantic_cache.max_message_count, 0) >= 1)
      )
    ])
    error_message = "semantic_cache needs embeddings_account to be a key in var.accounts, a score_threshold from 0 to 1, a duration of at least 1 second, and max_message_count unset or at least 1."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : a.semantic_cache == null || can(regex("^[A-Za-z0-9][A-Za-z0-9._-]*$", try(a.semantic_cache.embeddings_deployment, "")))])
    error_message = "semantic_cache.embeddings_deployment must be a deployment name: letters, digits, dots, underscores and hyphens."
  }

  validation {
    condition = alltrue([
      for a in values(var.apis) : a.content_safety == null || (
        contains(keys(var.accounts), try(a.content_safety.account, "")) &&
        contains(["FourSeverityLevels", "EightSeverityLevels"], try(a.content_safety.output_type, "")) &&
        alltrue([for name, threshold in try(a.content_safety.categories, {}) : contains(["Hate", "SelfHarm", "Sexual", "Violence"], name) && threshold >= 0 && threshold <= 7 && floor(threshold) == threshold])
      )
    ])
    error_message = "content_safety needs account to be a key in var.accounts, output_type FourSeverityLevels or EightSeverityLevels, and categories from Hate, SelfHarm, Sexual and Violence with whole-number thresholds from 0 to 7."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : (a.semantic_cache == null && a.content_safety == null) || var.identity_client_id == null])
    error_message = "semantic_cache and content_safety call their backends with the instance's system-assigned identity, so they cannot be used with identity_client_id (a user-assigned identity)."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : a.token_metric == null || var.application_insights_logger_id != null])
    error_message = "token_metric needs application_insights_logger_id: the metrics go through the API's Application Insights diagnostic."
  }

  validation {
    condition     = alltrue([for a in values(var.apis) : can(regex("^[A-Za-z0-9-]+$", a.subscription_key_header)) && can(regex("^[A-Za-z0-9_-]+$", a.subscription_key_query))])
    error_message = "subscription_key_header and subscription_key_query must be header and query parameter names: letters, digits, hyphens (and underscores in the query name)."
  }
}

variable "application_insights_logger_id" {
  description = "Resource id of an Application Insights logger on the instance (the api-management-config module's logger_ids output). Required when any API sets token_metric; the module points the API's applicationinsights diagnostic at it with custom metrics on."
  type        = string
  default     = null

  validation {
    condition     = var.application_insights_logger_id == null || can(regex("/providers/Microsoft\\.ApiManagement/service/[^/]+/loggers/[^/]+$", coalesce(var.application_insights_logger_id, "x")))
    error_message = "application_insights_logger_id must be an API Management logger id ending /providers/Microsoft.ApiManagement/service/<name>/loggers/<logger>."
  }
}

variable "backend_api_version" {
  description = "api-version for Microsoft.ApiManagement/service/backends, used for the load-balanced pool and for the content safety and embeddings backends. Defaults to 2024-05-01, the newest generally available version with pools; session_affinity needs 2024-10-01-preview or later. Bump it here from the root module when Microsoft publishes another."
  type        = string
  default     = "2024-05-01"

  validation {
    condition     = can(regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}(-preview)?$", var.backend_api_version))
    error_message = "backend_api_version must be an Azure api-version such as 2024-05-01."
  }
}

variable "diagnostic_api_version" {
  description = "api-version for Microsoft.ApiManagement/service/apis/diagnostics, used for the Azure Monitor diagnostic that carries llm_logging. Defaults to 2024-06-01-preview, the first with largeLanguageModel settings (2024-05-01 refuses them; no generally available version has them yet). Bump it here from the root module when Microsoft publishes another."
  type        = string
  default     = "2024-06-01-preview"

  validation {
    condition     = can(regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}(-preview)?$", var.diagnostic_api_version))
    error_message = "diagnostic_api_version must be an Azure api-version such as 2024-06-01-preview."
  }
}

variable "external_cache" {
  description = <<DESC
An external Redis-compatible cache for the instance, which semantic_cache needs: Azure Managed
Redis with the RediSearch module (enabled when the cache is created, with access keys on, since
API Management connects with a connection string). Null (the default) creates nothing.

The connection string holds the cache's access key, so it never passes through Terraform: give
key_vault_secret_id (a Key Vault secret holding the connection string, in the form
<host>:10000,password=<key>,ssl=True,abortConnect=False) and the module creates a secret named
value that reads it, using the instance's identity (identity_client_id for a user-assigned one),
which needs Key Vault Secrets User on the vault. Or give named_value, the name of a secret named
value that already holds it. Set exactly one.

- cache_location: the gateway location that uses the cache: default (every location, the
  default) or an Azure region.
- redis_cache_id: the cache's resource id, shown in the portal. Optional.
- description: optional.
DESC
  type = object({
    key_vault_secret_id = optional(string)
    identity_client_id  = optional(string)
    named_value         = optional(string)
    cache_location      = optional(string, "default")
    redis_cache_id      = optional(string)
    description         = optional(string)
  })
  default = null

  validation {
    condition     = var.external_cache == null || (try(var.external_cache.key_vault_secret_id, null) == null) != (try(var.external_cache.named_value, null) == null)
    error_message = "external_cache sets exactly one of key_vault_secret_id or named_value."
  }

  validation {
    condition     = var.external_cache == null || try(var.external_cache.key_vault_secret_id, null) == null || can(regex("^https://[^/]+/secrets/[^/]+(/[^/]*)?$", try(var.external_cache.key_vault_secret_id, "")))
    error_message = "external_cache.key_vault_secret_id must be a Key Vault secret id such as https://<vault>.vault.azure.net/secrets/<name>."
  }

  validation {
    condition     = var.external_cache == null || can(regex("^[a-z0-9]+$", try(var.external_cache.cache_location, "")))
    error_message = "external_cache.cache_location must be default or an Azure region name such as uksouth."
  }
}

variable "identity_client_id" {
  description = "Client id of a user-assigned identity on the instance for the authentication-managed-identity policy to use. Null (the default) uses the instance's system-assigned identity. With a user-assigned identity, set principal_id to its principal id; semantic_cache and content_safety cannot be used, as they always call with the system-assigned identity."
  type        = string
  default     = null

  validation {
    condition     = var.identity_client_id == null || can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", coalesce(var.identity_client_id, "x")))
    error_message = "identity_client_id must be a client id (a GUID)."
  }
}

variable "principal_id" {
  description = "Principal (object) id of the identity the gateway calls the accounts with, which receives the role assignments: the instance's system-assigned identity (pass the api-management module's identity_principal_ids output), or with identity_client_id, the user-assigned identity's principal id. Required while role_assignments_enabled is true."
  type        = string
  default     = null

  validation {
    condition     = var.principal_id != null || !var.role_assignments_enabled
    error_message = "Set principal_id to the gateway identity's principal id (the api-management module's identity_principal_ids output), or turn role_assignments_enabled off and grant the roles elsewhere."
  }

  validation {
    condition     = var.principal_id == null || can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", coalesce(var.principal_id, "x")))
    error_message = "principal_id must be an object id (a GUID)."
  }
}

variable "role_assignments_enabled" {
  description = "Grant principal_id what the gateway needs on each account: Cognitive Services OpenAI User for azure-openai and openai-v1 APIs and for embeddings, Cognitive Services User for azure-ai APIs and content safety. Set false when the grants are made elsewhere, such as with the role-assignment module."
  type        = bool
  default     = true
  nullable    = false
}

variable "schema_validation_enabled" {
  description = <<DESC
Validate the pool backend and the Azure Monitor diagnostic against the schema embedded in the
azapi provider at plan. That schema only knows the api-versions the installed azapi release
shipped with, and azapi refuses any other: when you bump backend_api_version or
diagnostic_api_version past what your azapi knows, upgrade azapi or set this to false, and ARM
validates the body on the PUT instead. The content safety and embeddings backends are always sent
unvalidated, because their managed identity credential is missing from the published schema
(Microsoft's own samples suppress the same check).
DESC
  type        = bool
  default     = true
  nullable    = false
}

variable "team_quotas" {
  description = <<DESC
Token limits per team, keyed by team (product) name. The module does not create products; it
renders an llm-token-limit product policy per team for the api-management-config module's
products[*].policy_xml_content (see the product_policy_xml output). Set tokens_per_minute, or
token_quota with token_quota_period (Hourly, Daily, Weekly, Monthly or Yearly), or both.

- counter_key: the policy expression the limits count by. Default @(context.Subscription.Id), a
  counter per subscription; @(context.Product.Id) shares one counter across the team's
  subscriptions.
- estimate_prompt_tokens: estimate prompt tokens before calling the model (default false, which
  counts actual usage from the response).
- remaining_tokens_header (default x-ratelimit-remaining-tokens, with tokens_per_minute),
  remaining_quota_tokens_header and tokens_consumed_header: response headers to report usage in;
  null leaves one out.
DESC
  type = map(object({
    tokens_per_minute             = optional(number)
    token_quota                   = optional(number)
    token_quota_period            = optional(string)
    counter_key                   = optional(string, "@(context.Subscription.Id)")
    estimate_prompt_tokens        = optional(bool, false)
    remaining_tokens_header       = optional(string, "x-ratelimit-remaining-tokens")
    remaining_quota_tokens_header = optional(string)
    tokens_consumed_header        = optional(string)
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for t in values(var.team_quotas) : t.tokens_per_minute != null || t.token_quota != null])
    error_message = "Each team quota sets tokens_per_minute, token_quota, or both."
  }

  validation {
    condition     = alltrue([for t in values(var.team_quotas) : (t.token_quota == null) == (t.token_quota_period == null)])
    error_message = "token_quota and token_quota_period go together."
  }

  validation {
    condition     = alltrue([for t in values(var.team_quotas) : t.token_quota_period == null || contains(["Hourly", "Daily", "Weekly", "Monthly", "Yearly"], coalesce(t.token_quota_period, "x"))])
    error_message = "token_quota_period must be Hourly, Daily, Weekly, Monthly or Yearly."
  }

  validation {
    condition = alltrue([
      for t in values(var.team_quotas) :
      (t.tokens_per_minute == null ? true : t.tokens_per_minute >= 1 && floor(t.tokens_per_minute) == t.tokens_per_minute) &&
      (t.token_quota == null ? true : t.token_quota >= 1 && floor(t.token_quota) == t.token_quota)
    ])
    error_message = "tokens_per_minute and token_quota must be whole numbers of at least 1."
  }

  validation {
    condition = alltrue(flatten([
      for t in values(var.team_quotas) : [
        for h in [t.remaining_tokens_header, t.remaining_quota_tokens_header, t.tokens_consumed_header] : h == null ? true : can(regex("^[A-Za-z0-9-]+$", h))
      ]
    ]))
    error_message = "Header names must be letters, digits and hyphens."
  }
}

variable "timeouts" {
  description = "Create, read, update and delete timeouts for every resource the module manages, as durations such as \"30m\". Unset ones keep the providers' defaults."
  type = object({
    create = optional(string)
    read   = optional(string)
    update = optional(string)
    delete = optional(string)
  })
  default  = {}
  nullable = false
}
