# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

# No kubernetes, helm, or kubectl provider block: that is the point of this
# example. With create_kubernetes_resources = false the root module makes no
# call to the Kubernetes API, so none of the three providers it still
# declares in required_providers (versions.tf) ever needs a configuration —
# Terraform downloads them at init but never asks them to do anything. The
# cluster operator installs KEDA and n8n with their own Helm, Argo CD, or
# Flux tooling, configured however that tooling normally is, outside this
# Terraform root. See docs/infrastructure-only.md.

provider "azurerm" {
  storage_use_azuread = true
  partner_id          = var.partner_id == null ? null : lower(var.partner_id)

  # azurerm 5.x registers no resource providers by default. Register the ones
  # this deployment uses, so a fresh subscription behaves as it did on 4.x.
  # Registering an unregistered provider needs the
  # Microsoft.Resources/subscriptions/providers/register/action permission.
  resource_providers_to_register = [
    "Microsoft.Authorization",
    "Microsoft.Cache",
    "Microsoft.Compute",
    "Microsoft.ContainerService",
    "Microsoft.DBforPostgreSQL",
    "Microsoft.KeyVault",
    "Microsoft.ManagedIdentity",
    "Microsoft.Network",
    "Microsoft.Storage",
  ]

  features {
    # Write a resource's ID to state before polling its create to completion.
    # A resource whose create fails on the Azure side (for example an
    # Application Gateway that ends in provisioningState Failed) is then kept
    # as tainted and replaced or destroyed by the next run, instead of being
    # orphaned outside state, where it blocks the next create, the subnet
    # delete, and the resource-group delete. Needs azurerm 4.75.0 or later.
    persist_id_on_create_before_polling_for_completion = true
  }
}
