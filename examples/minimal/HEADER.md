<!--
  Header for the minimal example README. Edit this file, then run `just docs`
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

# Minimal example

One Azure OpenAI-compatible API in front of one AIServices account with a `gpt-5-mini`
deployment, on a Developer-tier instance. The gateway calls the model with its system-assigned
identity, and the account takes traffic from the gateway's public IP only. Every billed extra is
off, so the standing cost is the instance's hourly rate (about £0.05 an hour in UK South); the model
is billed per token. The environment comes from the Terraform workspace (`terraform.workspace`),
not a variable. Run it with `just e2e minimal`, which applies the stack then always destroys it. An
API Management create takes 30 to 45 minutes.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
