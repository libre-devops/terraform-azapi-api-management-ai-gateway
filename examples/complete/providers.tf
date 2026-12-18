provider "azurerm" {
  features {
    api_management {
      # A destroyed instance soft-deletes and its name collides on recreate; the CI self-test
      # applies and destroys the same names repeatedly, so destroy means purge here.
      purge_soft_delete_on_destroy = true
      recover_soft_deleted         = true
    }

    cognitive_account {
      # A deleted account soft-deletes and holds its custom subdomain; purge so the next run can
      # reuse the name.
      purge_soft_delete_on_destroy = true
    }
  }

  storage_use_azuread = true
  use_oidc            = true

  # azurerm 5 registers no resource providers by default: list the ones this example uses.
  resource_providers_to_register = [
    "Microsoft.ApiManagement",
    "Microsoft.CognitiveServices",
    "Microsoft.Insights",
    "Microsoft.OperationalInsights",
  ]
}

# azapi creates the parts azurerm has no resource for (pools, managed identity backends, LLM
# logging). It uses the same OIDC login as azurerm.
provider "azapi" {
  use_oidc = true
}
