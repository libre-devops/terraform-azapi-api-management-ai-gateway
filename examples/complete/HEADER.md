<!--
  Header for the complete example README. Edit this file, then run `just docs`
  (or ./Sort-LdoTerraform.ps1 -IncludeExamples) to regenerate the section between the markers.
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Complete example

Two AIServices accounts in a priority pool (the second takes traffic only while the first is
throttled), retry, token metrics to Application Insights, usage logging (no prompts or completions)
to Log Analytics through a `GatewayLlmLogs` diagnostic setting, and two team products whose token
limits the module renders for the api-management-config module. Content safety
(`content_safety_enabled`) and semantic caching (`external_cache_key_vault_secret_id`) default
off, and no Redis cache is created, so without traffic the standing cost is the Developer
instance's hourly rate. The environment comes from the Terraform workspace
(`terraform.workspace`), not a variable. Run it with `just e2e complete`, which applies the stack
then always destroys it. An API Management create takes 30 to 45 minutes.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
