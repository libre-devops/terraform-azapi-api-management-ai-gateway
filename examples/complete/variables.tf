# Billed extras, off by default so the self-test costs only the instance's hourly rate.
variable "content_safety_enabled" {
  description = "Check prompts with Azure AI Content Safety on the primary account (billed per 1,000 text records checked)."
  type        = bool
  default     = false
}

# Forwarded into the tags module for the DeployedBranch / DeployedRepo tags. The terraform-azure
# action fills these in CI via TF_VAR_deployed_branch / TF_VAR_deployed_repo; empty when run locally.
variable "deployed_branch" {
  description = "Git branch the deployment came from. Auto-filled in CI from TF_VAR_deployed_branch."
  type        = string
  default     = ""
}

variable "deployed_repo" {
  description = "Repository URL the deployment came from. Auto-filled in CI from TF_VAR_deployed_repo."
  type        = string
  default     = ""
}

variable "external_cache_key_vault_secret_id" {
  description = "Key Vault secret id holding an Azure Managed Redis (RediSearch) connection string. Set it to turn on semantic caching; the instance's identity needs Key Vault Secrets User on the vault. The example creates no cache, as Redis is the most expensive part of semantic caching."
  type        = string
  default     = null
}

variable "loc" {
  description = "Outfix: short Azure region code used in resource names (for example uks)."
  type        = string
  default     = "uks"
}

variable "regions" {
  description = "Map of short region codes to Azure region slugs."
  type        = map(string)
  default = {
    uks = "uksouth"
    ukw = "ukwest"
    eus = "eastus"
    euw = "westeurope"
  }
}

variable "short" {
  description = "Infix: short product code used in resource names."
  type        = string
  default     = "ldo"
}
