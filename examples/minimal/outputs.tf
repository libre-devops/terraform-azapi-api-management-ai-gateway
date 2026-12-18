output "api_ids" {
  description = "Map of API key to its resource id."
  value       = module.ai_gateway.api_ids
}

output "api_policy_xml" {
  description = "Map of API key to the policy the module applied."
  value       = module.ai_gateway.api_policy_xml
}

output "gateway_urls" {
  description = "The gateway base URLs; clients call <gateway URL>/openai."
  value       = module.api_management.gateway_urls
}
