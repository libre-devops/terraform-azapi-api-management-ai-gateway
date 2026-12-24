<!--
  Keep the title and badges OUTSIDE the centered <div>: the Terraform Registry's markdown renderer
  does not parse markdown inside an HTML block, so a # heading or [![badge]] in the div renders as
  literal text on the registry. Only the logo (HTML) goes in the div.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform Azure API Management AI Gateway (azapi)

Turns an existing Azure API Management instance into a gateway for Azure OpenAI and Microsoft
Foundry models. Per API it creates a backend for each model account, a load-balanced pool when
there is more than one, the API, a policy that calls the model with the instance's managed identity,
and the role assignments that identity needs. Token metrics, LLM logging, semantic caching and
content safety are there to switch on per API, and all of them are off by default because each one
is billed. Per-team token limits are rendered as product policies for the
[api-management-config module](https://registry.terraform.io/modules/libre-devops/api-management-config/azurerm).

[![CI](https://github.com/libre-devops/terraform-azapi-api-management-ai-gateway/actions/workflows/ci.yml/badge.svg)](https://github.com/libre-devops/terraform-azapi-api-management-ai-gateway/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/libre-devops/terraform-azapi-api-management-ai-gateway?sort=semver&label=release)](https://github.com/libre-devops/terraform-azapi-api-management-ai-gateway/releases/latest)
[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
[![License](https://img.shields.io/github/license/libre-devops/terraform-azapi-api-management-ai-gateway)](./LICENSE)

---

## Overview

For each entry in `apis`:

- **Model backends**, one per entry in `backends`, named `<api>-<backend>`, with TLS validation and
  a circuit breaker that trips on a 429 and honours the model's `Retry-After`.
- **A pool** (`<api>-pool`) when the API has more than one backend. Lower `priority` numbers take
  all the traffic; a priority group is skipped only while every backend in it has tripped its
  circuit breaker, which is why the breaker is on by default. `weight` splits traffic inside a
  priority group. A pool holds up to 30 backends.
- **The API**, with `/*` operations for GET and POST unless you `import` an OpenAPI definition.
- **The API policy**, in this order: content safety (if set), a managed identity token for
  `https://cognitiveservices.azure.com` sent as the `Authorization` header, removal of the
  subscription key header and query parameter, `set-backend-service` to the pool or the single
  backend, the semantic cache lookup (if set), the token metric (if set), then your
  `extra_policy_xml`. The `api_policy_xml` output shows exactly what was applied.
- **Role assignments** for `principal_id` on each account, once per account and role however many
  APIs use it: Cognitive Services OpenAI User for `azure-openai` and `openai-v1` APIs and for
  embeddings, Cognitive Services User for `azure-ai` APIs and content safety.
- **Product links** for each entry in `products`.

Products, subscriptions and loggers stay in the api-management-config module. `team_quotas`
renders one `llm-token-limit` policy per team (`product_policy_xml`) to put on the team's product:
a limit per minute, a quota per hour, day, week, month or year, or both, counted per subscription
by default or per product with `counter_key = "@(context.Product.Id)"`. Product policies run at the
`<base />` of the API policy, so the limit applies before the request reaches the model.

### Compatibility

| `compatibility` | Clients call | Backend URL per account |
|-----------------|--------------|-------------------------|
| `azure-openai` (default) | `/<path>/deployments/<deployment>/chat/completions` | `https://<subdomain>.openai.azure.com/openai` |
| `azure-ai` | the Azure AI Model Inference API, model named in the body | `https://<subdomain>.services.ai.azure.com/models` |
| `openai-v1` | the Azure OpenAI v1 API (`/<path>/chat/completions`) | `https://<subdomain>.openai.azure.com/openai/v1` |

The subdomain defaults to the account name, which is what the cognitive-account module sets.
Pass `custom_subdomain_name` on the account when it differs, or `url` on a backend to set the URL
outright.

## Usage

```hcl
module "ai_gateway" {
  source  = "libre-devops/api-management-ai-gateway/azapi"
  version = "~> 5.0"

  api_management_id = module.api_management.ids[local.apim_name]
  principal_id      = module.api_management.identity_principal_ids[local.apim_name]

  accounts = {
    primary   = { id = module.cognitive_account.ids[local.ais_primary_name] }
    secondary = { id = module.cognitive_account.ids[local.ais_secondary_name] }
  }

  apis = {
    openai = {
      path = "openai"
      backends = {
        primary   = { account = "primary", priority = 1 }
        secondary = { account = "secondary", priority = 2 }
      }
      products = {
        team-a = module.api_management_config.product_ids["team-a"]
      }
    }
  }

  team_quotas = {
    team-a = { tokens_per_minute = 5000 }
  }
}

module "api_management_config" {
  source  = "libre-devops/api-management-config/azurerm"
  version = "~> 5.0"

  api_management_id = module.api_management.ids[local.apim_name]

  products = {
    team-a = { policy_xml_content = module.ai_gateway.product_policy_xml["team-a"] }
  }
}
```

Clients call `<gateway URL>/openai/deployments/<deployment>/chat/completions?api-version=...` with
their subscription key in the `api-key` header, so the Azure OpenAI SDKs work unchanged when pointed
at the gateway.

## Tiers

The Developer tier is the cheapest with every policy this module uses, and the examples use it.
It has no SLA, so it is for development and test. The Consumption tier has no `llm-token-limit`,
no `llm-content-safety` and no backend circuit breakers: on Consumption set
`circuit_breaker = { enabled = false }`, leave `content_safety` unset and do not use `team_quotas`.

## Keys never reach the model

The accounts keep local (key) authentication off, as the cognitive-account module sets by default.
The gateway authenticates with its managed identity, and the client's subscription key is removed
before the request is forwarded. To use a user-assigned identity, set `identity_client_id` to its
client id and `principal_id` to its principal id. Semantic caching and content safety always call
with the system-assigned identity, so they cannot be combined with a user-assigned one.

If the accounts restrict network access, allow the instance's outbound addresses (the
api-management module's `public_ip_addresses` output) in `network_acls.ip_rules`, as the examples
do, or reach them over private endpoints from a virtual network the instance is injected into.

## Token metrics

`token_metric` adds `llm-emit-token-metric` to the policy and an `applicationinsights` diagnostic to
the API with metrics on, pointed at `application_insights_logger_id` (a logger created by the
api-management-config module). Two things are outside Terraform's reach:

- In the Application Insights resource, turn on **Usage and estimated costs** > **Custom metrics
  (Preview)** > **With dimensions**. Without it the metrics arrive without dimensions.
- If the component has local authentication off (the application-insights module's default), the
  logger needs `identity_client_id = "SystemAssigned"` and the instance's identity needs Monitoring
  Metrics Publisher on the component, as the complete example shows.

The diagnostic logs no request or response bodies. Its `sampling_percentage` defaults to 100;
Microsoft's documentation does not say whether sampling thins the emitted metrics, so test before
lowering it to save on request telemetry.

## LLM logging

`llm_logging` turns on LLM logs on the API's Azure Monitor diagnostic: token counts, model names
and, only when `prompts` or `completions` is set, the messages themselves, up to
`max_message_bytes` each (messages over 32 KB are split into chunks, to 2 MB in all). The logs go
through the instance's built-in `azuremonitor` logger, and reach the `ApiManagementGatewayLlmLog`
table only through a diagnostic setting on the instance with the `GatewayLlmLogs` category, which
the [diagnostic-settings module](https://registry.terraform.io/modules/libre-devops/diagnostic-settings/azurerm)
creates (see the complete example). Prompts and completions often hold personal or confidential
data, so think about who can read the workspace before turning them on.

## Semantic caching

`semantic_cache` answers prompts that are close enough to an earlier one from a cache, instead of
calling the model. It needs:

- An embeddings deployment on one of the accounts (`embeddings_account`, `embeddings_deployment`).
  The module creates a backend for it with a managed identity credential.
- An external cache on the instance: Azure Managed Redis with the RediSearch module, which must be
  chosen when the cache is created, with the Enterprise or NoCluster clustering policy (RediSearch
  does not support OSSCluster) and access keys on, because API Management connects with a
  connection string. Put the connection string in a Key Vault secret and pass its id as
  `external_cache.key_vault_secret_id`; the module creates a secret named value that reads it and
  points the instance's external cache at that. The instance's identity needs Key Vault Secrets User
  on the vault, which the module does not grant (use the role-assignment module).

`score_threshold` starts at 0.05, as Microsoft suggests; raise it to answer more prompts from the
cache, at the risk of less relevant answers. `vary_by` partitions the cache, by subscription by
default, so one team never receives another's cached answers.

## Content safety

`content_safety` checks each prompt with Azure AI Content Safety (`llm-content-safety`) before
anything else happens to the request, and refuses it with a 403 when a category reaches its
threshold, a blocklist matches, or with `shield_prompt` on (the default), a prompt attack is found.
`account` can be a Content Safety account or an AIServices account. The module creates a backend
with a managed identity credential and grants Cognitive Services User on the account.

## API versions and schema validation

Three parts are azapi resources, each at an api-version input:

- A **Pool** backend.
- Backends that authenticate with a **managed identity credential**, which `llm-content-safety` and
  `llm-semantic-cache-lookup` need.
- The **Azure Monitor diagnostic** with `largeLanguageModel` settings.

They use `backend_api_version` (default `2024-05-01`, the newest generally
available version with pools; `session_affinity` needs `2024-10-01-preview` or later) and
`diagnostic_api_version` (default `2024-06-01-preview`, the first with LLM logging; no generally
available version has it yet). Bump either from your root module when Microsoft publishes a newer
one. With `schema_validation_enabled` on (the default), azapi checks the bodies against the schema
embedded in the provider, which only knows the api-versions that azapi release shipped with, and
azapi refuses any other: upgrade azapi, or turn validation off and let ARM check the body instead.

The managed identity credential (`credentials.managedIdentity.resource`) is missing from the
published backend schema at every api-version, though the portal sets it (a backend's
**Authorization credentials** > **Managed identity**) and Microsoft's own AI gateway samples set it
with the schema check suppressed. So the content safety and embeddings backends are always sent
without schema validation.

The azapi floor is 2.7.0: 2.6.1's embedded schema refuses a Pool backend without a URL. The tests
run against exactly 2.7.0 to prove it.

## Cost

Everything billed per use is off by default, so a gateway with no traffic costs only the instance.
UK South list prices in GBP from the Azure retail prices API on 18 Dec 2026; check the
[pricing calculator](https://azure.microsoft.com/pricing/calculator/) for your region and agreement.

| Feature | Default | What is billed |
|---------|---------|----------------|
| API Management Developer instance | the caller's | £0.0502 an hour (about £37 a month), whether or not it carries traffic. Standard v2 is £0.7312 an hour. |
| Model deployments | the caller's | Per token on GlobalStandard; nothing when idle. Provisioned (PTU) deployments are billed by the hour and are not needed here. |
| `token_metric` | off | Azure Monitor custom metrics by samples ingested (£0.122 per 10 million), plus Application Insights request telemetry from the diagnostic, ingested into Log Analytics (£2.196 per GB after the free allowance). Every combination of dimension values is its own time series, so high-cardinality dimensions such as User ID multiply the samples. |
| `llm_logging` | off | Log Analytics ingestion of the `GatewayLlmLogs` category (£2.196 per GB). Usage records are small; prompts and completions can be up to `max_message_bytes` each per request. |
| `semantic_cache` | off | The Azure Managed Redis cache, billed by the hour from creation (Balanced B0 £0.0137, B1 £0.0282 an hour), plus an embeddings call per request (per token). |
| `content_safety` | off | £0.2859 per 1,000 text records on Standard (a text record is up to 1,000 characters). A Content Safety account on the Free (F0) tier has a monthly allowance at no charge. |
| Pool, circuit breaker, retry, team quotas | on or caller's | Nothing of their own. |

The examples create no Redis cache, no PTU and no Premium instance. The complete example's
token metrics and usage logging cost next to nothing without traffic.

## Not verified on a live deployment

The module is tested with mocked providers only. These rest on Microsoft's documentation and
samples and have not been applied:

- The managed identity credential on the content safety and embeddings backends, in the shape
  Microsoft's samples send (it is not in the REST reference).
- The external cache's connection string as a `{{named value}}` reference to a Key Vault-backed
  secret named value (the REST API returns the connection string in that form).
- The built-in `azuremonitor` logger being present on every instance.
- Model availability: `gpt-5-mini` version `2025-08-07` on GlobalStandard in UK South, as the
  examples use.

## Examples

- [`examples/minimal`](./examples/minimal): one API in front of one model account.
- [`examples/complete`](./examples/complete): two accounts in a priority pool, retry, token metrics,
  usage logging, two team products with token limits, and content safety and semantic caching
  behind variables that default off.

## Terraform policy

[`policies`](./policies) holds [Terraform policies](https://developer.hashicorp.com/terraform/policy) for
the resources this module manages. In an HCP Terraform or Terraform Enterprise policy set they check
every plan, whichever module or resource block a resource comes from.

| Policy | Resource | What it asks for |
|--------|----------|------------------|
| `api_management_diagnostic_model_messages_not_logged` | `azapi_resource` | Leave messages out of requests and responses in `largeLanguageModel` (prompts and completions set to false in `llm_logging` in the Libre DevOps module), because they can carry secrets and personal data. Ignore this if you log them on purpose and control who can read the logs. |
| `api_management_backend_certificate_checked` | `azapi_resource` | Set `validateCertificateChain` and `validateCertificateName` to true in tls, so that the gateway sends requests only to the real backend. Ignore this if the backend has a self-signed certificate. |

They warn and never stop a run, and the module works the same without them. To use them, copy the
folder at a release tag into the repository behind your policy set, and raise `enforcement_level` on
the ones that should stop a run. They need Terraform 1.17 or later. `just policy` checks them with
[`tfpolicy`](https://developer.hashicorp.com/terraform/policy/install), and the
[Terraform policy standards](https://libredevops.org/docs/documents/terraform-policy-standards) say how
they are written.

## Developing

Local work needs **PowerShell 7+** and **[`just`](https://github.com/casey/just)**, because the recipes
wrap the [LibreDevOpsHelpers](https://www.powershellgallery.com/packages/LibreDevOpsHelpers)
PowerShell module (the same engine the `libre-devops/terraform-azure` action runs in CI). Install
just with `brew install just`, or `uv tool add rust-just` then `uv run just <recipe>`.

Run `just` to list recipes: `just update-ldo-pwsh` (install or force-update LibreDevOpsHelpers from
PSGallery), `just validate`, `just scan` (Trivy only), `just pwsh-analyze` (PSScriptAnalyzer only),
`just schema-coverage` (every provider argument and block exposed; needs uv), `just plan`,
`just apply`, `just destroy`, `just e2e`, `just test`, `just policy` (the Terraform policies and
their tests; needs tfpolicy), and `just docs` (the plan/apply/destroy recipes mirror the action,
including the storage firewall dance; `just e2e` applies an example then always destroys it,
defaulting to `minimal`, so nothing is left running). Releasing is also `just`:
`just increment-release [patch|minor|major]` bumps, tags, and publishes a GitHub release, and the
Terraform Registry picks up the tag.

## Security scan exceptions

This module is scanned with [Trivy](https://github.com/aquasecurity/trivy); HIGH and CRITICAL
findings fail the build. Any waiver is a deliberate, reviewed decision, never a way to quiet a
finding that should be fixed. Waivers live in [`.trivyignore.yaml`](./.trivyignore.yaml) (the
machine-applied source of truth, passed to Trivy with `--ignorefile`) and are mirrored in the table
below so the reason is auditable.

| Trivy ID | Resource | Finding | Justification |
|----------|----------|---------|---------------|
| _None_   |          |         |               |

To add an exception: add an entry to `.trivyignore.yaml` (`id`, optional `paths` to scope it, and a
`statement` recording why), then add a matching row here. Where the finding is out of this module's
scope, point the justification at the Libre DevOps module that does address it (for example the
private-endpoint module). Both the file and this table are reviewed in the pull request.

## Reference

The Requirements, Providers, Inputs, Outputs, and Resources below are generated by `terraform-docs`.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_azapi"></a> [azapi](#requirement\_azapi) | >= 2.7.0, < 3.0.0 |
| <a name="requirement_azurerm"></a> [azurerm](#requirement\_azurerm) | >= 5.0.0, < 6.0.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_azapi"></a> [azapi](#provider\_azapi) | >= 2.7.0, < 3.0.0 |
| <a name="provider_azurerm"></a> [azurerm](#provider\_azurerm) | >= 5.0.0, < 6.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [azapi_resource.identity_backend](https://registry.terraform.io/providers/Azure/azapi/latest/docs/resources/resource) | resource |
| [azapi_resource.llm_diagnostic](https://registry.terraform.io/providers/Azure/azapi/latest/docs/resources/resource) | resource |
| [azapi_resource.pool](https://registry.terraform.io/providers/Azure/azapi/latest/docs/resources/resource) | resource |
| [azurerm_api_management_api.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/api_management_api) | resource |
| [azurerm_api_management_api_diagnostic.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/api_management_api_diagnostic) | resource |
| [azurerm_api_management_api_operation.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/api_management_api_operation) | resource |
| [azurerm_api_management_api_policy.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/api_management_api_policy) | resource |
| [azurerm_api_management_backend.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/api_management_backend) | resource |
| [azurerm_api_management_named_value.external_cache](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/api_management_named_value) | resource |
| [azurerm_api_management_product_api.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/api_management_product_api) | resource |
| [azurerm_api_management_redis_cache.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/api_management_redis_cache) | resource |
| [azurerm_role_assignment.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_accounts"></a> [accounts](#input\_accounts) | The Azure OpenAI and Microsoft Foundry (Cognitive Services) accounts the gateway sends traffic to,<br/>keyed by a name of your choosing. APIs, embeddings and content safety refer to an account by this<br/>key, so one account used in several places gets one role assignment per role.<br/><br/>- id: the account's resource id (pass the cognitive-account module's ids output).<br/>- custom\_subdomain\_name: the account's custom subdomain, which forms its endpoints<br/>  (https://<subdomain>.openai.azure.com, .services.ai.azure.com, .cognitiveservices.azure.com).<br/>  Defaults to the account name in id, which is what the cognitive-account module sets. | <pre>map(object({<br/>    id                    = string<br/>    custom_subdomain_name = optional(string)<br/>  }))</pre> | `{}` | no |
| <a name="input_api_management_id"></a> [api\_management\_id](#input\_api\_management\_id) | Resource id of the API Management instance to turn into an AI gateway. The instance name and resource group are parsed from it (pass the api-management module's ids output). | `string` | n/a | yes |
| <a name="input_apis"></a> [apis](#input\_apis) | Language model APIs to create on the instance, keyed by API name (1 to 40 letters, digits and<br/>hyphens; backend names are built from it).<br/><br/>- path: the URL suffix under the gateway, for example openai.<br/>- compatibility: how clients call the API, and so the backend URL each account gets.<br/>  azure-openai (default): /deployments/<deployment>/chat/completions, backend<br/>  https://<subdomain>.openai.azure.com/openai. azure-ai: the Azure AI Model Inference API with the<br/>  model in the body, backend https://<subdomain>.services.ai.azure.com/models. openai-v1: the Azure<br/>  OpenAI v1 API, backend https://<subdomain>.openai.azure.com/openai/v1.<br/>- display\_name (default the key), description, subscription\_required (default true).<br/>- subscription\_key\_header (default api-key, what the Azure OpenAI SDKs send) and<br/>  subscription\_key\_query (default subscription-key). The gateway deletes both before calling the<br/>  model, so the subscription key never reaches the backend.<br/>- operations: HTTP methods to accept on a /* wildcard operation (default GET and POST), so new<br/>  model routes work without a spec. Or set import to an OpenAPI document (content\_format and<br/>  content\_value, for example the Azure OpenAI inference spec read with file()) and the operations<br/>  come from it instead.<br/>- backends: the model accounts, keyed by a name of your choosing (1 to 30 letters, digits and<br/>  hyphens). account is a key in var.accounts. With more than one, the module puts them in a<br/>  load-balanced pool: priority (0 to 100, lower is tried first) and weight (0 to 100, the share<br/>  within a priority). url overrides the derived backend URL.<br/>- circuit\_breaker: set on every model backend (default: trip after 1 failure with status 429 in<br/>  PT1M, for PT1M or the backend's Retry-After). A tripped backend is what moves a pool to the next<br/>  priority. enabled = false turns it off, which the Consumption tier needs (it has no circuit<br/>  breakers).<br/>- session\_affinity: pool only; keeps a client's session on one backend with a cookie (default<br/>  name SessionId). Needs backend\_api\_version 2024-10-01-preview or later.<br/>- retry: retry the request on another backend when the model answers with one of status\_codes<br/>  (default 429), up to count times (default 2) after interval seconds (default 0). Off by default.<br/>- token\_metric: emit token counts to Application Insights with llm-emit-token-metric (namespace,<br/>  default llm; dimensions from API ID, Operation ID, Product ID, User ID, Subscription ID,<br/>  Location, Gateway ID, Backend ID, default API ID and Subscription ID; custom\_dimensions maps a<br/>  name to a policy expression; at most 5 in all). Needs application\_insights\_logger\_id. The<br/>  module sets metrics on the API's applicationinsights diagnostic, with sampling\_percentage<br/>  (default 100) of request telemetry. Off by default (billed, see the README).<br/>- llm\_logging: send token usage and model names to the instance's Azure Monitor logger<br/>  (ApiManagementGatewayLlmLog), and with prompts and completions set, the messages too, each up<br/>  to max\_message\_bytes (default 32768, at most 262144). Needs a diagnostic setting on the<br/>  instance with the GatewayLlmLogs category (the diagnostic-settings module). Off by default<br/>  (billed, see the README).<br/>- semantic\_cache: answer similar prompts from an external Redis cache (llm-semantic-cache-lookup<br/>  and -store). embeddings\_account (a key in var.accounts) and embeddings\_deployment name the<br/>  embeddings model; score\_threshold (default 0.05, 0 to 1, lower means closer), duration<br/>  (seconds, default 60), vary\_by (policy expressions that partition the cache, default the<br/>  subscription), ignore\_system\_messages (default true), max\_message\_count. Needs<br/>  external\_cache, or an external cache set up elsewhere. Off by default (billed, see the README).<br/>- content\_safety: check prompts with Azure AI Content Safety (llm-content-safety). account is a<br/>  key in var.accounts (a ContentSafety or AIServices account); shield\_prompt (default true),<br/>  enforce\_on\_completions (default false), output\_type (FourSeverityLevels or<br/>  EightSeverityLevels), categories (Hate, SelfHarm, Sexual, Violence to a threshold of 0 to 7;<br/>  default 4 each), blocklists. Off by default (billed, see the README).<br/>- extra\_policy\_xml: policy XML inserted into the inbound, outbound and on-error sections after the<br/>  module's own policies.<br/>- products: products to add the API to, keyed by a name of your choosing, valued by the product's<br/>  resource id (pass the api-management-config module's product\_ids output). | <pre>map(object({<br/>    path                    = string<br/>    compatibility           = optional(string, "azure-openai")<br/>    display_name            = optional(string)<br/>    description             = optional(string)<br/>    subscription_required   = optional(bool, true)<br/>    subscription_key_header = optional(string, "api-key")<br/>    subscription_key_query  = optional(string, "subscription-key")<br/>    operations              = optional(list(string), ["GET", "POST"])<br/><br/>    import = optional(object({<br/>      content_format = string<br/>      content_value  = string<br/>    }))<br/><br/>    backends = map(object({<br/>      account  = string<br/>      priority = optional(number, 1)<br/>      weight   = optional(number, 1)<br/>      url      = optional(string)<br/>    }))<br/><br/>    circuit_breaker = optional(object({<br/>      enabled            = optional(bool, true)<br/>      count              = optional(number, 1)<br/>      interval           = optional(string, "PT1M")<br/>      trip_duration      = optional(string, "PT1M")<br/>      accept_retry_after = optional(bool, true)<br/>      status_code_ranges = optional(list(object({<br/>        min = number<br/>        max = number<br/>      })), [{ min = 429, max = 429 }])<br/>    }), {})<br/><br/>    session_affinity = optional(object({<br/>      cookie_name = optional(string, "SessionId")<br/>    }))<br/><br/>    retry = optional(object({<br/>      count        = optional(number, 2)<br/>      interval     = optional(number, 0)<br/>      status_codes = optional(list(number), [429])<br/>    }))<br/><br/>    token_metric = optional(object({<br/>      namespace           = optional(string, "llm")<br/>      dimensions          = optional(list(string), ["API ID", "Subscription ID"])<br/>      custom_dimensions   = optional(map(string), {})<br/>      sampling_percentage = optional(number, 100)<br/>    }))<br/><br/>    llm_logging = optional(object({<br/>      prompts             = optional(bool, false)<br/>      completions         = optional(bool, false)<br/>      max_message_bytes   = optional(number, 32768)<br/>      sampling_percentage = optional(number, 100)<br/>    }))<br/><br/>    semantic_cache = optional(object({<br/>      embeddings_account     = string<br/>      embeddings_deployment  = string<br/>      score_threshold        = optional(number, 0.05)<br/>      duration               = optional(number, 60)<br/>      vary_by                = optional(list(string), ["@(context.Subscription.Id)"])<br/>      ignore_system_messages = optional(bool, true)<br/>      max_message_count      = optional(number)<br/>    }))<br/><br/>    content_safety = optional(object({<br/>      account                = string<br/>      shield_prompt          = optional(bool, true)<br/>      enforce_on_completions = optional(bool, false)<br/>      output_type            = optional(string, "FourSeverityLevels")<br/>      categories             = optional(map(number), { Hate = 4, SelfHarm = 4, Sexual = 4, Violence = 4 })<br/>      blocklists             = optional(list(string), [])<br/>    }))<br/><br/>    extra_policy_xml = optional(object({<br/>      inbound  = optional(string, "")<br/>      outbound = optional(string, "")<br/>      on_error = optional(string, "")<br/>    }), {})<br/><br/>    products = optional(map(string), {})<br/>  }))</pre> | `{}` | no |
| <a name="input_application_insights_logger_id"></a> [application\_insights\_logger\_id](#input\_application\_insights\_logger\_id) | Resource id of an Application Insights logger on the instance (the api-management-config module's logger\_ids output). Required when any API sets token\_metric; the module points the API's applicationinsights diagnostic at it with custom metrics on. | `string` | `null` | no |
| <a name="input_backend_api_version"></a> [backend\_api\_version](#input\_backend\_api\_version) | api-version for Microsoft.ApiManagement/service/backends, used for the load-balanced pool and for the content safety and embeddings backends. Defaults to 2024-05-01, the newest generally available version with pools; session\_affinity needs 2024-10-01-preview or later. Bump it here from the root module when Microsoft publishes another. | `string` | `"2024-05-01"` | no |
| <a name="input_diagnostic_api_version"></a> [diagnostic\_api\_version](#input\_diagnostic\_api\_version) | api-version for Microsoft.ApiManagement/service/apis/diagnostics, used for the Azure Monitor diagnostic that carries llm\_logging. Defaults to 2024-06-01-preview, the first with largeLanguageModel settings (2024-05-01 refuses them; no generally available version has them yet). Bump it here from the root module when Microsoft publishes another. | `string` | `"2024-06-01-preview"` | no |
| <a name="input_external_cache"></a> [external\_cache](#input\_external\_cache) | An external Redis-compatible cache for the instance, which semantic\_cache needs: Azure Managed<br/>Redis with the RediSearch module (enabled when the cache is created, with access keys on, since<br/>API Management connects with a connection string). Null (the default) creates nothing.<br/><br/>The connection string holds the cache's access key, so it never passes through Terraform: give<br/>key\_vault\_secret\_id (a Key Vault secret holding the connection string, in the form<br/><host>:10000,password=<key>,ssl=True,abortConnect=False) and the module creates a secret named<br/>value that reads it, using the instance's identity (identity\_client\_id for a user-assigned one),<br/>which needs Key Vault Secrets User on the vault. Or give named\_value, the name of a secret named<br/>value that already holds it. Set exactly one.<br/><br/>- cache\_location: the gateway location that uses the cache: default (every location, the<br/>  default) or an Azure region.<br/>- redis\_cache\_id: the cache's resource id, shown in the portal. Optional.<br/>- description: optional. | <pre>object({<br/>    key_vault_secret_id = optional(string)<br/>    identity_client_id  = optional(string)<br/>    named_value         = optional(string)<br/>    cache_location      = optional(string, "default")<br/>    redis_cache_id      = optional(string)<br/>    description         = optional(string)<br/>  })</pre> | `null` | no |
| <a name="input_identity_client_id"></a> [identity\_client\_id](#input\_identity\_client\_id) | Client id of a user-assigned identity on the instance for the authentication-managed-identity policy to use. Null (the default) uses the instance's system-assigned identity. With a user-assigned identity, set principal\_id to its principal id; semantic\_cache and content\_safety cannot be used, as they always call with the system-assigned identity. | `string` | `null` | no |
| <a name="input_principal_id"></a> [principal\_id](#input\_principal\_id) | Principal (object) id of the identity the gateway calls the accounts with, which receives the role assignments: the instance's system-assigned identity (pass the api-management module's identity\_principal\_ids output), or with identity\_client\_id, the user-assigned identity's principal id. Required while role\_assignments\_enabled is true. | `string` | `null` | no |
| <a name="input_role_assignments_enabled"></a> [role\_assignments\_enabled](#input\_role\_assignments\_enabled) | Grant principal\_id what the gateway needs on each account: Cognitive Services OpenAI User for azure-openai and openai-v1 APIs and for embeddings, Cognitive Services User for azure-ai APIs and content safety. Set false when the grants are made elsewhere, such as with the role-assignment module. | `bool` | `true` | no |
| <a name="input_schema_validation_enabled"></a> [schema\_validation\_enabled](#input\_schema\_validation\_enabled) | Validate the pool backend and the Azure Monitor diagnostic against the schema embedded in the<br/>azapi provider at plan. That schema only knows the api-versions the installed azapi release<br/>shipped with, and azapi refuses any other: when you bump backend\_api\_version or<br/>diagnostic\_api\_version past what your azapi knows, upgrade azapi or set this to false, and ARM<br/>validates the body on the PUT instead. The content safety and embeddings backends are always sent<br/>unvalidated, because their managed identity credential is missing from the published schema<br/>(Microsoft's own samples suppress the same check). | `bool` | `true` | no |
| <a name="input_team_quotas"></a> [team\_quotas](#input\_team\_quotas) | Token limits per team, keyed by team (product) name. The module does not create products; it<br/>renders an llm-token-limit product policy per team for the api-management-config module's<br/>products[*].policy\_xml\_content (see the product\_policy\_xml output). Set tokens\_per\_minute, or<br/>token\_quota with token\_quota\_period (Hourly, Daily, Weekly, Monthly or Yearly), or both.<br/><br/>- counter\_key: the policy expression the limits count by. Default @(context.Subscription.Id), a<br/>  counter per subscription; @(context.Product.Id) shares one counter across the team's<br/>  subscriptions.<br/>- estimate\_prompt\_tokens: estimate prompt tokens before calling the model (default false, which<br/>  counts actual usage from the response).<br/>- remaining\_tokens\_header (default x-ratelimit-remaining-tokens, with tokens\_per\_minute),<br/>  remaining\_quota\_tokens\_header and tokens\_consumed\_header: response headers to report usage in;<br/>  null leaves one out. | <pre>map(object({<br/>    tokens_per_minute             = optional(number)<br/>    token_quota                   = optional(number)<br/>    token_quota_period            = optional(string)<br/>    counter_key                   = optional(string, "@(context.Subscription.Id)")<br/>    estimate_prompt_tokens        = optional(bool, false)<br/>    remaining_tokens_header       = optional(string, "x-ratelimit-remaining-tokens")<br/>    remaining_quota_tokens_header = optional(string)<br/>    tokens_consumed_header        = optional(string)<br/>  }))</pre> | `{}` | no |
| <a name="input_timeouts"></a> [timeouts](#input\_timeouts) | Create, read, update and delete timeouts for every resource the module manages, as durations such as "30m". Unset ones keep the providers' defaults. | <pre>object({<br/>    create = optional(string)<br/>    read   = optional(string)<br/>    update = optional(string)<br/>    delete = optional(string)<br/>  })</pre> | `{}` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_api_ids"></a> [api\_ids](#output\_api\_ids) | Map of API key to its resource id. |
| <a name="output_api_names"></a> [api\_names](#output\_api\_names) | Map of API key to its name on the instance. |
| <a name="output_api_paths"></a> [api\_paths](#output\_api\_paths) | Map of API key to its path: clients call <gateway URL>/<path>. |
| <a name="output_api_policy_xml"></a> [api\_policy\_xml](#output\_api\_policy\_xml) | Map of API key to the policy XML the module rendered and applied, for review. |
| <a name="output_backend_ids"></a> [backend\_ids](#output\_backend\_ids) | Map of "api/backend" key to the model backend's resource id. |
| <a name="output_backend_names"></a> [backend\_names](#output\_backend\_names) | Map of API key to the backend its policy routes to: the pool when the API has more than one backend, otherwise the single model backend. Use it in set-backend-service in your own policies. |
| <a name="output_content_safety_backend_ids"></a> [content\_safety\_backend\_ids](#output\_content\_safety\_backend\_ids) | Map of API key to its content safety backend's resource id, for APIs that set content\_safety. |
| <a name="output_embeddings_backend_ids"></a> [embeddings\_backend\_ids](#output\_embeddings\_backend\_ids) | Map of API key to its embeddings backend's resource id, for APIs that set semantic\_cache. |
| <a name="output_external_cache_id"></a> [external\_cache\_id](#output\_external\_cache\_id) | Resource id of the external cache, or null when external\_cache is unset. |
| <a name="output_llm_diagnostic_ids"></a> [llm\_diagnostic\_ids](#output\_llm\_diagnostic\_ids) | Map of API key to its Azure Monitor (LLM logging) diagnostic's resource id, for APIs that set llm\_logging. |
| <a name="output_metrics_diagnostic_ids"></a> [metrics\_diagnostic\_ids](#output\_metrics\_diagnostic\_ids) | Map of API key to its Application Insights (token metrics) diagnostic's resource id, for APIs that set token\_metric. |
| <a name="output_pool_ids"></a> [pool\_ids](#output\_pool\_ids) | Map of API key to its load-balanced pool's resource id, for APIs with more than one backend. |
| <a name="output_product_policy_xml"></a> [product\_policy\_xml](#output\_product\_policy\_xml) | Map of team to its llm-token-limit product policy XML, for the api-management-config module's products[*].policy\_xml\_content. |
| <a name="output_role_assignment_ids"></a> [role\_assignment\_ids](#output\_role\_assignment\_ids) | Map of "account/role" key to the role assignment's resource id. |
<!-- END_TF_DOCS -->
