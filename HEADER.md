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
