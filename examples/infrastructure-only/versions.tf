# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

terraform {
  required_version = ">= 1.13"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.5.0, < 6.0.0"
    }
    # The root module's required_providers always declares kubernetes, helm,
    # and kubectl (versions.tf), so this example must too even though it
    # configures none of the three below: with create_kubernetes_resources =
    # false every kubernetes_*, helm_release, and kubectl_manifest resource
    # has zero instances, so Terraform never needs a working provider
    # configuration for any of them. The unconfigured-provider proof is a
    # manual check, not a committed test — see task 6 in
    # openspec/changes/add-infrastructure-only-mode/ (repository root).
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = ">= 1.14"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.14"
    }
  }
}
