terraform {
  required_version = ">= 1.17.0, < 2.0.0"

  required_providers {
    # 2.7.0 is the first release whose embedded schema accepts a Pool backend (type Pool, no url or
    # protocol) at backend_api_version 2024-05-01; 2.6.1 refuses it. It also knows
    # diagnostic_api_version 2024-06-01-preview. The tests are run against exactly this version to
    # prove it.
    azapi = {
      source  = "Azure/azapi"
      version = ">= 2.7.0, < 3.0.0"
    }
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.0.0, < 6.0.0"
    }
  }
}
