<!--
  Header for the complete example README. Edit this file, then run `just docs`
  (or ./Sort-LdoTerraform.ps1 -IncludeExamples) to regenerate the section between the markers.
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Complete example

Two AIServices accounts in a priority pool (the second takes traffic only while the first is
throttled), retry, token metrics to Application Insights, usage logging (no prompts or completions)
to Log Analytics through a `GatewayLlmLogs` diagnostic setting, and two team products whose token
limits the module renders for the api-management-config module. Content safety
(`content_safety_enabled`) and semantic caching (`external_cache_key_vault_secret_id`) default
off, and no Redis cache is created, so without traffic the standing cost is the Developer
instance's hourly rate. The environment comes from the Terraform workspace
(`terraform.workspace`), not a variable. Run it with `just e2e complete`, which applies the stack
then always destroys it. An API Management create takes 30 to 45 minutes.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
# Complete call: an AI gateway with per-team token limits on a Developer-tier instance. Two model
# accounts in a load-balanced pool (the second takes traffic only when the first is throttled),
# token metrics to Application Insights, usage logging (no prompts or completions) to Log
# Analytics, and two team products whose llm-token-limit policies the module renders for the
# api-management-config module. Content safety and semantic caching are behind variables that
# default off, and no Redis cache is created. Uses -002 names so it coexists with the minimal
# stack in one self-test run.
locals {
  location           = lookup(var.regions, var.loc, "uksouth")
  rg_name            = "rg-${var.short}-${var.loc}-${terraform.workspace}-002"
  apim_name          = "apim-${var.short}-${var.loc}-${terraform.workspace}-002"
  law_name           = "log-${var.short}-${var.loc}-${terraform.workspace}-002"
  appi_name          = "appi-${var.short}-${var.loc}-${terraform.workspace}-002"
  ais_primary_name   = "ais-${var.short}-${var.loc}-${terraform.workspace}-002"
  ais_secondary_name = "ais-${var.short}-${var.loc}-${terraform.workspace}-003"

  semantic_cache_enabled = var.external_cache_key_vault_secret_id != null

  # Model availability moves; confirm before pinning:
  # az cognitiveservices model list --location uksouth -o table.
  chat_deployment = {
    "gpt-5-mini" = {
      model = { name = "gpt-5-mini", version = "2025-08-07" }
      sku   = { name = "GlobalStandard", capacity = 1 }
    }
  }

  embeddings_deployment = local.semantic_cache_enabled ? {
    "text-embedding-3-small" = {
      model = { name = "text-embedding-3-small", version = "1" }
      sku   = { name = "GlobalStandard", capacity = 1 }
    }
  } : {}
}

module "tags" {
  source  = "libre-devops/tags/azurerm"
  version = "~> 4.0"

  cost_centre     = "1888/67"
  owner           = "craig@craigthacker.dev"
  deployed_branch = var.deployed_branch
  deployed_repo   = var.deployed_repo
}

module "rg" {
  source  = "libre-devops/rg/azurerm"
  version = "~> 5.0"

  resource_groups = [{ name = local.rg_name, location = local.location, tags = module.tags.tags }]
}

module "law" {
  source  = "libre-devops/log-analytics-workspace/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  log_analytics_workspaces = {
    (local.law_name) = {}
  }
}

module "api_management" {
  source  = "libre-devops/api-management/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  api_managements = {
    (local.apim_name) = {
      publisher_name  = "Libre DevOps"
      publisher_email = "craig@craigthacker.dev"
    }
  }
}

# Local authentication is off on the component (the module's default), so the gateway ingests
# with its managed identity, granted Monitoring Metrics Publisher here.
module "application_insights" {
  source  = "libre-devops/application-insights/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  workspace_id = module.law.workspace_ids[local.law_name]

  application_insights = {
    (local.appi_name) = {
      monitoring_publishers = [module.api_management.identity_principal_ids[local.apim_name]]
    }
  }
}

# Two accounts with no fixed cost (pay per token), reachable from the gateway's public IP only.
module "cognitive_account" {
  source  = "libre-devops/cognitive-account/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  cognitive_accounts = {
    (local.ais_primary_name) = {
      kind                          = "AIServices"
      public_network_access_enabled = true
      network_acls = {
        default_action = "Deny"
        ip_rules       = module.api_management.public_ip_addresses[local.apim_name]
      }
      deployments = merge(local.chat_deployment, local.embeddings_deployment)
    }

    (local.ais_secondary_name) = {
      kind                          = "AIServices"
      public_network_access_enabled = true
      network_acls = {
        default_action = "Deny"
        ip_rules       = module.api_management.public_ip_addresses[local.apim_name]
      }
      deployments = local.chat_deployment
    }
  }
}

# Products, subscriptions and the Application Insights logger live in the config module. Each team
# product carries the token limit policy the gateway module renders from team_quotas.
module "api_management_config" {
  source  = "libre-devops/api-management-config/azurerm"
  version = "~> 5.0"

  api_management_id = module.api_management.ids[local.apim_name]

  loggers = {
    app-insights = {
      description = "Gateway telemetry and token metrics to Application Insights."
      resource_id = module.application_insights.ids[local.appi_name]
      application_insights = {
        connection_string  = module.application_insights.connection_strings[local.appi_name]
        identity_client_id = "SystemAssigned"
      }
    }
  }

  products = {
    team-a = {
      display_name       = "Team A"
      description        = "Models for team A: 5,000 tokens a minute per subscription."
      policy_xml_content = module.ai_gateway.product_policy_xml["team-a"]
    }
    team-b = {
      display_name       = "Team B"
      description        = "Models for team B: 200,000 tokens a month across the team."
      policy_xml_content = module.ai_gateway.product_policy_xml["team-b"]
    }
  }

  subscriptions = {
    team-a-app = { display_name = "Team A app", product_key = "team-a" }
    team-b-app = { display_name = "Team B app", product_key = "team-b" }
  }
}

module "ai_gateway" {
  source = "../../"

  api_management_id = module.api_management.ids[local.apim_name]
  principal_id      = module.api_management.identity_principal_ids[local.apim_name]

  application_insights_logger_id = module.api_management_config.logger_ids["app-insights"]

  accounts = {
    primary   = { id = module.cognitive_account.ids[local.ais_primary_name] }
    secondary = { id = module.cognitive_account.ids[local.ais_secondary_name] }
  }

  apis = {
    openai = {
      path        = "openai"
      description = "Azure OpenAI-compatible chat completions for internal teams."

      # The secondary only takes traffic while the primary's circuit breaker is open (a 429).
      backends = {
        primary   = { account = "primary", priority = 1 }
        secondary = { account = "secondary", priority = 2 }
      }

      # Retry a throttled request at once; the pool sends the retry to whichever backend is open.
      retry = { count = 1 }

      token_metric = {
        dimensions        = ["API ID", "Subscription ID", "Backend ID"]
        custom_dimensions = { Team = "@(context.Product != null ? context.Product.Name : \"none\")" }
      }

      # Token counts and model names only; prompts and completions stay out of the logs.
      llm_logging = {}

      content_safety = var.content_safety_enabled ? { account = "primary" } : null

      semantic_cache = local.semantic_cache_enabled ? {
        embeddings_account    = "primary"
        embeddings_deployment = "text-embedding-3-small"
      } : null

      products = {
        team-a = module.api_management_config.product_ids["team-a"]
        team-b = module.api_management_config.product_ids["team-b"]
      }
    }
  }

  team_quotas = {
    team-a = { tokens_per_minute = 5000 }
    team-b = {
      token_quota                   = 200000
      token_quota_period            = "Monthly"
      counter_key                   = "@(context.Product.Id)"
      remaining_quota_tokens_header = "x-ratelimit-remaining-quota-tokens"
    }
  }

  external_cache = local.semantic_cache_enabled ? { key_vault_secret_id = var.external_cache_key_vault_secret_id } : null
}

# LLM usage logs reach Log Analytics (ApiManagementGatewayLlmLog) only through a diagnostic setting
# on the instance with the GatewayLlmLogs category.
module "diagnostic_settings" {
  source  = "libre-devops/diagnostic-settings/azurerm"
  version = "~> 5.0"

  log_analytics_workspace_id     = module.law.workspace_ids[local.law_name]
  log_analytics_destination_type = "Dedicated"

  diagnostic_settings = {
    apim-llm = {
      target_resource_id = module.api_management.ids[local.apim_name]
      enable_all_logs    = false
      enable_all_metrics = false
      enabled_logs       = [{ category = "GatewayLlmLogs" }]
    }
  }
}
```

## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_azapi"></a> [azapi](#requirement\_azapi) | >= 2.7.0, < 3.0.0 |
| <a name="requirement_azurerm"></a> [azurerm](#requirement\_azurerm) | >= 5.0.0, < 6.0.0 |

## Providers

No providers.

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_ai_gateway"></a> [ai\_gateway](#module\_ai\_gateway) | ../../ | n/a |
| <a name="module_api_management"></a> [api\_management](#module\_api\_management) | libre-devops/api-management/azurerm | ~> 5.0 |
| <a name="module_api_management_config"></a> [api\_management\_config](#module\_api\_management\_config) | libre-devops/api-management-config/azurerm | ~> 5.0 |
| <a name="module_application_insights"></a> [application\_insights](#module\_application\_insights) | libre-devops/application-insights/azurerm | ~> 5.0 |
| <a name="module_cognitive_account"></a> [cognitive\_account](#module\_cognitive\_account) | libre-devops/cognitive-account/azurerm | ~> 5.0 |
| <a name="module_diagnostic_settings"></a> [diagnostic\_settings](#module\_diagnostic\_settings) | libre-devops/diagnostic-settings/azurerm | ~> 5.0 |
| <a name="module_law"></a> [law](#module\_law) | libre-devops/log-analytics-workspace/azurerm | ~> 5.0 |
| <a name="module_rg"></a> [rg](#module\_rg) | libre-devops/rg/azurerm | ~> 5.0 |
| <a name="module_tags"></a> [tags](#module\_tags) | libre-devops/tags/azurerm | ~> 4.0 |

## Resources

No resources.

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_content_safety_enabled"></a> [content\_safety\_enabled](#input\_content\_safety\_enabled) | Check prompts with Azure AI Content Safety on the primary account (billed per 1,000 text records checked). | `bool` | `false` | no |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Git branch the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_branch. | `string` | `""` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository URL the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_repo. | `string` | `""` | no |
| <a name="input_external_cache_key_vault_secret_id"></a> [external\_cache\_key\_vault\_secret\_id](#input\_external\_cache\_key\_vault\_secret\_id) | Key Vault secret id holding an Azure Managed Redis (RediSearch) connection string. Set it to turn on semantic caching; the instance's identity needs Key Vault Secrets User on the vault. The example creates no cache, as Redis is the most expensive part of semantic caching. | `string` | `null` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Outfix: short Azure region code used in resource names (for example uks). | `string` | `"uks"` | no |
| <a name="input_regions"></a> [regions](#input\_regions) | Map of short region codes to Azure region slugs. | `map(string)` | <pre>{<br/>  "eus": "eastus",<br/>  "euw": "westeurope",<br/>  "uks": "uksouth",<br/>  "ukw": "ukwest"<br/>}</pre> | no |
| <a name="input_short"></a> [short](#input\_short) | Infix: short product code used in resource names. | `string` | `"ldo"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_api_policy_xml"></a> [api\_policy\_xml](#output\_api\_policy\_xml) | Map of API key to the policy the module applied. |
| <a name="output_gateway_urls"></a> [gateway\_urls](#output\_gateway\_urls) | The gateway base URLs; clients call <gateway URL>/openai. |
| <a name="output_pool_ids"></a> [pool\_ids](#output\_pool\_ids) | Map of API key to its load-balanced pool's resource id. |
| <a name="output_product_policy_xml"></a> [product\_policy\_xml](#output\_product\_policy\_xml) | Map of team to the token limit policy on its product. |
| <a name="output_role_assignment_ids"></a> [role\_assignment\_ids](#output\_role\_assignment\_ids) | The gateway identity's role assignments on the accounts. |
<!-- END_TF_DOCS -->
