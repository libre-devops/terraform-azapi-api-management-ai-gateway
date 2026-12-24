policytest {
  targets = ["azapi_api_management_ai_gateway.policy.hcl"]
}

locals {
  diagnostic = "Microsoft.ApiManagement/service/apis/diagnostics@2024-06-01-preview"
  backend    = "Microsoft.ApiManagement/service/backends@2024-05-01"
}

# What the module builds for llm_logging with nothing set in it.
resource "azapi_resource" "usage_only" {
  attrs = {
    type = local.diagnostic
    body = {
      properties = {
        alwaysLog          = "allErrors"
        logClientIp        = false
        verbosity          = "error"
        sampling           = { samplingType = "fixed", percentage = 100 }
        largeLanguageModel = { logs = "enabled" }
      }
    }
  }
}

# A diagnostic for an ordinary API says nothing about models.
resource "azapi_resource" "no_model_logging" {
  attrs = {
    type = local.diagnostic
    body = { properties = { verbosity = "error" } }
  }
}

resource "azapi_resource" "messages_null" {
  attrs = {
    type = local.diagnostic
    body = {
      properties = {
        largeLanguageModel = {
          logs      = "enabled"
          requests  = { messages = null }
          responses = { messages = null }
        }
      }
    }
  }
}

resource "azapi_resource" "prompts_logged" {
  expect_failure = true
  attrs = {
    type = local.diagnostic
    body = {
      properties = {
        largeLanguageModel = {
          logs     = "enabled"
          requests = { messages = "all", maxSizeInBytes = 32768 }
        }
      }
    }
  }
}

resource "azapi_resource" "completions_logged" {
  expect_failure = true
  attrs = {
    type = local.diagnostic
    body = {
      properties = {
        largeLanguageModel = {
          logs      = "enabled"
          responses = { messages = "all", maxSizeInBytes = 32768 }
        }
      }
    }
  }
}

# Azure takes the type in any case, and so does the policy.
resource "azapi_resource" "diagnostic_type_in_lower_case" {
  expect_failure = true
  attrs = {
    type = "microsoft.apimanagement/service/apis/diagnostics@2024-06-01-preview"
    body = { properties = { largeLanguageModel = { requests = { messages = "all" } } } }
  }
}

# What the module builds for the content safety and embeddings backends.
resource "azapi_resource" "identity_backend" {
  attrs = {
    type = local.backend
    body = {
      properties = {
        url         = "https://example.cognitiveservices.azure.com"
        protocol    = "http"
        tls         = { validateCertificateChain = true, validateCertificateName = true }
        credentials = { managedIdentity = { resource = "https://cognitiveservices.azure.com" } }
      }
    }
  }
}

# What the module builds for a pool: the certificate checks belong to the backends in it.
resource "azapi_resource" "pool" {
  attrs = {
    type = local.backend
    body = { properties = { type = "Pool", pool = { services = [{ priority = 1, weight = 1 }] } } }
  }
}

resource "azapi_resource" "chain_not_checked" {
  expect_failure = true
  attrs = {
    type = local.backend
    body = { properties = { tls = { validateCertificateChain = false, validateCertificateName = true } } }
  }
}

resource "azapi_resource" "name_not_checked" {
  expect_failure = true
  attrs = {
    type = local.backend
    body = { properties = { tls = { validateCertificateChain = true, validateCertificateName = false } } }
  }
}

resource "azapi_resource" "backend_type_in_lower_case" {
  expect_failure = true
  attrs = {
    type = "microsoft.apimanagement/service/backends@2024-05-01"
    body = { properties = { tls = { validateCertificateChain = false } } }
  }
}

# Other azapi resources are left alone, whatever their body says.
resource "azapi_resource" "something_else" {
  attrs = {
    type = "Microsoft.Example/things@2024-05-01"
    body = {
      properties = {
        largeLanguageModel = { requests = { messages = "all" } }
        tls                = { validateCertificateChain = false }
      }
    }
  }
}
