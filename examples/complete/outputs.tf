output "api_policy_xml" {
  description = "Map of API key to the policy the module applied."
  value       = module.ai_gateway.api_policy_xml
}

output "gateway_urls" {
  description = "The gateway base URLs; clients call <gateway URL>/openai."
  value       = module.api_management.gateway_urls
}

output "pool_ids" {
  description = "Map of API key to its load-balanced pool's resource id."
  value       = module.ai_gateway.pool_ids
}

output "product_policy_xml" {
  description = "Map of team to the token limit policy on its product."
  value       = module.ai_gateway.product_policy_xml
}

output "role_assignment_ids" {
  description = "The gateway identity's role assignments on the accounts."
  value       = module.ai_gateway.role_assignment_ids
}
