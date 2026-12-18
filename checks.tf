# check blocks run after every plan and apply and warn, without blocking, when an invariant does not
# hold. Hard failures are the variable validations instead. These read only values known at plan, so
# they never turn into "known after apply" warnings in a caller's plan or tests.

# A pool only sends traffic to a lower priority once every backend above it has tripped its circuit
# breaker. With priorities but no circuit breaker, the lower priorities are never used.
check "priority_pools_have_circuit_breakers" {
  assert {
    condition = alltrue([
      for api in values(var.apis) :
      length(api.backends) < 2 || api.circuit_breaker.enabled || length(distinct([for b in values(api.backends) : b.priority])) < 2
    ])
    error_message = "An API pools backends at different priorities without a circuit_breaker, so the lower priorities never receive traffic (advisory)."
  }
}

# Semantic caching stores and looks up responses in the instance's external cache; without one it has
# nowhere to keep them.
check "semantic_cache_has_an_external_cache" {
  assert {
    condition     = var.external_cache != null || alltrue([for api in values(var.apis) : api.semantic_cache == null])
    error_message = "An API sets semantic_cache but external_cache is unset. Ignore this if the instance has an external Redis cache with RediSearch configured elsewhere (advisory)."
  }
}
