output "api_ids" {
  description = "Map of API key to its resource id."
  value       = { for k, r in azurerm_api_management_api.this : k => r.id }
}

output "api_names" {
  description = "Map of API key to its name on the instance."
  value       = { for k, r in azurerm_api_management_api.this : k => r.name }
}

output "api_paths" {
  description = "Map of API key to its path: clients call <gateway URL>/<path>."
  value       = { for k, r in azurerm_api_management_api.this : k => r.path }
}

output "api_policy_xml" {
  description = "Map of API key to the policy XML the module rendered and applied, for review."
  value       = local.api_policies
}

output "backend_ids" {
  description = "Map of \"api/backend\" key to the model backend's resource id."
  value       = { for k, r in azurerm_api_management_backend.this : k => r.id }
}

output "backend_names" {
  description = "Map of API key to the backend its policy routes to: the pool when the API has more than one backend, otherwise the single model backend. Use it in set-backend-service in your own policies."
  value       = local.backend_names
}

output "content_safety_backend_ids" {
  description = "Map of API key to its content safety backend's resource id, for APIs that set content_safety."
  value       = { for k, r in azapi_resource.identity_backend : split("/", k)[0] => r.id if endswith(k, "/content-safety") }
}

output "embeddings_backend_ids" {
  description = "Map of API key to its embeddings backend's resource id, for APIs that set semantic_cache."
  value       = { for k, r in azapi_resource.identity_backend : split("/", k)[0] => r.id if endswith(k, "/embeddings") }
}

output "external_cache_id" {
  description = "Resource id of the external cache, or null when external_cache is unset."
  value       = try(one(values(azurerm_api_management_redis_cache.this)).id, null)
}

output "llm_diagnostic_ids" {
  description = "Map of API key to its Azure Monitor (LLM logging) diagnostic's resource id, for APIs that set llm_logging."
  value       = { for k, r in azapi_resource.llm_diagnostic : k => r.id }
}

output "metrics_diagnostic_ids" {
  description = "Map of API key to its Application Insights (token metrics) diagnostic's resource id, for APIs that set token_metric."
  value       = { for k, r in azurerm_api_management_api_diagnostic.this : k => r.id }
}

output "pool_ids" {
  description = "Map of API key to its load-balanced pool's resource id, for APIs with more than one backend."
  value       = { for k, r in azapi_resource.pool : k => r.id }
}

output "product_policy_xml" {
  description = "Map of team to its llm-token-limit product policy XML, for the api-management-config module's products[*].policy_xml_content."
  value       = local.product_policies
}

output "role_assignment_ids" {
  description = "Map of \"account/role\" key to the role assignment's resource id."
  value       = { for k, r in azurerm_role_assignment.this : k => r.id }
}
