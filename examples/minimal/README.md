<!--
  Header for the minimal example README. Edit this file, then run `just docs`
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

# Minimal example

One Azure OpenAI-compatible API in front of one AIServices account with a `gpt-5-mini`
deployment, on a Developer-tier instance. The gateway calls the model with its system-assigned
identity, and the account takes traffic from the gateway's public IP only. Every billed extra is
off, so the standing cost is the instance's hourly rate (about £0.05 an hour in UK South); the model
is billed per token. The environment comes from the Terraform workspace (`terraform.workspace`),
not a variable. Run it with `just e2e minimal`, which applies the stack then always destroys it. An
API Management create takes 30 to 45 minutes.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
# Minimal call: one Azure OpenAI-compatible API in front of one model account, on a Developer-tier
# instance (the cheapest tier with every AI gateway policy). The gateway calls the model with its
# system-assigned identity, so the account keeps local (key) auth off; the account takes traffic
# from the gateway's public IP only. Every billed extra is off. The model deployment is pay per
# token (GlobalStandard), so the only standing cost is the instance's hourly rate.
locals {
  location  = lookup(var.regions, var.loc, "uksouth")
  rg_name   = "rg-${var.short}-${var.loc}-${terraform.workspace}-001"
  apim_name = "apim-${var.short}-${var.loc}-${terraform.workspace}-001"
  ais_name  = "ais-${var.short}-${var.loc}-${terraform.workspace}-001"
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

module "cognitive_account" {
  source  = "libre-devops/cognitive-account/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  cognitive_accounts = {
    (local.ais_name) = {
      kind                          = "AIServices"
      public_network_access_enabled = true

      network_acls = {
        default_action = "Deny"
        ip_rules       = module.api_management.public_ip_addresses[local.apim_name]
      }

      # Model availability moves; confirm before pinning:
      # az cognitiveservices model list --location uksouth -o table.
      deployments = {
        "gpt-5-mini" = {
          model = { name = "gpt-5-mini", version = "2025-08-07" }
          sku   = { name = "GlobalStandard", capacity = 1 }
        }
      }
    }
  }
}

module "ai_gateway" {
  source = "../../"

  api_management_id = module.api_management.ids[local.apim_name]
  principal_id      = module.api_management.identity_principal_ids[local.apim_name]

  accounts = {
    models = { id = module.cognitive_account.ids[local.ais_name] }
  }

  apis = {
    openai = {
      path     = "openai"
      backends = { primary = { account = "models" } }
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
| <a name="module_cognitive_account"></a> [cognitive\_account](#module\_cognitive\_account) | libre-devops/cognitive-account/azurerm | ~> 5.0 |
| <a name="module_rg"></a> [rg](#module\_rg) | libre-devops/rg/azurerm | ~> 5.0 |
| <a name="module_tags"></a> [tags](#module\_tags) | libre-devops/tags/azurerm | ~> 4.0 |

## Resources

No resources.

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Git branch the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_branch. | `string` | `""` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository URL the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_repo. | `string` | `""` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Outfix: short Azure region code used in resource names (for example uks). | `string` | `"uks"` | no |
| <a name="input_regions"></a> [regions](#input\_regions) | Map of short region codes to Azure region slugs. | `map(string)` | <pre>{<br/>  "eus": "eastus",<br/>  "euw": "westeurope",<br/>  "uks": "uksouth",<br/>  "ukw": "ukwest"<br/>}</pre> | no |
| <a name="input_short"></a> [short](#input\_short) | Infix: short product code used in resource names. | `string` | `"ldo"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_api_ids"></a> [api\_ids](#output\_api\_ids) | Map of API key to its resource id. |
| <a name="output_api_policy_xml"></a> [api\_policy\_xml](#output\_api\_policy\_xml) | Map of API key to the policy the module applied. |
| <a name="output_gateway_urls"></a> [gateway\_urls](#output\_gateway\_urls) | The gateway base URLs; clients call <gateway URL>/openai. |
<!-- END_TF_DOCS -->
