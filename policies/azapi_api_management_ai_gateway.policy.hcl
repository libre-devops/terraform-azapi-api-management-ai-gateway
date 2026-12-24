# The secure defaults of what this module writes with azapi_resource. In an HCP Terraform or Terraform
# Enterprise policy set they check every Microsoft.ApiManagement/service/apis/diagnostics and
# Microsoft.ApiManagement/service/backends written with azapi_resource, whichever module it comes from.
policy {
  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = ">= 2.7.0, < 3.0.0"
    }
  }
}

resource_policy "azapi_resource" "api_management_diagnostic_model_messages_not_logged" {
  enforcement_level = "advisory"

  # Azure compares resource types without case.
  filter = core::startswith(core::lower(attrs.type), "microsoft.apimanagement/service/apis/diagnostics@")

  locals {
    # Left out, no prompt or completion is logged.
    prompts     = core::try(attrs.body.properties.largeLanguageModel.requests.messages, null)
    completions = core::try(attrs.body.properties.largeLanguageModel.responses.messages, null)
  }

  enforce {
    condition     = core::alltrue([local.prompts == null, local.completions == null])
    error_message = "Leave messages out of requests and responses in largeLanguageModel (prompts and completions set to false in llm_logging in the Libre DevOps module), because they can carry secrets and personal data. Ignore this if you log them on purpose and control who can read the logs."
  }
}

resource_policy "azapi_resource" "api_management_backend_certificate_checked" {
  enforcement_level = "advisory"

  filter = core::startswith(core::lower(attrs.type), "microsoft.apimanagement/service/backends@")

  locals {
    # Left out, Azure checks both.
    chain = core::try(attrs.body.properties.tls.validateCertificateChain, null)
    name  = core::try(attrs.body.properties.tls.validateCertificateName, null)
  }

  enforce {
    condition     = core::alltrue([for check in [local.chain, local.name] : check == null || check == true])
    error_message = "Set validateCertificateChain and validateCertificateName to true in tls, so that the gateway sends requests only to the real backend. Ignore this if the backend has a self-signed certificate."
  }
}
