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
