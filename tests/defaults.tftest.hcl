# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

# Plan-time tests for the root module's contract skeleton
# (align-azure-with-aws-capabilities, section 1). Asserts on the
# naming/networking locals and variable-validation surface section 1
# establishes; subsequent sections (2 onward) add resource-specific
# assertions as AKS, PostgreSQL, Redis, Storage, and the Kubernetes/Helm
# controllers move into root concern files.
#
# Run: terraform test
#   (from the repo root. No Azure/Kubernetes credentials needed — every
#    provider this module declares is mocked so `terraform init` /
#    `terraform test` succeed without an azurerm/kubernetes/helm backend.)

mock_provider "azurerm" {}
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "random" {}
mock_provider "time" {}
mock_provider "kubectl" {}

variables {
  location                       = "eastus"
  resource_group_name            = "n8ntest-rg"
  friendly_name_prefix           = "n8ntest"
  common_tags                    = { Environment = "test" }
  vnet_id                        = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet"
  aks_subnet_id                  = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/aks"
  postgres_subnet_id             = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/postgres"
  redis_subnet_id                = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/redis"
  appgw_subnet_id                = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/appgw"
  private_endpoint_subnet_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/pe"
  n8n_domain                     = "n8n.example.com"
  app_gateway_tls_cert_secret_id = "https://n8ntest-shared-kv.vault.azure.net/secrets/n8n-tls-cert/abc123"
  n8n_license_key                = "test-license-key-value"
}

# ── Baseline plan: naming locals + tag merge ────────────────────────────────

run "skeleton_plans_clean_with_defaults" {
  command = plan

  assert {
    condition     = local.cluster_name == "${var.friendly_name_prefix}-aks"
    error_message = "local.cluster_name must be '<friendly_name_prefix>-aks'."
  }

  assert {
    condition     = local.postgres_server_name == "${var.friendly_name_prefix}-postgres"
    error_message = "local.postgres_server_name must be '<friendly_name_prefix>-postgres'."
  }

  assert {
    condition     = local.redis_name == "${var.friendly_name_prefix}-redis"
    error_message = "local.redis_name must be '<friendly_name_prefix>-redis'."
  }

  assert {
    condition     = local.storage_account_name == substr("${var.friendly_name_prefix}n8nfiles", 0, 24)
    error_message = "local.storage_account_name must be the substr-truncated '<friendly_name_prefix>n8nfiles' (Storage Account names cap at 24 chars, alnum-lowercase)."
  }

  assert {
    condition     = local.n8n_namespace == "n8n"
    error_message = "local.n8n_namespace must be 'n8n'."
  }

  assert {
    condition     = local.common_tags["ManagedBy"] == "terraform"
    error_message = "local.common_tags must always include ManagedBy = 'terraform'."
  }

  assert {
    condition     = local.common_tags["Project"] == "n8n"
    error_message = "local.common_tags must always include Project = 'n8n'."
  }

  assert {
    condition     = local.common_tags["Environment"] == "test"
    error_message = "local.common_tags must merge caller-supplied var.common_tags on top of the built-ins."
  }

}

# create_kubernetes_resources defaults to true: the n8n Helm release must
# exist exactly once, and the values it receives must be byte-identical to
# the n8n_helm_values output (design.md decision 3; add-infrastructure-only-mode
# section 2.4). External database and Redis endpoints keep every value in
# the comparison known at plan, matching terraform-aws-n8n's #217 equivalent
# (nonsensitive() the output, because it is sensitive; the local itself is
# not, so the asymmetry is deliberate).
run "default_path_helm_values_match_release" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = length(helm_release.n8n) == 1
    error_message = "helm_release.n8n must have exactly one instance when create_kubernetes_resources = true (the default)."
  }

  assert {
    condition     = local.n8n_helm_values == helm_release.n8n[0].values[0]
    error_message = "local.n8n_helm_values (and therefore the n8n_helm_values output) must be byte-identical to the values helm_release.n8n[0] actually receives on the default path."
  }
}

# ── Required-input rejection (fails at the variable boundary) ───────────────

run "rejects_malformed_location" {
  command = plan

  variables {
    location = "East US"
  }

  expect_failures = [
    var.location,
  ]
}

run "rejects_malformed_resource_group_name" {
  command = plan

  variables {
    resource_group_name = ""
  }

  expect_failures = [
    var.resource_group_name,
  ]
}

run "rejects_malformed_friendly_name_prefix" {
  command = plan

  variables {
    friendly_name_prefix = "TooLongPrefixValue"
  }

  expect_failures = [
    var.friendly_name_prefix,
  ]
}

# ── Resource-ID validation (single-module-deployment spec: "Reject an
#    invalid subnet identifier") ────────────────────────────────────────────

run "rejects_malformed_vnet_id" {
  command = plan

  variables {
    vnet_id = "not-a-resource-id"
  }

  expect_failures = [
    var.vnet_id,
  ]
}

run "rejects_malformed_aks_subnet_id" {
  command = plan

  variables {
    aks_subnet_id = "not-a-subnet-id"
  }

  expect_failures = [
    var.aks_subnet_id,
  ]
}

run "rejects_malformed_postgres_subnet_id" {
  command = plan

  variables {
    postgres_subnet_id = "not-a-subnet-id"
  }

  expect_failures = [
    var.postgres_subnet_id,
  ]
}

run "rejects_malformed_redis_subnet_id" {
  command = plan

  variables {
    redis_subnet_id = "not-a-subnet-id"
  }

  expect_failures = [
    var.redis_subnet_id,
  ]
}

run "rejects_malformed_appgw_subnet_id" {
  command = plan

  variables {
    appgw_subnet_id = "not-a-subnet-id"
  }

  expect_failures = [
    var.appgw_subnet_id,
  ]
}

run "rejects_malformed_private_endpoint_subnet_id" {
  command = plan

  variables {
    private_endpoint_subnet_id = "not-a-subnet-id"
  }

  expect_failures = [
    var.private_endpoint_subnet_id,
  ]
}

# ── Domain, certificate, and license inputs ─────────────────────────────────

run "rejects_malformed_n8n_domain" {
  command = plan

  variables {
    n8n_domain = "not a domain"
  }

  expect_failures = [
    var.n8n_domain,
  ]
}

run "rejects_malformed_app_gateway_tls_cert_secret_id" {
  command = plan

  variables {
    app_gateway_tls_cert_secret_id = "https://example.com/not-a-key-vault-secret"
  }

  expect_failures = [
    var.app_gateway_tls_cert_secret_id,
  ]
}

run "rejects_keyvault_role_assignment_without_keyvault_id" {
  command = plan

  variables {
    app_gateway_keyvault_role_assignment_enabled = true
  }

  expect_failures = [
    var.app_gateway_keyvault_id,
  ]
}

run "rejects_malformed_app_gateway_keyvault_id" {
  command = plan

  variables {
    app_gateway_keyvault_id = "not-a-keyvault-id"
  }

  expect_failures = [
    var.app_gateway_keyvault_id,
  ]
}

run "rejects_empty_n8n_license_key" {
  command = plan

  variables {
    n8n_license_key = ""
  }

  expect_failures = [
    var.n8n_license_key,
  ]
}

run "rejects_placeholder_n8n_license_key" {
  command = plan

  variables {
    n8n_license_key = "REPLACE_ME_WITH_YOUR_N8N_LICENSE_KEY"
  }

  expect_failures = [
    var.n8n_license_key,
  ]
}

# ── AKS and identity foundation (align-azure-with-aws-capabilities section 2) ─

run "aks_cluster_resources_in_plan" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].name == local.cluster_name
    error_message = "AKS cluster name must equal local.cluster_name."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].kubernetes_version == "1.36"
    error_message = "AKS cluster kubernetes_version must default to \"1.36\" (var.aks_kubernetes_version's default; keep check.aks_tuning_requires_module_managed_aks in step)."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].oidc_issuer_enabled == true
    error_message = "AKS cluster must have the OIDC issuer enabled (required for n8n workload identity federation)."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].node_provisioning_profile[0].mode == "Manual"
    error_message = "AKS cluster must send node_provisioning_profile mode Manual (required since azurerm 5.0) so the two declared node pools stay the only capacity."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].workload_identity_enabled == true
    error_message = "AKS cluster must have workload identity enabled."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].identity[0].type == "SystemAssigned"
    error_message = "AKS cluster identity must be SystemAssigned."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].vm_size == var.aks_node_vm_size
    error_message = "default_node_pool.vm_size must equal var.aks_node_vm_size."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].vnet_subnet_id == var.aks_subnet_id
    error_message = "default_node_pool.vnet_subnet_id must equal var.aks_subnet_id."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].min_count == var.aks_node_count_min
    error_message = "default_node_pool.min_count must equal var.aks_node_count_min."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].max_count == var.aks_node_count_max
    error_message = "default_node_pool.max_count must equal var.aks_node_count_max."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].zones == toset(var.aks_availability_zones)
    error_message = "default_node_pool.zones must equal var.aks_availability_zones (default [\"1\", \"2\", \"3\"])."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].temporary_name_for_rotation == "systemtemp"
    error_message = "The default AKS pool must declare a temporary rotation name so callers can update VM size, zones, or other rotation-required properties."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].only_critical_addons_enabled == false
    error_message = "default_node_pool.only_critical_addons_enabled must default to false so n8n, KEDA, and the Redis exporter keep scheduling on the system pool unless the caller opts in."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].upgrade_settings[0].max_surge == var.aks_node_upgrade_max_surge
    error_message = "default_node_pool.upgrade_settings.max_surge must equal var.aks_node_upgrade_max_surge (default \"10%\")."
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n[0].api_server_access_profile) == 0
    error_message = "api_server_access_profile block must be omitted when var.aks_api_authorized_ip_ranges is empty (the default) so the AKS API server keeps its default access profile."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].sku_tier == "Free"
    error_message = "AKS cluster sku_tier must default to \"Free\" (var.aks_sku_tier's default) to keep current behavior."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].tags["ManagedBy"] == "terraform" &&
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].tags["Project"] == "n8n" &&
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].tags["Environment"] == "test" &&
      endswith(azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].tags["Name"], "-aks-system")
    )
    error_message = "The system (default) node pool must carry local.common_tags and a Name tag, because AKS does not copy the cluster's tags onto its VM scale set."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster_node_pool.n8n_user[0].tags["ManagedBy"] == "terraform" &&
      azurerm_kubernetes_cluster_node_pool.n8n_user[0].tags["Environment"] == "test" &&
      endswith(azurerm_kubernetes_cluster_node_pool.n8n_user[0].tags["Name"], "-aks-user")
    )
    error_message = "The n8nuser node pool must carry local.common_tags and a Name tag."
  }

  assert {
    condition     = azurerm_kubernetes_cluster_node_pool.n8n_user[0].name == "n8nuser"
    error_message = "n8n_user node pool name must be 'n8nuser'."
  }

  assert {
    condition     = azurerm_kubernetes_cluster_node_pool.n8n_user[0].temporary_name_for_rotation == "n8nusrtemp"
    error_message = "The user AKS pool must declare a temporary rotation name distinct from the system pool's 'systemtemp' so callers can update disk size or other rotation-required properties."
  }

  # os_disk_size_gb and os_disk_type are optional+computed on both node-pool
  # resources: the mock azurerm provider assigns them a placeholder computed
  # value even when var.aks_node_os_disk_size_gb is null and the attribute is
  # absent from config, so their default-path value isn't plan-time
  # assertable here. The explicit-override run below
  # (renders_valid_aks_node_os_disk_size_gb) proves the value is config-driven
  # (known at plan) whenever the variable is set, which is the behavior this
  # port changes; os_disk_type is asserted unchanged there instead.

  assert {
    condition     = azurerm_user_assigned_identity.n8n_workload.name == "${var.friendly_name_prefix}-n8n-workload"
    error_message = "n8n_workload UAMI name must embed friendly_name_prefix."
  }

  assert {
    condition     = azurerm_federated_identity_credential.n8n_workload.subject == "system:serviceaccount:${local.n8n_namespace}:n8n-enterprise"
    error_message = "n8n_workload federated identity credential subject must target the n8n namespace + chart service-account name."
  }

  # ── time_sleep.aks_api_warmup ──────────────────────────────────────────
  assert {
    condition     = time_sleep.aks_api_warmup[0].create_duration == "${var.aks_api_warmup_seconds}s"
    error_message = "time_sleep.aks_api_warmup[0].create_duration must equal '${var.aks_api_warmup_seconds}s' (the var.aks_api_warmup_seconds knob)."
  }

  assert {
    condition     = time_sleep.aks_api_warmup[0].create_duration == "90s"
    error_message = "time_sleep.aks_api_warmup[0].create_duration default must be 90s."
  }

  # ── AKS network/identity hardening defaults (issue #28) ────────────────
  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].private_cluster_enabled == false
    error_message = "private_cluster_enabled must default to false (the current publicly reachable API server)."
  }

  # private_dns_zone_id is optional+computed on the mock azurerm provider, so
  # explicitly passing null in config still plans as unknown here (the same
  # issue the os_disk_size_gb comment above documents). The explicit-override
  # runs below (aks_private_cluster_with_system_dns_zone_keeps_system_assigned_identity,
  # aks_byo_private_dns_zone_switches_identity_and_grants_role) prove the
  # value is config-driven whenever the variable is set.

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].local_account_disabled == false
    error_message = "local_account_disabled must default to false, preserving the local-account admin credential aks_kube_config exposes."
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n[0].azure_active_directory_role_based_access_control) == 0
    error_message = "azure_active_directory_role_based_access_control block must be omitted when var.aks_entra_rbac is null (the default)."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].network_profile[0].outbound_type == "loadBalancer"
    error_message = "network_profile.outbound_type must default to \"loadBalancer\"."
  }

  # network_policy is optional+computed on the mock azurerm provider, same
  # caveat as private_dns_zone_id above; renders_cilium_network_policy_with_matching_data_plane
  # and renders_azure_network_policy_keeps_azure_data_plane below prove it is
  # config-driven whenever the variable is set.

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].network_profile[0].network_data_plane == "azure"
    error_message = "network_profile.network_data_plane must default to \"azure\"."
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.aks_cluster) == 0
    error_message = "azurerm_user_assigned_identity.aks_cluster must not exist unless aks_private_dns_zone_id names a caller-owned zone."
  }

  assert {
    condition     = length(azurerm_role_assignment.aks_private_dns_zone_contributor) == 0
    error_message = "azurerm_role_assignment.aks_private_dns_zone_contributor must not exist by default."
  }

  assert {
    condition     = length(azurerm_role_assignment.aks_cluster_vnet_network_contributor) == 0
    error_message = "azurerm_role_assignment.aks_cluster_vnet_network_contributor must not exist by default."
  }

  # ── AKS platform-initiated upgrades (issue #95) ──────────────────────────
  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].automatic_upgrade_channel == null
    error_message = "automatic_upgrade_channel must be omitted (null) by default (var.aks_automatic_upgrade_channel's default)."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].node_os_upgrade_channel == null
    error_message = "node_os_upgrade_channel must be omitted (null) by default (var.aks_node_os_upgrade_channel's default); Azure applies its own \"NodeImage\" default server-side."
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n[0].maintenance_window_auto_upgrade) == 0
    error_message = "maintenance_window_auto_upgrade block must be omitted by default (var.aks_maintenance_window_auto_upgrade's default null)."
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os) == 0
    error_message = "maintenance_window_node_os block must be omitted by default (var.aks_maintenance_window_node_os's default null)."
  }
}

# ── AKS node pool Kubernetes version (issue #85) ─────────────────────────────
# orchestrator_version is Optional+Computed on both pools. The overrides below
# stand in for an existing cluster whose pools report 1.35.8: a configured
# version replaces that value in the plan, an unset one keeps it. Without
# override_during = plan the unset attribute is unknown at plan time.

run "aks_node_pools_follow_the_cluster_version_by_default" {
  command = plan

  variables {
    create_ingress = false
  }

  override_resource {
    target          = azurerm_kubernetes_cluster.n8n[0]
    override_during = plan
    values = {
      id                = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ContainerService/managedClusters/n8ntest-aks"
      default_node_pool = { orchestrator_version = "1.35.8" }
    }
  }

  override_resource {
    target          = azurerm_kubernetes_cluster_node_pool.n8n_user[0]
    override_during = plan
    values          = { orchestrator_version = "1.35.8" }
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].orchestrator_version == "1.36"
    error_message = "The system pool's orchestrator_version must follow aks_kubernetes_version (\"1.36\") by default."
  }

  assert {
    condition     = azurerm_kubernetes_cluster_node_pool.n8n_user[0].orchestrator_version == "1.36"
    error_message = "The n8nuser pool's orchestrator_version must follow aks_kubernetes_version (\"1.36\") by default."
  }
}

run "aks_node_pools_take_the_cluster_version_verbatim" {
  command = plan

  variables {
    create_ingress         = false
    aks_kubernetes_version = "1.36.5"
  }

  override_resource {
    target          = azurerm_kubernetes_cluster.n8n[0]
    override_during = plan
    values = {
      id                = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ContainerService/managedClusters/n8ntest-aks"
      default_node_pool = { orchestrator_version = "1.36" }
    }
  }

  override_resource {
    target          = azurerm_kubernetes_cluster_node_pool.n8n_user[0]
    override_during = plan
    values          = { orchestrator_version = "1.36" }
  }

  # A patch pin reaches both pools unchanged, and a minor alias stays an alias
  # (the default run above): the module never resolves or truncates it.
  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].kubernetes_version == "1.36.5" &&
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].orchestrator_version == "1.36.5" &&
      azurerm_kubernetes_cluster_node_pool.n8n_user[0].orchestrator_version == "1.36.5"
    )
    error_message = "Both pools must receive aks_kubernetes_version verbatim (\"1.36.5\"), matching the control plane."
  }
}

run "aks_node_pools_keep_their_version_when_not_following" {
  command = plan

  variables {
    create_ingress                        = false
    aks_node_pools_follow_cluster_version = false
  }

  override_resource {
    target          = azurerm_kubernetes_cluster.n8n[0]
    override_during = plan
    values = {
      id                = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ContainerService/managedClusters/n8ntest-aks"
      default_node_pool = { orchestrator_version = "1.35.8" }
    }
  }

  override_resource {
    target          = azurerm_kubernetes_cluster_node_pool.n8n_user[0]
    override_during = plan
    values          = { orchestrator_version = "1.35.8" }
  }

  assert {
    condition     = local.aks_node_pool_orchestrator_version == null
    error_message = "With aks_node_pools_follow_cluster_version = false the module must leave orchestrator_version unset on both pools."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].kubernetes_version == "1.36" &&
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].orchestrator_version == "1.35.8" &&
      azurerm_kubernetes_cluster_node_pool.n8n_user[0].orchestrator_version == "1.35.8"
    )
    error_message = "With aks_node_pools_follow_cluster_version = false only the control plane follows aks_kubernetes_version; both pools must keep the version Azure reports."
  }
}

run "warns_when_aks_node_pools_follow_cluster_version_is_inert_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_node_pools_follow_cluster_version        = false
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n) == 0 && length(azurerm_kubernetes_cluster_node_pool.n8n_user) == 0
    error_message = "create_aks = false must manage no cluster or node pool, so the node pool version setting has nothing to act on."
  }

  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

# ── AKS platform-initiated upgrades (issue #95) ───────────────────────────

run "warns_when_new_aks_upgrade_inputs_are_inert_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_automatic_upgrade_channel                = "patch"
    aks_node_os_upgrade_channel                  = "SecurityPatch"
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
    }
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
    }
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n) == 0
    error_message = "create_aks = false must manage no cluster, so the new upgrade-channel/maintenance-window inputs have nothing to act on."
  }

  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

run "renders_valid_aks_automatic_upgrade_channel" {
  command = plan

  variables {
    create_ingress                = false
    aks_automatic_upgrade_channel = "stable"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].automatic_upgrade_channel == "stable"
    error_message = "automatic_upgrade_channel must render the caller-supplied aks_automatic_upgrade_channel value."
  }
}

run "rejects_invalid_aks_automatic_upgrade_channel" {
  command = plan

  variables {
    aks_automatic_upgrade_channel = "fast"
  }

  expect_failures = [
    var.aks_automatic_upgrade_channel,
  ]
}

run "rejects_aks_automatic_upgrade_channel_with_pinned_exact_patch" {
  command = plan

  variables {
    aks_automatic_upgrade_channel = "patch"
    aks_kubernetes_version        = "1.36.5"
  }

  expect_failures = [
    var.aks_automatic_upgrade_channel,
  ]
}

run "rejects_aks_automatic_upgrade_channel_stable_with_pinned_exact_patch" {
  command = plan

  variables {
    aks_automatic_upgrade_channel = "stable"
    aks_kubernetes_version        = "1.36.5"
  }

  expect_failures = [
    var.aks_automatic_upgrade_channel,
  ]
}

run "rejects_aks_automatic_upgrade_channel_rapid_with_pinned_exact_patch" {
  command = plan

  variables {
    aks_automatic_upgrade_channel = "rapid"
    aks_kubernetes_version        = "1.36.5"
  }

  expect_failures = [
    var.aks_automatic_upgrade_channel,
  ]
}

run "accepts_aks_node_image_channel_with_pinned_exact_patch" {
  command = plan

  variables {
    create_ingress                = false
    aks_automatic_upgrade_channel = "node-image"
    aks_node_os_upgrade_channel   = "NodeImage"
    aks_kubernetes_version        = "1.36.5"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].automatic_upgrade_channel == "node-image" && azurerm_kubernetes_cluster.n8n[0].kubernetes_version == "1.36.5"
    error_message = "aks_automatic_upgrade_channel = \"node-image\" must accept an exact patch pin: that channel never moves kubernetes_version, so the minor-alias requirement does not apply to it."
  }
}

run "renders_valid_aks_node_os_upgrade_channel" {
  command = plan

  variables {
    create_ingress              = false
    aks_node_os_upgrade_channel = "SecurityPatch"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].node_os_upgrade_channel == "SecurityPatch"
    error_message = "node_os_upgrade_channel must render the caller-supplied aks_node_os_upgrade_channel value."
  }
}

run "rejects_invalid_aks_node_os_upgrade_channel" {
  command = plan

  variables {
    aks_node_os_upgrade_channel = "Weekly"
  }

  expect_failures = [
    var.aks_node_os_upgrade_channel,
  ]
}

run "rejects_aks_node_os_upgrade_channel_mismatched_with_node_image_channel" {
  command = plan

  variables {
    aks_automatic_upgrade_channel = "node-image"
    aks_node_os_upgrade_channel   = "Unmanaged"
  }

  expect_failures = [
    var.aks_node_os_upgrade_channel,
  ]
}

# Both windows in one run with different schedules, so a swapped or shared
# dynamic block would fail. start_date and not_allowed take calendar dates;
# the module appends T00:00:00Z because the provider stores only the date
# and reads it back as midnight UTC. utc_offset defaults to "+00:00" so the
# provider never sends an empty offset.
run "renders_valid_aks_maintenance_windows" {
  command = plan

  variables {
    create_ingress = false
    aks_maintenance_window_auto_upgrade = {
      frequency   = "Weekly"
      interval    = 4
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
      start_date  = "2027-01-04"
      not_allowed = [
        { start = "2027-12-20", end = "2028-01-03" },
      ]
    }
    aks_maintenance_window_node_os = {
      frequency   = "RelativeMonthly"
      interval    = 6
      duration    = 8
      start_time  = "23:59"
      utc_offset  = "+05:45"
      day_of_week = "Sunday"
      week_index  = "Last"
      start_date  = "2027-02-28"
      not_allowed = [
        { start = "2027-11-01", end = "2027-11-01" },
      ]
    }
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_auto_upgrade[0].frequency == "Weekly" &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_auto_upgrade[0].interval == 4 &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_auto_upgrade[0].duration == 4 &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_auto_upgrade[0].day_of_week == "Monday" &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_auto_upgrade[0].start_time == "02:00" &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_auto_upgrade[0].utc_offset == "+00:00" &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_auto_upgrade[0].start_date == "2027-01-04T00:00:00Z"
    )
    error_message = "maintenance_window_auto_upgrade must render every caller-supplied field, default utc_offset to \"+00:00\", and send start_date as midnight UTC."
  }

  assert {
    condition = azurerm_kubernetes_cluster.n8n[0].maintenance_window_auto_upgrade[0].not_allowed == toset([
      { start = "2027-12-20T00:00:00Z", end = "2028-01-03T00:00:00Z" },
    ])
    error_message = "maintenance_window_auto_upgrade.not_allowed must render each calendar date as midnight UTC, the form the provider reads back."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os[0].frequency == "RelativeMonthly" &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os[0].interval == 6 &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os[0].duration == 8 &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os[0].start_time == "23:59" &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os[0].utc_offset == "+05:45" &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os[0].week_index == "Last" &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os[0].day_of_week == "Sunday" &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os[0].start_date == "2027-02-28T00:00:00Z"
    )
    error_message = "maintenance_window_node_os must render its own caller-supplied fields, independent of maintenance_window_auto_upgrade."
  }

  assert {
    condition = azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os[0].not_allowed == toset([
      { start = "2027-11-01T00:00:00Z", end = "2027-11-01T00:00:00Z" },
    ])
    error_message = "maintenance_window_node_os.not_allowed must render each calendar date as midnight UTC, independent of the auto-upgrade window's blackouts."
  }
}

# Upper bounds the AKS API accepts for the remaining frequencies.
run "accepts_aks_maintenance_window_boundary_values" {
  command = plan

  variables {
    create_ingress = false
    aks_maintenance_window_auto_upgrade = {
      frequency    = "AbsoluteMonthly"
      interval     = 6
      duration     = 24
      start_time   = "00:00"
      day_of_month = 31
    }
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 7
      duration   = 4
      start_time = "00:00"
    }
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_auto_upgrade[0].day_of_month == 31 &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_auto_upgrade[0].interval == 6 &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os[0].frequency == "Daily" &&
      azurerm_kubernetes_cluster.n8n[0].maintenance_window_node_os[0].interval == 7
    )
    error_message = "The upper interval and day_of_month bounds the AKS API accepts must pass validation and render."
  }
}

run "rejects_aks_maintenance_window_auto_upgrade_invalid_frequency" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Monthly"
      interval   = 1
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_zero_interval" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 0
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_fractional_interval" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1.5
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_daily_interval_above_7" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 8
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_weekly_interval_above_4" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency   = "Weekly"
      interval    = 5
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_absolute_monthly_interval_above_6" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency    = "AbsoluteMonthly"
      interval     = 7
      duration     = 4
      start_time   = "02:00"
      day_of_month = 1
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_relative_monthly_interval_above_6" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency   = "RelativeMonthly"
      interval    = 7
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
      week_index  = "First"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_duration_below_4" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 3
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_duration_above_24" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 25
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_null_start_time" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = null
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_malformed_start_time" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "24:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_malformed_utc_offset" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      utc_offset = "UTC"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_utc_offset_with_invalid_minutes" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      utc_offset = "+05:99"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_invalid_day_of_week" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency   = "Weekly"
      interval    = 1
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Mon"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_day_of_month_zero" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency    = "AbsoluteMonthly"
      interval     = 1
      duration     = 4
      start_time   = "02:00"
      day_of_month = 0
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_day_of_month_above_31" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency    = "AbsoluteMonthly"
      interval     = 1
      duration     = 4
      start_time   = "02:00"
      day_of_month = 32
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_invalid_week_index" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency   = "RelativeMonthly"
      interval    = 1
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
      week_index  = "Fifth"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_weekly_without_day_of_week" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Weekly"
      interval   = 1
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_absolute_monthly_without_day_of_month" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "AbsoluteMonthly"
      interval   = 1
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_relative_monthly_without_week_index" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency   = "RelativeMonthly"
      interval    = 1
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_daily_with_day_of_week" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency   = "Daily"
      interval    = 1
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_weekly_with_day_of_month" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency    = "Weekly"
      interval     = 1
      duration     = 4
      start_time   = "02:00"
      day_of_week  = "Monday"
      day_of_month = 1
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_weekly_with_week_index" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency   = "Weekly"
      interval    = 1
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
      week_index  = "First"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_timestamp_start_date" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      start_date = "2027-01-04T00:00:00Z"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_impossible_start_date" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      start_date = "2027-02-30"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_timestamp_not_allowed" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      not_allowed = [
        { start = "2027-12-20T18:00:00Z", end = "2027-12-27" },
      ]
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_impossible_not_allowed_date" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      not_allowed = [
        { start = "2027-13-01", end = "2027-13-02" },
      ]
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_auto_upgrade_not_allowed_end_before_start" {
  command = plan

  variables {
    aks_maintenance_window_auto_upgrade = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      not_allowed = [
        { start = "2027-12-27", end = "2027-12-20" },
      ]
    }
  }

  expect_failures = [
    var.aks_maintenance_window_auto_upgrade,
  ]
}

run "rejects_aks_maintenance_window_node_os_invalid_frequency" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Monthly"
      interval   = 1
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_zero_interval" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 0
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_fractional_interval" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1.5
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_daily_interval_above_7" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 8
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_weekly_interval_above_4" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency   = "Weekly"
      interval    = 5
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_absolute_monthly_interval_above_6" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency    = "AbsoluteMonthly"
      interval     = 7
      duration     = 4
      start_time   = "02:00"
      day_of_month = 1
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_relative_monthly_interval_above_6" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency   = "RelativeMonthly"
      interval    = 7
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
      week_index  = "First"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_duration_below_4" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 3
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_duration_above_24" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 25
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_null_start_time" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = null
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_malformed_start_time" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "24:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_malformed_utc_offset" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      utc_offset = "UTC"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_utc_offset_with_invalid_minutes" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      utc_offset = "+05:99"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_invalid_day_of_week" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency   = "Weekly"
      interval    = 1
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Mon"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_day_of_month_zero" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency    = "AbsoluteMonthly"
      interval     = 1
      duration     = 4
      start_time   = "02:00"
      day_of_month = 0
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_day_of_month_above_31" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency    = "AbsoluteMonthly"
      interval     = 1
      duration     = 4
      start_time   = "02:00"
      day_of_month = 32
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_invalid_week_index" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency   = "RelativeMonthly"
      interval    = 1
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
      week_index  = "Fifth"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_weekly_without_day_of_week" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Weekly"
      interval   = 1
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_absolute_monthly_without_day_of_month" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "AbsoluteMonthly"
      interval   = 1
      duration   = 4
      start_time = "02:00"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_relative_monthly_without_week_index" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency   = "RelativeMonthly"
      interval    = 1
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_daily_with_day_of_week" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency   = "Daily"
      interval    = 1
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_weekly_with_day_of_month" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency    = "Weekly"
      interval     = 1
      duration     = 4
      start_time   = "02:00"
      day_of_week  = "Monday"
      day_of_month = 1
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_weekly_with_week_index" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency   = "Weekly"
      interval    = 1
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
      week_index  = "First"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_timestamp_start_date" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      start_date = "2027-01-04T00:00:00Z"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_impossible_start_date" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      start_date = "2027-02-30"
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_timestamp_not_allowed" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      not_allowed = [
        { start = "2027-12-20T18:00:00Z", end = "2027-12-27" },
      ]
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_impossible_not_allowed_date" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      not_allowed = [
        { start = "2027-13-01", end = "2027-13-02" },
      ]
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "rejects_aks_maintenance_window_node_os_not_allowed_end_before_start" {
  command = plan

  variables {
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "02:00"
      not_allowed = [
        { start = "2027-12-27", end = "2027-12-20" },
      ]
    }
  }

  expect_failures = [
    var.aks_maintenance_window_node_os,
  ]
}

run "aks_kubernetes_version_within_documented_support_floor_warns_below_the_floor" {
  command = plan

  variables {
    aks_kubernetes_version = "1.30"
  }

  expect_failures = [check.aks_kubernetes_version_within_documented_support_floor]
}

run "aks_api_authorized_ranges_render_when_supplied" {
  command = plan

  variables {
    aks_api_authorized_ip_ranges = ["203.0.113.0/24"]
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].api_server_access_profile[0].authorized_ip_ranges == toset(["203.0.113.0/24"])
    error_message = "api_server_access_profile.authorized_ip_ranges must render the supplied CIDR list when non-empty."
  }
}

run "aks_sku_tier_override_renders" {
  command = plan

  variables {
    aks_sku_tier = "Standard"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].sku_tier == "Standard"
    error_message = "AKS cluster sku_tier must render the caller-supplied value."
  }
}

run "aks_sku_tier_premium_renders" {
  command = plan

  variables {
    aks_sku_tier = "Premium"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].sku_tier == "Premium"
    error_message = "AKS cluster sku_tier must accept and render \"Premium\"."
  }
}

run "rejects_invalid_aks_sku_tier" {
  command = plan

  variables {
    aks_sku_tier = "Paid"
  }

  expect_failures = [
    var.aks_sku_tier,
  ]
}

run "rejects_malformed_aks_kubernetes_version" {
  command = plan

  variables {
    aks_kubernetes_version = "v1.30"
  }

  expect_failures = [
    var.aks_kubernetes_version,
  ]
}

run "rejects_malformed_aks_node_vm_size" {
  command = plan

  variables {
    aks_node_vm_size = "not-a-sku"
  }

  expect_failures = [
    var.aks_node_vm_size,
  ]
}

run "renders_valid_aks_system_node_overrides" {
  command = plan

  variables {
    aks_system_node_vm_size   = "Standard_D2s_v5"
    aks_system_node_count_min = 1
    aks_system_node_count_max = 3
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].vm_size == "Standard_D2s_v5"
    error_message = "default_node_pool.vm_size must use aks_system_node_vm_size when it overrides the shared aks_node_vm_size."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].min_count == 1
    error_message = "default_node_pool.min_count must use aks_system_node_count_min when it overrides the shared aks_node_count_min."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].max_count == 3
    error_message = "default_node_pool.max_count must use aks_system_node_count_max when it overrides the shared aks_node_count_max."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].node_count == 1
    error_message = "default_node_pool.node_count (the initial size) must use the effective system minimum."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster_node_pool.n8n_user[0].vm_size == var.aks_node_vm_size &&
      azurerm_kubernetes_cluster_node_pool.n8n_user[0].min_count == var.aks_node_count_min &&
      azurerm_kubernetes_cluster_node_pool.n8n_user[0].max_count == var.aks_node_count_max
    )
    error_message = "The user (n8nuser) pool must stay sized from the shared aks_node_* variables regardless of any aks_system_node_* override."
  }
}

run "aks_system_node_overrides_default_to_shared_values" {
  command = plan

  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].vm_size == var.aks_node_vm_size &&
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].min_count == var.aks_node_count_min &&
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].max_count == var.aks_node_count_max
    )
    error_message = "With every aks_system_node_* override left null (the default), the system pool must render identically to the pre-existing shared-sizing behavior."
  }
}

# Non-default shared values prove each override falls back to its own shared
# input independently, not to a hardcoded default.
run "aks_system_node_single_override_falls_back_per_field" {
  command = plan

  variables {
    aks_node_vm_size        = "Standard_D8s_v5"
    aks_node_count_min      = 3
    aks_node_count_max      = 9
    aks_system_node_vm_size = "Standard_D2s_v5"
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].vm_size == "Standard_D2s_v5" &&
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].min_count == 3 &&
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].max_count == 9 &&
      azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].node_count == 3
    )
    error_message = "Overriding only aks_system_node_vm_size must leave the system pool's counts on the shared aks_node_count_min/aks_node_count_max values."
  }

  assert {
    condition     = azurerm_kubernetes_cluster_node_pool.n8n_user[0].vm_size == "Standard_D8s_v5"
    error_message = "The user pool must keep the shared aks_node_vm_size when only the system pool's size is overridden."
  }
}

run "rejects_malformed_aks_system_node_vm_size" {
  command = plan

  variables {
    aks_system_node_vm_size = "not-a-sku"
  }

  expect_failures = [
    var.aks_system_node_vm_size,
  ]
}

run "rejects_zero_aks_system_node_count_min" {
  command = plan

  variables {
    aks_system_node_count_min = 0
  }

  expect_failures = [
    var.aks_system_node_count_min,
  ]
}

run "rejects_aks_system_node_count_max_below_effective_min" {
  command = plan

  variables {
    aks_system_node_count_min = 5
    aks_system_node_count_max = 4
  }

  expect_failures = [
    var.aks_system_node_count_max,
  ]
}

run "rejects_aks_system_node_count_max_below_shared_min" {
  command = plan

  variables {
    aks_node_count_min        = 5
    aks_system_node_count_max = 4
  }

  expect_failures = [
    var.aks_system_node_count_max,
  ]
}

# The system minimum is raised above the shared maximum while the system
# maximum stays unset, so the effective maximum falls back to 6 and is below
# the effective minimum of 7.
run "rejects_aks_system_node_count_min_above_inherited_max" {
  command = plan

  variables {
    aks_system_node_count_min = 7
  }

  expect_failures = [
    var.aks_system_node_count_max,
  ]
}

run "rejects_fractional_aks_system_node_count_min" {
  command = plan

  variables {
    aks_system_node_count_min = 1.5
  }

  expect_failures = [
    var.aks_system_node_count_min,
  ]
}

run "rejects_fractional_aks_system_node_count_max" {
  command = plan

  # 3.5 sits above the inherited minimum of 2, so only the whole-number
  # validation can reject it.
  variables {
    aks_system_node_count_max = 3.5
  }

  expect_failures = [
    var.aks_system_node_count_max,
  ]
}

run "rejects_malformed_aks_availability_zones" {
  command = plan

  variables {
    aks_availability_zones = ["europe"]
  }

  expect_failures = [
    var.aks_availability_zones,
  ]
}

run "rejects_malformed_aks_api_authorized_ip_ranges" {
  command = plan

  variables {
    aks_api_authorized_ip_ranges = ["not-a-cidr"]
  }

  expect_failures = [
    var.aks_api_authorized_ip_ranges,
  ]
}

run "renders_valid_aks_node_os_disk_size_gb" {
  command = plan

  variables {
    aks_node_os_disk_size_gb = 256
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].os_disk_size_gb == 256
    error_message = "default_node_pool.os_disk_size_gb must equal the supplied aks_node_os_disk_size_gb."
  }

  assert {
    condition     = azurerm_kubernetes_cluster_node_pool.n8n_user[0].os_disk_size_gb == 256
    error_message = "n8n_user pool os_disk_size_gb must equal the supplied aks_node_os_disk_size_gb."
  }

  # os_disk_type is left unset in both node-pool resources by this port (no
  # disk-type control was added), so config never assigns it regardless of
  # var.aks_node_os_disk_size_gb.
}

run "renders_aks_system_pool_critical_addons_only_when_enabled" {
  command = plan

  # Default create_ingress = true: the AKS-managed AGIC add-on tolerates
  # CriticalAddonsOnly, so the taint must leave module-managed ingress intact.
  variables {
    aks_system_pool_critical_addons_only = true
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n[0].ingress_application_gateway) == 1
    error_message = "Tainting the system pool must not remove the AKS-managed AGIC add-on when create_ingress = true."
  }

  assert {
    condition     = length(azurerm_application_gateway.n8n) == 1
    error_message = "Tainting the system pool must not remove the module-managed Application Gateway."
  }

  assert {
    condition     = local.aks_modeled_user_node_count == var.aks_node_count_max && local.aks_modeled_system_node_count == 0
    error_message = "With the system pool tainted, only the n8nuser pool's maximum may count toward n8n capacity."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].default_node_pool[0].only_critical_addons_enabled == true
    error_message = "default_node_pool.only_critical_addons_enabled must equal the supplied aks_system_pool_critical_addons_only."
  }

  assert {
    condition     = azurerm_kubernetes_cluster_node_pool.n8n_user[0].node_taints == null
    error_message = "n8n_user must remain untainted so n8n, KEDA, and the Redis exporter (which set no toleration) still schedule there when the system pool is tainted."
  }
}

run "critical_addons_only_taint_subtracts_only_keda_from_user_pool_capacity" {
  command = plan

  variables {
    aks_system_pool_critical_addons_only = true
  }

  assert {
    condition     = local.aks_cluster_control_cpu_millis == 300
    error_message = "Tainting the system pool must subtract only KEDA's control CPU from user-pool capacity. CoreDNS, metrics-server, the CSI controllers, and AGIC carry their own CriticalAddonsOnly toleration, so the model approximates them as staying on the system pool and does not count them against the user pool."
  }
}

run "untainted_system_pool_subtracts_every_control_workload_once" {
  command = plan

  assert {
    condition     = local.aks_cluster_control_cpu_millis == 820
    error_message = "With no taint, every control workload can land on either pool, so the full lump sum must still be subtracted once from the two-pool model."
  }

  assert {
    condition     = local.aks_modeled_user_node_count == var.aks_node_count_max && local.aks_modeled_system_node_count == var.aks_node_count_max
    error_message = "With no taint, both node pools' maxima must count toward n8n capacity."
  }
}

# Boundary pair at aks_node_count_max = 4 with the default Standard_D4s_v4
# sizing: default autoscaler maxima request 15400m. Two untainted pools leave
# 8 x 3600m - 820m = 27980m schedulable, so the plan fits; one user pool
# leaves 4 x 3600m - 300m = 14100m, so the tainted plan must warn.
run "capacity_fits_two_untainted_pools_at_boundary" {
  command = plan

  variables {
    aks_node_count_max = 4
  }

  assert {
    condition     = local.n8n_peak_cpu_request_millis <= local.n8n_schedulable_cpu_millis
    error_message = "Default autoscaler maxima must fit two untainted pools at aks_node_count_max = 4; otherwise the tainted boundary run below proves nothing."
  }
}

run "capacity_warns_when_tainted_system_pool_leaves_one_pool_too_small" {
  command = plan

  variables {
    aks_node_count_max                   = 4
    aks_system_pool_critical_addons_only = true
  }

  expect_failures = [check.autoscaling_maxima_fit_aks_capacity]
}

# While paused, KEDA holds the worker Deployment at the paused count, which
# may exceed n8n_worker_keda_max_replicas, so the capacity model must size
# the worker term from it (issue #64). 100 held workers cannot fit the
# default node pools, and they also exceed the default PostgreSQL budget.
run "capacity_warns_when_paused_replica_count_exceeds_node_capacity" {
  command = plan

  variables {
    aks_node_count_max                   = 4
    n8n_worker_keda_pause                = true
    n8n_worker_keda_paused_replica_count = 100
  }

  assert {
    condition     = local.n8n_worker_modeled_max_replicas == 100
    error_message = "A paused count of 100 above the worker max must size the capacity model's worker term, got ${local.n8n_worker_modeled_max_replicas}."
  }

  assert {
    condition     = local.n8n_worker_paused_count_drives_worker_term
    error_message = "A paused count above the worker max drives the worker term, so both checks' advice must name n8n_worker_keda_paused_replica_count."
  }

  expect_failures = [
    check.autoscaling_maxima_fit_aks_capacity,
    check.postgres_pool_size_fits_known_max_connections,
  ]
}

run "capacity_keeps_worker_max_for_lower_paused_replica_count" {
  command = plan

  variables {
    aks_node_count_max                   = 4
    n8n_worker_keda_pause                = true
    n8n_worker_keda_paused_replica_count = 1
  }

  assert {
    condition     = local.n8n_worker_modeled_max_replicas == var.n8n_worker_keda_max_replicas
    error_message = "A paused count below the worker max must leave the worker term at the maximum."
  }
}

# A paused count equal to the worker max does not raise the worker term, so
# lowering it would not help and the advice must not name it.
run "paused_replica_count_equal_to_worker_max_does_not_drive_worker_term" {
  command = plan

  variables {
    n8n_worker_keda_pause                = true
    n8n_worker_keda_paused_replica_count = 10
    n8n_worker_keda_max_replicas         = 10
  }

  assert {
    condition     = local.n8n_worker_modeled_max_replicas == 10 && !local.n8n_worker_paused_count_drives_worker_term
    error_message = "A paused count equal to the worker max must leave the worker term at the maximum without naming the paused count in the advice."
  }
}

# The Reader scope comes from the AGIC identity's resource ID, not a data
# source, so a caller's module-level depends_on cannot make it unknown at plan
# time (issue #59). It must be exactly the resource group's ID, with no
# provider or resource-type suffix.
run "agic_reader_scope_is_the_resource_group_id_of_the_agic_identity" {
  command = plan

  override_resource {
    target          = azurerm_user_assigned_identity.agic
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-agic"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = local.agic_resource_group_scope == "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg"
    error_message = "The AGIC Reader scope must be the /subscriptions/<sub>/resourceGroups/<rg> prefix of the AGIC identity's ID, got ${coalesce(local.agic_resource_group_scope, "null")}."
  }

  assert {
    condition     = azurerm_role_assignment.agic_rg_reader[0].scope == local.agic_resource_group_scope && azurerm_role_assignment.agic_addon_rg_reader[0].scope == local.agic_resource_group_scope
    error_message = "Both AGIC Reader role assignments must use local.agic_resource_group_scope."
  }
}

run "agic_reader_scope_is_null_without_ingress" {
  command = plan

  variables {
    create_ingress = false
  }

  assert {
    condition     = local.agic_resource_group_scope == null
    error_message = "No AGIC scope may be computed when create_ingress is false."
  }
}

run "capacity_keeps_worker_max_when_pause_has_no_count" {
  command = plan

  variables {
    aks_node_count_max    = 4
    n8n_worker_keda_pause = true
  }

  assert {
    condition     = local.n8n_worker_modeled_max_replicas == var.n8n_worker_keda_max_replicas
    error_message = "A pause with a null count must leave the worker term at the maximum."
  }
}

# Application Gateway v2 writes X-Forwarded-For as IP:port (issue #60). The
# module-owned Ingress must reference an AGIC rewrite that sets the header to
# {var_add_x_forwarded_for_proxy}, which drops the port but keeps upstream
# entries (verified live against the AKS add-on's AGIC).
run "managed_ingress_strips_the_port_from_x_forwarded_for" {
  command = plan

  assert {
    condition     = kubernetes_ingress_v1.n8n[0].metadata[0].annotations["appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource"] == "n8n-strip-xff-port"
    error_message = "The managed Ingress must reference the n8n-strip-xff-port AzureApplicationGatewayRewrite."
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.appgw_rewrite_xff[0].yaml_body).kind == "AzureApplicationGatewayRewrite" &&
      yamldecode(kubectl_manifest.appgw_rewrite_xff[0].yaml_body).metadata.name == "n8n-strip-xff-port" &&
      yamldecode(kubectl_manifest.appgw_rewrite_xff[0].yaml_body).metadata.namespace == local.n8n_namespace &&
      yamldecode(kubectl_manifest.appgw_rewrite_xff[0].yaml_body).spec.rewriteRules[0].actions.requestHeaderConfigurations[0].actionType == "set" &&
      yamldecode(kubectl_manifest.appgw_rewrite_xff[0].yaml_body).spec.rewriteRules[0].actions.requestHeaderConfigurations[0].headerName == "X-Forwarded-For" &&
      yamldecode(kubectl_manifest.appgw_rewrite_xff[0].yaml_body).spec.rewriteRules[0].actions.requestHeaderConfigurations[0].headerValue == "{var_add_x_forwarded_for_proxy}"
    )
    error_message = "The rewrite must set X-Forwarded-For to {var_add_x_forwarded_for_proxy} in the n8n namespace; {var_client_ip} would drop upstream proxy entries."
  }
}

run "no_xff_rewrite_without_managed_ingress" {
  command = plan

  variables {
    create_ingress = false
  }

  assert {
    condition     = length(kubectl_manifest.appgw_rewrite_xff) == 0
    error_message = "No AGIC rewrite may exist when create_ingress is false."
  }
}

# The rewrite must coexist with the module's other inputs (issue #60). A
# caller annotation wins the merge but draws the existing override warning, so
# replacing the rewrite is possible and visible, never silent.
run "caller_can_replace_the_rewrite_annotation_with_a_warning" {
  command = plan

  variables {
    ingress_annotations = {
      "appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource" = "platform-rewrite"
    }
  }

  assert {
    condition     = local.appgw_ingress_annotations["appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource"] == "platform-rewrite"
    error_message = "A caller-supplied rewrite annotation must win the merge."
  }

  expect_failures = [check.ingress_annotations_override_module_controls]
}

# AGIC attaches no rewrite rule set to an Ingress that carries both
# rewrite-rule-set and rewrite-rule-set-custom-resource (it logs "both
# annotations are defined"), so a caller's gateway-defined rule set must
# replace the module's custom resource reference, not sit beside it.
run "caller_gateway_rewrite_rule_set_replaces_the_custom_resource_with_a_warning" {
  command = plan

  variables {
    ingress_annotations = {
      "appgw.ingress.kubernetes.io/rewrite-rule-set" = "platform-rewrite"
    }
  }

  assert {
    condition     = !contains(keys(local.appgw_ingress_annotations), "appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource")
    error_message = "The Ingress must not carry both AGIC rewrite annotations, or AGIC attaches neither rule set."
  }

  assert {
    condition     = local.appgw_ingress_annotations["appgw.ingress.kubernetes.io/rewrite-rule-set"] == "platform-rewrite"
    error_message = "The caller's gateway-defined rewrite rule set must reach the Ingress."
  }

  expect_failures = [check.ingress_annotations_override_module_controls]
}

run "rewrite_is_independent_of_n8n_proxy_hops_zero" {
  command = plan

  variables {
    n8n_proxy_hops = 0
  }

  assert {
    condition     = yamldecode(kubectl_manifest.appgw_rewrite_xff[0].yaml_body).spec.rewriteRules[0].actions.requestHeaderConfigurations[0].headerValue == "{var_add_x_forwarded_for_proxy}"
    error_message = "The rewrite must not depend on n8n_proxy_hops."
  }
}

run "rewrite_is_independent_of_n8n_proxy_hops_three" {
  command = plan

  variables {
    n8n_proxy_hops = 3
  }

  assert {
    condition     = local.appgw_ingress_annotations["appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource"] == local.appgw_rewrite_xff_name
    error_message = "The Ingress must keep referencing the rewrite for any n8n_proxy_hops."
  }
}

run "rewrite_follows_a_caller_owned_namespace_on_an_internal_frontend" {
  command = plan

  variables {
    appgw_frontend_mode      = "internal"
    appgw_private_ip_address = "10.0.8.10"
    create_namespace         = false
    n8n_namespace            = "platform-n8n"
  }

  assert {
    condition     = yamldecode(kubectl_manifest.appgw_rewrite_xff[0].yaml_body).metadata.namespace == "platform-n8n"
    error_message = "The rewrite must live in the n8n namespace the Ingress uses, or AGIC will not find it."
  }

  assert {
    condition     = local.appgw_ingress_annotations["appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource"] == local.appgw_rewrite_xff_name
    error_message = "The internal frontend must still reference the rewrite."
  }
}

run "rejects_zero_aks_node_os_disk_size_gb" {
  command = plan

  variables {
    aks_node_os_disk_size_gb = 0
  }

  expect_failures = [
    var.aks_node_os_disk_size_gb,
  ]
}

run "rejects_negative_aks_node_os_disk_size_gb" {
  command = plan

  variables {
    aks_node_os_disk_size_gb = -32
  }

  expect_failures = [
    var.aks_node_os_disk_size_gb,
  ]
}

run "rejects_fractional_aks_node_os_disk_size_gb" {
  command = plan

  variables {
    aks_node_os_disk_size_gb = 128.5
  }

  expect_failures = [
    var.aks_node_os_disk_size_gb,
  ]
}

run "rejects_malformed_aks_node_upgrade_max_surge" {
  command = plan

  variables {
    aks_node_upgrade_max_surge = "a lot"
  }

  expect_failures = [
    var.aks_node_upgrade_max_surge,
  ]
}

run "rejects_aks_api_warmup_seconds_below_floor" {
  command = plan

  variables {
    aks_api_warmup_seconds = 10
  }

  expect_failures = [
    var.aks_api_warmup_seconds,
  ]
}

run "rejects_malformed_aks_key_vault_secrets_provider_secret_rotation_interval" {
  command = plan

  variables {
    aks_key_vault_secrets_provider_secret_rotation_interval = "two minutes"
  }

  expect_failures = [
    var.aks_key_vault_secrets_provider_secret_rotation_interval,
  ]
}

run "accepts_compound_and_fractional_aks_key_vault_secrets_provider_secret_rotation_interval" {
  command = plan

  variables {
    aks_key_vault_secrets_provider_secret_rotation_interval = "1h30m"
  }
}

run "accepts_fractional_aks_key_vault_secrets_provider_secret_rotation_interval" {
  command = plan

  variables {
    aks_key_vault_secrets_provider_secret_rotation_interval = "1.5h"
  }
}

run "rejects_malformed_aks_key_vault_secrets_provider_keyvault_id" {
  command = plan

  variables {
    aks_key_vault_secrets_provider_keyvault_id = "not-a-keyvault-id"
  }

  expect_failures = [
    var.aks_key_vault_secrets_provider_keyvault_id,
  ]
}

run "rejects_aks_key_vault_secrets_provider_role_assignment_without_keyvault_id" {
  command = plan

  variables {
    aks_key_vault_secrets_provider_enabled                 = true
    aks_key_vault_secrets_provider_role_assignment_enabled = true
  }

  expect_failures = [
    var.aks_key_vault_secrets_provider_keyvault_id,
  ]
}

run "rejects_aks_key_vault_secrets_provider_role_assignment_without_addon_enabled" {
  command = plan

  variables {
    aks_key_vault_secrets_provider_role_assignment_enabled = true
    aks_key_vault_secrets_provider_keyvault_id             = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-shared-rg/providers/Microsoft.KeyVault/vaults/n8ntest-shared-kv"
  }

  expect_failures = [
    var.aks_key_vault_secrets_provider_role_assignment_enabled,
  ]
}

run "rejects_malformed_aks_kms_key_vault_key_id" {
  command = plan

  # A KMS toggle is set so the format rule is the only validation that fails.
  variables {
    aks_kms_cluster_identity_enabled = true
    aks_kms_key_vault_key_id         = "https://example.com/not-a-key"
  }

  expect_failures = [
    var.aks_kms_key_vault_key_id,
  ]
}

run "rejects_aks_kms_key_vault_key_id_with_disallowed_key_name_characters" {
  command = plan

  variables {
    aks_kms_cluster_identity_enabled = true
    aks_kms_key_vault_key_id         = "https://n8ntest-shared-kv.vault.azure.net/keys/n8n?aks=etcd"
  }

  expect_failures = [
    var.aks_kms_key_vault_key_id,
  ]
}

run "rejects_versionless_aks_kms_key_vault_key_id" {
  command = plan

  variables {
    aks_kms_cluster_identity_enabled = true
    aks_kms_key_vault_key_id         = "https://n8ntest-shared-kv.vault.azure.net/keys/n8n-aks-etcd"
  }

  # azurerm (4.81.0 and 5.9.0) rejects a versionless key_vault_key_id at plan time
  # ("expected a versioned ID"), so the module rejects it first.
  expect_failures = [
    var.aks_kms_key_vault_key_id,
  ]
}

run "rejects_aks_kms_key_vault_key_id_without_a_kms_toggle" {
  command = plan

  variables {
    aks_kms_key_vault_key_id = "https://n8ntest-shared-kv.vault.azure.net/keys/n8n-aks-etcd/0123456789abcdef0123456789abcdef"
  }

  expect_failures = [
    var.aks_kms_key_vault_key_id,
  ]
}

run "accepts_sovereign_cloud_aks_kms_key_vault_key_id" {
  command = plan

  variables {
    aks_kms_cluster_identity_enabled = true
    aks_kms_key_vault_key_id         = "https://N8nTest-Gov-KV.vault.usgovcloudapi.net/keys/n8n-aks-etcd/0123456789abcdef0123456789abcdef"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].key_management_service[0].key_vault_key_id == var.aks_kms_key_vault_key_id
    error_message = "A versioned key ID on a sovereign-cloud vault suffix must be accepted and rendered."
  }
}

run "rejects_malformed_aks_kms_key_vault_id" {
  command = plan

  variables {
    aks_kms_key_vault_id = "not-a-keyvault-id"
  }

  expect_failures = [
    var.aks_kms_key_vault_id,
  ]
}

run "rejects_aks_kms_role_assignment_without_keyvault_id" {
  command = plan

  variables {
    aks_kms_role_assignment_enabled = true
  }

  expect_failures = [
    var.aks_kms_key_vault_id,
  ]
}

run "aks_key_vault_secrets_provider_and_kms_render_when_enabled" {
  command = plan

  variables {
    aks_key_vault_secrets_provider_enabled                  = true
    aks_key_vault_secrets_provider_secret_rotation_interval = "5m"
    aks_kms_cluster_identity_enabled                        = true
    aks_kms_key_vault_key_id                                = "https://n8ntest-shared-kv.vault.azure.net/keys/n8n-aks-etcd/0123456789abcdef0123456789abcdef"
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].key_vault_secrets_provider[0].secret_rotation_enabled == true &&
      azurerm_kubernetes_cluster.n8n[0].key_vault_secrets_provider[0].secret_rotation_interval == "5m"
    )
    error_message = "key_vault_secrets_provider must render with autorotation on and the caller-supplied poll interval when aks_key_vault_secrets_provider_enabled is true."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].key_management_service[0].key_vault_key_id == var.aks_kms_key_vault_key_id &&
      azurerm_kubernetes_cluster.n8n[0].key_management_service[0].key_vault_network_access == "Public"
    )
    error_message = "key_management_service must render with the caller-supplied key ID and Public network access (Private is not supported) when aks_kms_key_vault_key_id is set."
  }
}

run "aks_key_vault_secrets_provider_autorotation_can_be_disabled" {
  command = plan

  variables {
    aks_key_vault_secrets_provider_enabled                 = true
    aks_key_vault_secrets_provider_secret_rotation_enabled = false
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].key_vault_secrets_provider[0].secret_rotation_enabled == false
    error_message = "aks_key_vault_secrets_provider_secret_rotation_enabled = false must turn off the add-on's autorotation."
  }
}

run "aks_key_vault_secrets_provider_and_kms_omitted_by_default" {
  command = plan

  assert {
    condition = (
      length(azurerm_kubernetes_cluster.n8n[0].key_vault_secrets_provider) == 0 &&
      length(azurerm_kubernetes_cluster.n8n[0].key_management_service) == 0 &&
      length(azurerm_role_assignment.aks_key_vault_secrets_provider_kv_secrets_user) == 0 &&
      length(azurerm_role_assignment.aks_kms_kv_crypto_user) == 0 &&
      length(time_sleep.aks_kms_kv_crypto_user_rbac_propagation) == 0 &&
      length(azurerm_role_assignment.aks_cluster_subnet_network_contributor) == 0
    )
    error_message = "Neither the Key Vault Secrets Provider add-on, KMS etcd encryption, nor their role assignments and propagation wait must render by default."
  }

  assert {
    condition = (
      output.aks_cluster_identity_principal_id == null &&
      output.aks_cluster_identity_client_id == null &&
      output.aks_key_vault_secrets_provider_identity_client_id == null &&
      output.aks_key_vault_secrets_provider_identity_object_id == null
    )
    error_message = "The cluster-identity and Secrets Provider identity outputs must be null when neither feature is enabled."
  }
}

run "aks_key_vault_secrets_provider_role_uses_minimum_scope" {
  command = plan

  variables {
    create_ingress                                         = false
    aks_key_vault_secrets_provider_enabled                 = true
    aks_key_vault_secrets_provider_keyvault_id             = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-shared-rg/providers/Microsoft.KeyVault/vaults/n8ntest-shared-kv"
    aks_key_vault_secrets_provider_role_assignment_enabled = true
  }

  override_resource {
    target          = azurerm_kubernetes_cluster.n8n[0]
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ContainerService/managedClusters/n8ntest-aks"
      key_vault_secrets_provider = {
        secret_identity = [{
          client_id = "66666666-6666-6666-6666-666666666666"
          object_id = "77777777-7777-7777-7777-777777777777"
        }]
      }
    }
  }

  assert {
    condition = (
      length(azurerm_role_assignment.aks_key_vault_secrets_provider_kv_secrets_user) == 1 &&
      azurerm_role_assignment.aks_key_vault_secrets_provider_kv_secrets_user[0].scope == var.aks_key_vault_secrets_provider_keyvault_id &&
      azurerm_role_assignment.aks_key_vault_secrets_provider_kv_secrets_user[0].role_definition_name == "Key Vault Secrets User" &&
      azurerm_role_assignment.aks_key_vault_secrets_provider_kv_secrets_user[0].principal_id == "77777777-7777-7777-7777-777777777777"
    )
    error_message = "The Key Vault Secrets Provider add-on's identity must receive only Key Vault Secrets User at the supplied vault scope."
  }

  assert {
    condition = (
      output.aks_key_vault_secrets_provider_identity_object_id == "77777777-7777-7777-7777-777777777777" &&
      output.aks_key_vault_secrets_provider_identity_client_id == "66666666-6666-6666-6666-666666666666"
    )
    error_message = "The aks_key_vault_secrets_provider_identity_* outputs must expose the add-on identity's object and client IDs."
  }
}

run "aks_kms_role_uses_minimum_scope" {
  command = plan

  variables {
    create_ingress                  = false
    aks_kms_role_assignment_enabled = true
    aks_kms_key_vault_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-shared-rg/providers/Microsoft.KeyVault/vaults/n8ntest-shared-kv"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.aks_cluster[0]
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-aks-cluster"
      principal_id = "88888888-8888-8888-8888-888888888888"
      client_id    = "99999999-9999-9999-9999-999999999999"
    }
  }

  assert {
    condition = (
      length(azurerm_role_assignment.aks_kms_kv_crypto_user) == 1 &&
      azurerm_role_assignment.aks_kms_kv_crypto_user[0].scope == var.aks_kms_key_vault_id &&
      azurerm_role_assignment.aks_kms_kv_crypto_user[0].role_definition_name == "Key Vault Crypto User" &&
      azurerm_role_assignment.aks_kms_kv_crypto_user[0].principal_id == "88888888-8888-8888-8888-888888888888"
    )
    error_message = "The cluster identity must receive only Key Vault Crypto User at the supplied vault scope."
  }

  assert {
    condition = (
      length(time_sleep.aks_kms_kv_crypto_user_rbac_propagation) == 1 &&
      time_sleep.aks_kms_kv_crypto_user_rbac_propagation[0].create_duration == "120s" &&
      contains(keys(time_sleep.aks_kms_kv_crypto_user_rbac_propagation[0].triggers), "role_assignment_id")
    )
    error_message = "The Key Vault Crypto User grant must be followed by a 120 s RBAC propagation wait that the cluster depends on."
  }

  assert {
    condition = (
      output.aks_cluster_identity_principal_id == "88888888-8888-8888-8888-888888888888" &&
      output.aks_cluster_identity_client_id == "99999999-9999-9999-9999-999999999999"
    )
    error_message = "The aks_cluster_identity_* outputs must expose the aks_cluster identity's principal and client IDs."
  }
}

run "aks_kms_cluster_identity_gets_subnet_network_contributor" {
  command = plan

  variables {
    create_ingress                  = false
    aks_kms_role_assignment_enabled = true
    aks_kms_key_vault_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-shared-rg/providers/Microsoft.KeyVault/vaults/n8ntest-shared-kv"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.aks_cluster[0]
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-aks-cluster"
      principal_id = "88888888-8888-8888-8888-888888888888"
    }
  }

  assert {
    condition = (
      length(azurerm_role_assignment.aks_cluster_subnet_network_contributor) == 1 &&
      azurerm_role_assignment.aks_cluster_subnet_network_contributor[0].scope == var.aks_subnet_id &&
      azurerm_role_assignment.aks_cluster_subnet_network_contributor[0].role_definition_name == "Network Contributor" &&
      azurerm_role_assignment.aks_cluster_subnet_network_contributor[0].principal_id == "88888888-8888-8888-8888-888888888888"
    )
    error_message = "The aks_cluster UserAssigned identity must receive Network Contributor on the AKS subnet before cluster create, mirroring a SystemAssigned identity's implicit grant."
  }
}

run "aks_kms_switches_cluster_identity_to_user_assigned" {
  command = plan

  variables {
    create_ingress                  = false
    aks_kms_role_assignment_enabled = true
    aks_kms_key_vault_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-shared-rg/providers/Microsoft.KeyVault/vaults/n8ntest-shared-kv"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].identity[0].type == "UserAssigned"
    error_message = "AKS cluster identity must switch to UserAssigned when KMS is requested: Azure's KMS feature rejects a SystemAssigned identity outright."
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.aks_cluster) == 1
    error_message = "A dedicated aks_cluster UserAssigned identity must be created when KMS is requested."
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n[0].key_management_service) == 0
    error_message = "The grant-only apply (first step of enabling KMS, and the shape after turning KMS off) must keep the identity and grant without rendering key_management_service."
  }

  assert {
    condition = (
      length(azurerm_role_assignment.aks_private_dns_zone_contributor) == 0 &&
      length(azurerm_role_assignment.aks_cluster_vnet_network_contributor) == 0
    )
    error_message = "The KMS-only path must not create the BYO private DNS zone grants."
  }
}

run "aks_kms_cluster_identity_enabled_creates_identity_without_key_vault_grant" {
  command = plan

  variables {
    aks_kms_cluster_identity_enabled = true
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].identity[0].type == "UserAssigned" &&
      length(azurerm_user_assigned_identity.aks_cluster) == 1 &&
      length(azurerm_role_assignment.aks_cluster_subnet_network_contributor) == 1
    )
    error_message = "aks_kms_cluster_identity_enabled must switch the cluster to the aks_cluster identity and grant it subnet Network Contributor."
  }

  assert {
    condition = (
      length(azurerm_role_assignment.aks_kms_kv_crypto_user) == 0 &&
      length(time_sleep.aks_kms_kv_crypto_user_rbac_propagation) == 0 &&
      length(azurerm_kubernetes_cluster.n8n[0].key_management_service) == 0
    )
    error_message = "aks_kms_cluster_identity_enabled alone must not grant any Key Vault role or turn KMS on: the caller grants access out-of-band."
  }
}

run "aks_byo_private_dns_zone_and_kms_share_one_cluster_identity" {
  command = plan

  variables {
    aks_private_cluster_enabled     = true
    aks_private_dns_zone_id         = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/privateDnsZones/privatelink.westeurope.azmk8s.io"
    aks_kms_role_assignment_enabled = true
    aks_kms_key_vault_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-shared-rg/providers/Microsoft.KeyVault/vaults/n8ntest-shared-kv"
    aks_kms_key_vault_key_id        = "https://n8ntest-shared-kv.vault.azure.net/keys/n8n-aks-etcd/0123456789abcdef0123456789abcdef"
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.n8n[0].identity[0].type == "UserAssigned" &&
      length(azurerm_user_assigned_identity.aks_cluster) == 1
    )
    error_message = "A BYO private DNS zone together with KMS must use exactly one aks_cluster UserAssigned identity."
  }

  assert {
    condition = (
      length(azurerm_role_assignment.aks_private_dns_zone_contributor) == 1 &&
      length(azurerm_role_assignment.aks_cluster_vnet_network_contributor) == 1 &&
      length(azurerm_role_assignment.aks_cluster_subnet_network_contributor) == 1 &&
      length(azurerm_role_assignment.aks_kms_kv_crypto_user) == 1 &&
      length(azurerm_kubernetes_cluster.n8n[0].key_management_service) == 1
    )
    error_message = "Both paths' grants must be created against the one identity, and KMS must render."
  }
}

run "aks_default_cluster_identity_stays_system_assigned_without_kms" {
  command = plan

  assert {
    condition     = length(azurerm_user_assigned_identity.aks_cluster) == 0
    error_message = "No UserAssigned identity should be created when neither KMS input is set."
  }
}

run "warns_aks_key_vault_secrets_provider_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_key_vault_secrets_provider_enabled       = true
  }

  expect_failures = [
    check.aks_key_vault_secrets_provider_requires_module_managed_aks,
  ]
}

run "warns_aks_kms_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_kms_key_vault_key_id                     = "https://n8ntest-shared-kv.vault.azure.net/keys/n8n-aks-etcd/0123456789abcdef0123456789abcdef"
  }

  expect_failures = [
    check.aks_kms_requires_module_managed_aks,
  ]
}

run "warns_aks_kms_role_assignment_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_kms_role_assignment_enabled              = true
    aks_kms_key_vault_id                         = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-shared-rg/providers/Microsoft.KeyVault/vaults/n8ntest-shared-kv"
  }

  expect_failures = [
    check.aks_kms_role_assignment_requires_module_managed_aks,
  ]
}

run "warns_aks_kms_cluster_identity_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_kms_cluster_identity_enabled             = true
  }

  # check blocks warn rather than fail the plan; expect_failures records the
  # warning. The input is ignored: no identity is created.
  expect_failures = [
    check.aks_kms_role_assignment_requires_module_managed_aks,
  ]
}

# ── AKS network/identity hardening (issue #28) ──────────────────────────────

run "rejects_private_cluster_with_authorized_ip_ranges" {
  command = plan

  variables {
    aks_private_cluster_enabled  = true
    aks_api_authorized_ip_ranges = ["203.0.113.0/24"]
  }

  expect_failures = [
    var.aks_private_cluster_enabled,
  ]
}

run "aks_private_cluster_enabled_renders_private_cluster" {
  command = plan

  variables {
    aks_private_cluster_enabled = true
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].private_cluster_enabled == true
    error_message = "private_cluster_enabled must render true when var.aks_private_cluster_enabled is true."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].private_dns_zone_id == "System"
    error_message = "A private cluster with aks_private_dns_zone_id = null must send \"System\" explicitly, so clearing a caller-owned zone ID later plans as a zone change instead of silently keeping the old zone (the argument is optional+computed)."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].identity[0].type == "SystemAssigned"
    error_message = "Identity must stay SystemAssigned when no caller-owned private DNS zone is supplied."
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.aks_cluster) == 0
    error_message = "No aks_cluster UAMI must be created without a caller-owned private DNS zone."
  }

  assert {
    condition     = length(azurerm_role_assignment.aks_cluster_vnet_network_contributor) == 0
    error_message = "No VNet Network Contributor role assignment must be created without a caller-owned private DNS zone."
  }
}

run "aks_private_cluster_with_system_dns_zone_keeps_system_assigned_identity" {
  command = plan

  variables {
    aks_private_cluster_enabled = true
    aks_private_dns_zone_id     = "System"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].private_dns_zone_id == "System"
    error_message = "private_dns_zone_id must render the \"System\" sentinel verbatim."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].identity[0].type == "SystemAssigned"
    error_message = "The \"System\" sentinel must not switch the cluster identity to UserAssigned."
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.aks_cluster) == 0
    error_message = "No aks_cluster UAMI must be created for the \"System\" sentinel."
  }

  assert {
    condition     = length(azurerm_role_assignment.aks_cluster_vnet_network_contributor) == 0
    error_message = "No VNet Network Contributor role assignment must be created for the \"System\" sentinel."
  }
}

run "aks_byo_private_dns_zone_switches_identity_and_grants_role" {
  command = plan

  variables {
    aks_private_cluster_enabled = true
    aks_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/privateDnsZones/privatelink.eastus.azmk8s.io"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].identity[0].type == "UserAssigned"
    error_message = "A caller-owned private DNS zone must switch the cluster identity to UserAssigned."
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.aks_cluster) == 1
    error_message = "A caller-owned private DNS zone must create exactly one aks_cluster UAMI."
  }

  assert {
    condition     = length(azurerm_role_assignment.aks_private_dns_zone_contributor) == 1
    error_message = "A caller-owned private DNS zone must create exactly one Private DNS Zone Contributor role assignment."
  }

  assert {
    condition     = azurerm_role_assignment.aks_private_dns_zone_contributor[0].role_definition_name == "Private DNS Zone Contributor"
    error_message = "The role assignment must grant Private DNS Zone Contributor."
  }

  assert {
    condition     = azurerm_role_assignment.aks_private_dns_zone_contributor[0].scope == var.aks_private_dns_zone_id
    error_message = "The role assignment must be scoped to the supplied private DNS zone."
  }

  assert {
    condition     = length(azurerm_role_assignment.aks_cluster_vnet_network_contributor) == 1
    error_message = "A caller-owned private DNS zone must create exactly one VNet Network Contributor role assignment."
  }

  assert {
    condition     = azurerm_role_assignment.aks_cluster_vnet_network_contributor[0].role_definition_name == "Network Contributor"
    error_message = "The VNet role assignment must grant Network Contributor."
  }

  assert {
    condition     = azurerm_role_assignment.aks_cluster_vnet_network_contributor[0].scope == var.vnet_id
    error_message = "The VNet role assignment must be scoped to var.vnet_id: AKS links the caller-owned zone to the cluster VNet, which a subnet-scoped grant does not cover."
  }
}

run "aks_private_dns_zone_custom_identity_override_true_forces_custom_identity" {
  command = plan

  variables {
    aks_private_cluster_enabled          = true
    aks_private_dns_zone_id              = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ntest-rg/providers/Microsoft.Network/privateDnsZones/privatelink.eastus.azmk8s.io"
    aks_private_dns_zone_custom_identity = true
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].identity[0].type == "UserAssigned"
    error_message = "aks_private_dns_zone_custom_identity = true must switch the cluster identity to UserAssigned when explicitly set, driving the decision from the plan-known override rather than a comparison on aks_private_dns_zone_id's value."
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.aks_cluster) == 1
    error_message = "aks_private_dns_zone_custom_identity = true must create the aks_cluster UAMI."
  }
}

run "rejects_aks_private_dns_zone_custom_identity_true_without_a_zone_id" {
  command = plan

  variables {
    aks_private_cluster_enabled          = true
    aks_private_dns_zone_id              = "System"
    aks_private_dns_zone_custom_identity = true
  }

  expect_failures = [
    var.aks_private_dns_zone_custom_identity,
  ]
}

run "aks_private_dns_zone_custom_identity_override_false_keeps_system_assigned" {
  command = plan

  variables {
    aks_private_cluster_enabled          = true
    aks_private_dns_zone_id              = "System"
    aks_private_dns_zone_custom_identity = false
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].identity[0].type == "SystemAssigned"
    error_message = "aks_private_dns_zone_custom_identity = false must keep SystemAssigned when aks_private_dns_zone_id is \"System\"."
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.aks_cluster) == 0
    error_message = "aks_private_dns_zone_custom_identity = false must not create the aks_cluster UAMI."
  }
}

run "rejects_aks_private_dns_zone_custom_identity_false_with_a_real_zone_id" {
  command = plan

  variables {
    aks_private_cluster_enabled          = true
    aks_private_dns_zone_id              = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/privateDnsZones/privatelink.eastus.azmk8s.io"
    aks_private_dns_zone_custom_identity = false
  }

  expect_failures = [
    var.aks_private_dns_zone_custom_identity,
  ]
}

run "rejects_malformed_aks_private_dns_zone_id" {
  command = plan

  variables {
    aks_private_cluster_enabled = true
    aks_private_dns_zone_id     = "not-a-resource-id"
  }

  expect_failures = [
    var.aks_private_dns_zone_id,
  ]
}

run "rejects_aks_private_dns_zone_id_without_private_cluster" {
  command = plan

  variables {
    aks_private_dns_zone_id = "System"
  }

  expect_failures = [
    var.aks_private_dns_zone_id,
  ]
}

run "rejects_aks_private_dns_zone_id_none" {
  command = plan

  variables {
    aks_private_cluster_enabled = true
    aks_private_dns_zone_id     = "None"
  }

  expect_failures = [
    var.aks_private_dns_zone_id,
  ]
}

run "aks_entra_rbac_renders_role_based_access_control" {
  command = plan

  variables {
    aks_entra_rbac = {
      admin_group_object_ids = ["11111111-1111-1111-1111-111111111111"]
    }
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n[0].azure_active_directory_role_based_access_control) == 1
    error_message = "azure_active_directory_role_based_access_control block must render when var.aks_entra_rbac is set."
  }

  assert {
    condition = (
      length(azurerm_kubernetes_cluster.n8n[0].azure_active_directory_role_based_access_control[0].admin_group_object_ids) == 1 &&
      contains(azurerm_kubernetes_cluster.n8n[0].azure_active_directory_role_based_access_control[0].admin_group_object_ids, "11111111-1111-1111-1111-111111111111")
    )
    error_message = "admin_group_object_ids must render the supplied list."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].azure_active_directory_role_based_access_control[0].azure_rbac_enabled == true
    error_message = "azure_rbac_enabled must default to true."
  }
}

run "accepts_empty_aks_entra_rbac_admin_group_object_ids_with_azure_rbac_enabled" {
  command = plan

  variables {
    aks_entra_rbac = {
      admin_group_object_ids = []
    }
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n[0].azure_active_directory_role_based_access_control) == 1
    error_message = "An empty admin_group_object_ids list must be accepted when azure_rbac_enabled defaults to true; authorization can then come entirely from caller-managed azurerm_role_assignment resources."
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n[0].azure_active_directory_role_based_access_control[0].admin_group_object_ids) == 0
    error_message = "admin_group_object_ids must render as an empty list."
  }
}

run "rejects_empty_aks_entra_rbac_admin_group_object_ids_without_azure_rbac" {
  command = plan

  variables {
    aks_entra_rbac = {
      admin_group_object_ids = []
      azure_rbac_enabled     = false
    }
  }

  expect_failures = [
    var.aks_entra_rbac,
  ]
}

run "rejects_local_account_disabled_without_entra_rbac" {
  command = plan

  variables {
    aks_local_account_disabled = true
  }

  expect_failures = [
    var.aks_local_account_disabled,
  ]
}

run "accepts_local_account_disabled_with_entra_rbac" {
  command = plan

  variables {
    aks_entra_rbac = {
      admin_group_object_ids = ["11111111-1111-1111-1111-111111111111"]
    }
    aks_local_account_disabled = true
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].local_account_disabled == true
    error_message = "local_account_disabled must render true when paired with a non-null aks_entra_rbac."
  }
}

run "explicit_null_aks_hardening_inputs_fall_back_to_defaults" {
  command = plan

  variables {
    aks_private_cluster_enabled = null
    aks_local_account_disabled  = null
    aks_outbound_type           = null
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].private_cluster_enabled == false
    error_message = "aks_private_cluster_enabled is nullable = false, so an explicit null must fall back to false."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].local_account_disabled == false
    error_message = "aks_local_account_disabled is nullable = false, so an explicit null must fall back to false."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].network_profile[0].outbound_type == "loadBalancer"
    error_message = "aks_outbound_type is nullable = false, so an explicit null must fall back to \"loadBalancer\"."
  }
}

run "rejects_invalid_aks_outbound_type" {
  command = plan

  variables {
    aks_outbound_type = "notAType"
  }

  expect_failures = [
    var.aks_outbound_type,
  ]
}

run "renders_user_defined_routing_outbound_type" {
  command = plan

  variables {
    aks_outbound_type = "userDefinedRouting"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].network_profile[0].outbound_type == "userDefinedRouting"
    error_message = "network_profile.outbound_type must render the supplied value."
  }
}

run "rejects_invalid_aks_network_policy" {
  command = plan

  variables {
    aks_network_policy = "notAPolicy"
  }

  expect_failures = [
    var.aks_network_policy,
  ]
}

run "renders_cilium_network_policy_with_matching_data_plane" {
  command = plan

  variables {
    aks_network_policy = "cilium"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].network_profile[0].network_policy == "cilium"
    error_message = "network_profile.network_policy must render \"cilium\"."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].network_profile[0].network_data_plane == "cilium"
    error_message = "network_profile.network_data_plane must switch to \"cilium\" whenever network_policy is \"cilium\" (Azure requires the two to match)."
  }
}

run "renders_azure_network_policy_keeps_azure_data_plane" {
  command = plan

  variables {
    aks_network_policy = "azure"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].network_profile[0].network_policy == "azure"
    error_message = "network_profile.network_policy must render \"azure\"."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.n8n[0].network_profile[0].network_data_plane == "azure"
    error_message = "network_profile.network_data_plane must stay \"azure\" for the azure and calico policies."
  }
}

run "warns_when_aks_hardening_inputs_are_inert_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_private_cluster_enabled                  = true
  }

  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

run "accepts_inert_aks_private_cluster_combinations_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_private_cluster_enabled                  = true
    aks_api_authorized_ip_ranges                 = ["203.0.113.0/24"]
    aks_private_dns_zone_custom_identity         = true
  }

  # Only the non-failing ownership check fires: the private-cluster/authorized
  # range conflict and the custom-identity-without-zone rule are gated on
  # create_aks, because the module manages no cluster in this mode.
  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

run "accepts_inert_aks_private_dns_zone_without_private_cluster_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_private_dns_zone_id                      = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/privateDnsZones/privatelink.eastus.azmk8s.io"
    aks_private_dns_zone_custom_identity         = false
  }

  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

# ── PostgreSQL topologies (align-azure-with-aws-capabilities section 3) ──────

run "managed_postgres_resources_in_plan" {
  command = plan

  override_resource {
    target          = azurerm_private_dns_zone.postgres[0]
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/privateDnsZones/privatelink.postgres.database.azure.com"
    }
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].name == local.postgres_server_name
    error_message = "Managed PostgreSQL Flexible Server name must equal local.postgres_server_name."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].public_network_access_enabled == false
    error_message = "Managed PostgreSQL Flexible Server must have public network access disabled."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].delegated_subnet_id == var.postgres_subnet_id
    error_message = "Managed PostgreSQL Flexible Server must be delegated to var.postgres_subnet_id."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].sku_name == var.pg_sku_name
    error_message = "Managed PostgreSQL Flexible Server sku_name must equal var.pg_sku_name."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].version == "18"
    error_message = "Managed PostgreSQL Flexible Server must default to PostgreSQL 18 (issue #103: n8n 3.x warns on 16; matches terraform-aws-n8n)."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].auto_grow_enabled == var.pg_storage_auto_grow_enabled
    error_message = "Managed PostgreSQL Flexible Server auto_grow_enabled must equal var.pg_storage_auto_grow_enabled (default false)."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].backup_retention_days == var.pg_backup_retention_days
    error_message = "Managed PostgreSQL Flexible Server backup_retention_days must equal var.pg_backup_retention_days (default 7)."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].geo_redundant_backup_enabled == var.pg_geo_redundant_backup_enabled
    error_message = "Managed PostgreSQL Flexible Server geo_redundant_backup_enabled must equal var.pg_geo_redundant_backup_enabled (default false)."
  }

  assert {
    condition     = length(azurerm_postgresql_flexible_server.n8n[0].high_availability) == 0
    error_message = "high_availability block must be omitted when var.pg_enable_high_availability is false (the default)."
  }

  assert {
    condition     = length(azurerm_postgresql_flexible_server.n8n[0].maintenance_window) == 0
    error_message = "maintenance_window block must be omitted when var.pg_maintenance_window is null (the default)."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server_database.n8n[0].name == "n8n"
    error_message = "Managed PostgreSQL database name must be 'n8n'."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server_configuration.uuid_ossp[0].value == "UUID-OSSP"
    error_message = "azure.extensions allowlist must include UUID-OSSP."
  }

  assert {
    condition     = azurerm_private_dns_zone.postgres[0].name == "privatelink.postgres.database.azure.com"
    error_message = "PostgreSQL private DNS zone name must be exactly 'privatelink.postgres.database.azure.com'."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].private_dns_zone_id == azurerm_private_dns_zone.postgres[0].id
    error_message = "The Flexible Server must attach to the module-managed postgres private DNS zone when postgres_private_dns_zone_id is not set."
  }

  assert {
    condition     = azurerm_private_dns_zone_virtual_network_link.postgres[0].private_dns_zone_id == azurerm_private_dns_zone.postgres[0].id
    error_message = "The postgres VNet link must address the module-managed zone by its ID (azurerm 5.x)."
  }

  assert {
    condition     = local.postgres_connection.port == 5432
    error_message = "local.postgres_connection.port must be 5432 when create_database = true."
  }

  assert {
    condition     = local.postgres_connection.database == "n8n"
    error_message = "local.postgres_connection.database must be 'n8n' when create_database = true."
  }
}

run "caller_supplied_postgres_private_dns_zone_id_skips_managed_zone" {
  command = plan

  variables {
    create_postgres_private_dns_zone = false
    postgres_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.postgres.database.azure.com"
  }

  assert {
    condition     = length(azurerm_private_dns_zone.postgres) == 0
    error_message = "No postgres private DNS zone must be created when create_postgres_private_dns_zone = false."
  }

  assert {
    condition     = length(azurerm_private_dns_zone_virtual_network_link.postgres) == 0
    error_message = "No postgres private DNS zone VNet link must be created when create_postgres_private_dns_zone = false."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].private_dns_zone_id == var.postgres_private_dns_zone_id
    error_message = "The postgres resource must attach to the caller-supplied postgres_private_dns_zone_id."
  }
}

run "accepts_non_privatelink_mixed_case_name_for_postgres_private_dns_zone_id" {
  command = plan

  variables {
    create_postgres_private_dns_zone = false
    postgres_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/n8n.Private.Postgres.Database.Azure.com"
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].private_dns_zone_id == var.postgres_private_dns_zone_id
    error_message = "A valid non privatelink mixed case name zone must be accepted and attached."
  }
}

run "rejects_wrong_zone_name_for_postgres_private_dns_zone_id" {
  command = plan

  variables {
    create_postgres_private_dns_zone = false
    postgres_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.postgres.wrong.name"
  }

  expect_failures = [
    var.postgres_private_dns_zone_id,
  ]
}

run "rejects_malformed_postgres_private_dns_zone_id" {
  command = plan

  variables {
    create_postgres_private_dns_zone = false
    postgres_private_dns_zone_id     = "not-a-resource-id"
  }

  expect_failures = [
    var.postgres_private_dns_zone_id,
  ]
}

run "rejects_create_postgres_private_dns_zone_false_without_zone_id" {
  command = plan

  variables {
    create_postgres_private_dns_zone = false
  }

  expect_failures = [
    var.postgres_private_dns_zone_id,
  ]
}

run "warns_when_postgres_private_dns_zone_id_set_while_module_owns_zone" {
  command = plan

  variables {
    postgres_private_dns_zone_id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.postgres.database.azure.com"
  }

  expect_failures = [
    check.postgres_private_dns_zone_inputs_ignored,
  ]

  assert {
    condition     = length(azurerm_private_dns_zone.postgres) == 1
    error_message = "The module must keep creating its own postgres zone while create_postgres_private_dns_zone = true, even when a zone ID is supplied."
  }
}

run "warns_when_postgres_private_dns_zone_inputs_set_with_create_database_false" {
  command = plan

  variables {
    create_database                  = false
    postgres_external_host           = "external-pg.example.com"
    postgres_external_username       = "n8n_app"
    postgres_external_password       = "super-secret-external-password"
    create_postgres_private_dns_zone = false
    postgres_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.postgres.database.azure.com"
  }

  expect_failures = [
    check.postgres_private_dns_zone_inputs_ignored,
  ]

  assert {
    condition     = length(azurerm_private_dns_zone.postgres) == 0
    error_message = "No postgres private DNS zone must be created when create_database = false."
  }
}

run "rejects_postgres_private_dns_zone_named_after_the_server" {
  command = plan

  variables {
    create_postgres_private_dns_zone = false
    postgres_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/N8NTest-Postgres.Postgres.Database.Azure.com"
  }

  expect_failures = [
    azurerm_postgresql_flexible_server.n8n,
  ]
}

# Regression for the null-inferred ownership the first draft of these inputs
# used: a zone ID created in the same configuration made the zone and
# VNet-link counts unknown and failed the plan. The fixture creates the
# zones and calls this module with their (plan-time-unknown) IDs; the run
# passes only if that plan succeeds. No assert can reach resources inside
# the fixture's module call, so plan success is the assertion.
run "caller_owned_private_dns_zones_created_in_the_same_apply" {
  command = plan

  module {
    source = "./tests/fixtures/private-dns-zones"
  }
}

run "managed_postgres_high_availability_and_maintenance_window_render" {
  command = plan

  variables {
    pg_enable_high_availability = true
    pg_primary_zone             = "1"
    pg_standby_zone             = "2"
    pg_maintenance_window = {
      day_of_week  = 0
      start_hour   = 2
      start_minute = 30
    }
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].high_availability[0].mode == "ZoneRedundant"
    error_message = "high_availability.mode must be ZoneRedundant when var.pg_enable_high_availability is true."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].high_availability[0].standby_availability_zone == "2"
    error_message = "high_availability.standby_availability_zone must equal var.pg_standby_zone."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].zone == "1"
    error_message = "zone must equal var.pg_primary_zone."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].maintenance_window[0].day_of_week == 0
    error_message = "maintenance_window.day_of_week must equal the supplied var.pg_maintenance_window.day_of_week."
  }
}

run "rejects_high_availability_with_burstable_sku" {
  command = plan

  variables {
    pg_enable_high_availability = true
    pg_sku_name                 = "B_Standard_B1ms"
  }

  expect_failures = [
    var.pg_enable_high_availability,
    check.postgres_pool_size_fits_known_max_connections,
  ]
}

run "rejects_high_availability_with_identical_zones" {
  command = plan

  variables {
    pg_enable_high_availability = true
    pg_primary_zone             = "1"
    pg_standby_zone             = "1"
  }

  expect_failures = [
    var.pg_standby_zone,
  ]
}

run "rejects_malformed_pg_maintenance_window" {
  command = plan

  variables {
    pg_maintenance_window = {
      day_of_week  = 7
      start_hour   = 2
      start_minute = 30
    }
  }

  expect_failures = [
    var.pg_maintenance_window,
  ]
}

run "rejects_pg_backup_retention_days_below_floor" {
  command = plan

  variables {
    pg_backup_retention_days = 3
  }

  expect_failures = [
    var.pg_backup_retention_days,
  ]
}

run "pg_backup_retention_days_null_falls_back_to_default" {
  command = plan

  variables {
    pg_backup_retention_days = null
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].backup_retention_days == 7
    error_message = "pg_backup_retention_days = null must resolve to the default of 7, not fail validation (port-aws-050-enhancements)."
  }
}

run "pg_storage_auto_grow_enabled_renders_on_managed_server" {
  command = plan

  variables {
    pg_storage_auto_grow_enabled = true
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].auto_grow_enabled == true
    error_message = "auto_grow_enabled must be true when var.pg_storage_auto_grow_enabled is true."
  }
}

run "pg_storage_drift_guard_disabled_by_default_creates_no_data_source" {
  command = plan

  variables {
    pg_storage_auto_grow_enabled = true
  }

  assert {
    condition     = length(data.azurerm_postgresql_flexible_server.current) == 0
    error_message = "No live-storage data source must be read when pg_storage_drift_guard_enabled is false (the default)."
  }
}

run "pg_storage_drift_guard_reads_live_storage_even_when_autogrow_is_currently_off" {
  command = plan

  variables {
    pg_storage_auto_grow_enabled   = false
    pg_storage_drift_guard_enabled = true
  }

  assert {
    condition     = length(data.azurerm_postgresql_flexible_server.current) == 1
    error_message = "The live-storage data source must still be read when the drift guard is enabled even if pg_storage_auto_grow_enabled is currently false: a server that already auto-grew keeps its larger live storage_mb after autogrow is turned back off, and the guard must keep catching that drift."
  }
}

run "pg_storage_drift_guard_ignored_without_managed_database" {
  command = plan

  variables {
    create_database                = false
    postgres_external_host         = "postgres.external.example.com"
    postgres_external_username     = "n8n"
    postgres_external_password     = "test-password"
    pg_storage_drift_guard_enabled = true
  }

  assert {
    condition     = length(data.azurerm_postgresql_flexible_server.current) == 0
    error_message = "No live-storage data source must be read when create_database = false, regardless of pg_storage_drift_guard_enabled: the module manages no Flexible Server to read in that mode."
  }

  expect_failures = [
    check.postgres_tuning_requires_module_managed_database,
  ]
}

run "pg_storage_drift_guard_passes_when_pg_storage_mb_covers_the_live_size" {
  command = plan

  variables {
    pg_storage_auto_grow_enabled   = true
    pg_storage_drift_guard_enabled = true
    pg_storage_mb                  = 65536
  }

  override_data {
    target = data.azurerm_postgresql_flexible_server.current[0]
    values = {
      storage_mb = 65536
    }
  }

  assert {
    condition     = length(data.azurerm_postgresql_flexible_server.current) == 1
    error_message = "The live-storage data source must be read when both autogrow and the drift guard are enabled."
  }
}

run "pg_storage_drift_guard_blocks_apply_when_pg_storage_mb_is_stale" {
  command = plan

  variables {
    pg_storage_auto_grow_enabled   = true
    pg_storage_drift_guard_enabled = true
    pg_storage_mb                  = 32768
  }

  override_data {
    target = data.azurerm_postgresql_flexible_server.current[0]
    values = {
      storage_mb = 65536
    }
  }

  expect_failures = [azurerm_postgresql_flexible_server.n8n[0]]
}

run "rejects_pg_storage_auto_grow_enabled_without_managed_database" {
  command = plan

  variables {
    create_database              = false
    postgres_external_host       = "postgres.external.example.com"
    postgres_external_username   = "n8n_app"
    postgres_external_password   = "synthetic-external-postgres-password"
    pg_storage_auto_grow_enabled = true
  }

  expect_failures = [
    check.postgres_tuning_requires_module_managed_database,
  ]
}

# ── External PostgreSQL path ─────────────────────────────────────────────────

run "external_postgres_plan_creates_no_server_resources" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "external-pg.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "super-secret-external-password"
    postgres_external_database = "n8n_external"
    postgres_external_port     = 5433
    postgres_external_ssl_mode = "verify-full"
  }

  assert {
    condition     = length(azurerm_postgresql_flexible_server.n8n) == 0
    error_message = "No managed PostgreSQL Flexible Server must be created when create_database = false."
  }

  assert {
    condition     = length(azurerm_private_dns_zone.postgres) == 0
    error_message = "No PostgreSQL private DNS zone must be created when create_database = false."
  }

  assert {
    condition     = length(random_password.postgres_admin) == 0
    error_message = "No admin password must be generated when create_database = false."
  }

  assert {
    condition     = local.postgres_connection.host == "external-pg.example.com"
    error_message = "local.postgres_connection.host must equal postgres_external_host when create_database = false."
  }

  assert {
    condition     = local.postgres_connection.port == 5433
    error_message = "local.postgres_connection.port must equal postgres_external_port when create_database = false."
  }

  assert {
    condition     = local.postgres_connection.database == "n8n_external"
    error_message = "local.postgres_connection.database must equal postgres_external_database when create_database = false."
  }

  assert {
    condition     = local.postgres_connection.username == "n8n_app"
    error_message = "local.postgres_connection.username must equal postgres_external_username when create_database = false."
  }

  assert {
    condition     = local.postgres_connection.password == "super-secret-external-password"
    error_message = "local.postgres_connection.password must equal postgres_external_password when create_database = false."
  }

  assert {
    condition     = local.postgres_connection.ssl_mode == "verify-full"
    error_message = "local.postgres_connection.ssl_mode must equal postgres_external_ssl_mode when create_database = false."
  }
}

run "rejects_external_postgres_without_host" {
  command = plan

  variables {
    create_database = false
  }

  expect_failures = [
    var.postgres_external_host,
    var.postgres_external_username,
    var.postgres_external_password,
  ]
}

run "rejects_malformed_postgres_external_ssl_mode" {
  command = plan

  variables {
    postgres_external_ssl_mode = "maybe"
  }

  expect_failures = [
    var.postgres_external_ssl_mode,
  ]
}

# ── Managed PostgreSQL TLS mode and CA bundle (issue #25) ────────────────────

run "managed_postgres_defaults_to_require" {
  command = plan

  assert {
    condition     = local.postgres_connection.ssl_mode == "require"
    error_message = "local.postgres_connection.ssl_mode must default to require on the managed path."
  }
}

run "managed_postgres_verify_full_sets_ssl_mode" {
  command = plan

  variables {
    postgres_managed_ssl_mode = "verify-full"
  }

  assert {
    condition     = local.postgres_connection.ssl_mode == "verify-full"
    error_message = "local.postgres_connection.ssl_mode must equal postgres_managed_ssl_mode on the managed path."
  }
}

run "rejects_malformed_postgres_managed_ssl_mode" {
  command = plan

  variables {
    postgres_managed_ssl_mode = "disable"
  }

  expect_failures = [
    var.postgres_managed_ssl_mode,
  ]
}

# The CA reaches n8n through the chart-native database.ssl.ca value, which the
# chart renders into its ConfigMap as DB_POSTGRESDB_SSL_CA. Keeping it inside
# the Helm release is what lets a Helm rollback of a failed upgrade (by hand,
# or automatically with n8n_helm_atomic = true) restore the previous CA, so
# no module-managed Secret, volume, mount, _FILE entry, or extra checksum
# annotation may render.
run "postgres_ssl_ca_pem_reaches_the_chart_with_ssl_enabled" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "external-pg.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "super-secret-external-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    postgres_external_ssl_mode = "verify-full"
    postgres_ssl_ca_pem        = "-----BEGIN CERTIFICATE-----\nMIIFake\n-----END CERTIFICATE-----\n"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).database.ssl.ca == "-----BEGIN CERTIFICATE-----\nMIIFake\n-----END CERTIFICATE-----"
    error_message = "database.ssl.ca must carry the caller-supplied PEM, whitespace-trimmed."
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).database.ssl.enabled == true && yamldecode(helm_release.n8n[0].values[0]).database.ssl.rejectUnauthorized == true
    error_message = "verify-full must render database.ssl.enabled and rejectUnauthorized as true alongside the CA."
  }

  assert {
    condition     = !contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.shared), "DB_POSTGRESDB_SSL_CA_FILE") && !contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.shared), "DB_POSTGRESDB_SSL_CA")
    error_message = "The CA must not be delivered through env.shared; DB_POSTGRESDB_SSL_CA comes from the chart ConfigMap only."
  }

  assert {
    condition     = length([for v in yamldecode(helm_release.n8n[0].values[0]).extraVolumes : v if v.name == "postgres-ssl-ca"]) == 0 && !contains(keys(yamldecode(helm_release.n8n[0].values[0])), "podAnnotations")
    error_message = "No module-managed CA volume or checksum podAnnotation may render; the chart's own checksum/config annotation rolls the pods on a CA change."
  }
}

run "postgres_ssl_ca_pem_trimmed_value_is_stable" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "external-pg.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "super-secret-external-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    postgres_external_ssl_mode = "verify-full"
    postgres_ssl_ca_pem        = "\n  -----BEGIN CERTIFICATE-----\nMIIFake\n-----END CERTIFICATE-----\n\n"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).database.ssl.ca == "-----BEGIN CERTIFICATE-----\nMIIFake\n-----END CERTIFICATE-----"
    error_message = "Leading and trailing whitespace must not change the rendered CA, so whitespace-only edits do not roll the pods."
  }
}

run "postgres_ssl_ca_pem_null_renders_no_ca" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "external-pg.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "super-secret-external-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    postgres_external_ssl_mode = "verify-full"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = !contains(keys(yamldecode(helm_release.n8n[0].values[0]).database.ssl), "ca")
    error_message = "database.ssl.ca must not render when postgres_ssl_ca_pem is null."
  }
}

run "rejects_empty_postgres_ssl_ca_pem" {
  command = plan

  variables {
    postgres_ssl_ca_pem = "   "
  }

  expect_failures = [
    var.postgres_ssl_ca_pem,
  ]
}

# DB_POSTGRESDB_SSL_CA reaches every n8n container as one environment
# variable; Linux refuses to exec above 131072 bytes for NAME=value plus NUL,
# so the trimmed value may be at most 131050 bytes (issue #62).
run "rejects_postgres_ssl_ca_pem_over_environment_variable_limit" {
  command = plan

  variables {
    postgres_ssl_ca_pem = format("%0131051d", 0)
  }

  expect_failures = [
    var.postgres_ssl_ca_pem,
  ]
}

# length() counts a CRLF pair as one grapheme cluster, but the chart passes
# both bytes through. 2016 lines of 64 characters joined by CRLF are 131039
# graphemes (under the limit) but 133054 bytes (over it) after trimming.
# range() caps at 1024 values, so the lines come from replace().
run "rejects_crlf_postgres_ssl_ca_pem_over_limit_in_bytes" {
  command = plan

  variables {
    postgres_ssl_ca_pem = replace(format("%02016d", 0), "0", "${format("%064d", 1)}\r\n")
  }

  expect_failures = [
    var.postgres_ssl_ca_pem,
  ]
}

# "ő" is one character but two UTF-8 bytes: 131050 characters, 131051 bytes.
# Runs in verify-full, where the CA reaches the pods; the CRLF run above
# keeps the default require mode to cover the modes that ignore it.
run "rejects_multibyte_postgres_ssl_ca_pem_over_limit_in_bytes" {
  command = plan

  variables {
    postgres_managed_ssl_mode = "verify-full"
    postgres_ssl_ca_pem       = "ő${format("%0131049d", 0)}"
  }

  expect_failures = [
    var.postgres_ssl_ca_pem,
  ]
}

# RFC 7468 allows explanatory text outside the BEGIN/END lines, and Node's
# TLS stack ignores it, so non-ASCII labels (common in bundles cut from
# Mozilla's CA list) must pass. "ő" plus 131048 characters is exactly
# 131050 bytes.
run "accepts_non_ascii_postgres_ssl_ca_pem_at_byte_limit" {
  command = plan

  variables {
    postgres_managed_ssl_mode = "verify-ca"
    postgres_ssl_ca_pem       = "ő${format("%0131048d", 0)}"
  }

  assert {
    condition     = local.postgres_ssl_ca_values.ca == "ő${format("%0131048d", 0)}"
    error_message = "A non-ASCII CA bundle of exactly 131050 bytes must pass validation and reach database.ssl.ca unchanged."
  }
}

# The limit is measured after trimming, because the trimmed value is what
# reaches the chart: 131050 characters plus surrounding whitespace passes.
run "accepts_postgres_ssl_ca_pem_at_environment_variable_limit" {
  command = plan

  variables {
    postgres_managed_ssl_mode = "verify-ca"
    postgres_ssl_ca_pem       = "\n${format("%0131050d", 0)}\n\n"
  }

  assert {
    condition     = length(local.postgres_ssl_ca_values.ca) == 131050
    error_message = "A CA bundle of exactly 131050 characters after trimming must pass validation and reach database.ssl.ca."
  }
}

# With ssl_mode = "disable", any non-empty CA would make n8n build a TLS
# options object with its default rejectUnauthorized = true (the chart omits
# DB_POSTGRESDB_SSL_REJECT_UNAUTHORIZED when SSL is disabled), turning on
# verified TLS against a server the caller declared plaintext. The CA must be
# ignored entirely, with only the advisory check firing.
run "postgres_ssl_ca_pem_ignored_when_ssl_mode_is_disable" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "external-pg.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "super-secret-external-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    postgres_external_ssl_mode = "disable"
    postgres_ssl_ca_pem        = "-----BEGIN CERTIFICATE-----\nMIIFake\n-----END CERTIFICATE-----\n"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = !contains(keys(yamldecode(helm_release.n8n[0].values[0]).database.ssl), "ca") && yamldecode(helm_release.n8n[0].values[0]).database.ssl.enabled == false
    error_message = "database.ssl.ca must not render when the effective ssl_mode is disable; a CA alone makes n8n turn on verified TLS."
  }

  assert {
    condition     = length([for k in keys(yamldecode(helm_release.n8n[0].values[0]).env.shared) : k if startswith(k, "DB_POSTGRESDB_SSL")]) == 0
    error_message = "No DB_POSTGRESDB_SSL_* entry may render in env.shared when the effective ssl_mode is disable."
  }

  expect_failures = [
    check.postgres_ssl_ca_requires_verify_mode,
  ]
}

run "postgres_ssl_ca_pem_ignored_when_ssl_mode_is_require" {
  command = plan

  variables {
    postgres_ssl_ca_pem = "-----BEGIN CERTIFICATE-----\nMIIFake\n-----END CERTIFICATE-----\n"
  }

  assert {
    condition     = length(local.postgres_ssl_ca_values) == 0
    error_message = "The CA must be ignored (no database.ssl.ca value) when the effective ssl_mode is require."
  }

  expect_failures = [
    check.postgres_ssl_ca_requires_verify_mode,
  ]
}

run "postgres_ssl_ca_pem_delivered_for_managed_verify_ca" {
  command = plan

  variables {
    postgres_managed_ssl_mode = "verify-ca"
    postgres_ssl_ca_pem       = "-----BEGIN CERTIFICATE-----\nMIIFake\n-----END CERTIFICATE-----\n"
  }

  assert {
    condition     = local.postgres_ssl_ca_values.ca == "-----BEGIN CERTIFICATE-----\nMIIFake\n-----END CERTIFICATE-----"
    error_message = "The CA must reach database.ssl.ca on the managed path when postgres_managed_ssl_mode is verify-ca."
  }
}

run "warns_on_postgres_managed_ssl_mode_without_managed_database" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    postgres_managed_ssl_mode  = "verify-full"
  }

  expect_failures = [
    check.postgres_tuning_requires_module_managed_database,
  ]
}

run "rejects_malformed_pg_admin_username" {
  command = plan

  variables {
    pg_admin_username = "admin"
  }

  expect_failures = [
    var.pg_admin_username,
  ]
}

run "rejects_postgres_pool_size_below_floor" {
  command = plan

  variables {
    postgres_pool_size = 0
  }

  expect_failures = [
    var.postgres_pool_size,
  ]
}

# ── postgres_pool_size vs. known max_connections (issue #30) ───────────────

run "default_pool_size_fits_known_max_connections" {
  command = plan

  assert {
    condition     = local.pg_max_user_connections_known == 844
    error_message = "GP_Standard_D2s_v3 (the default pg_sku_name) must resolve to 844 known max user connections."
  }

  assert {
    condition     = local.n8n_pg_peak_connections == 240
    error_message = "Default ceilings (main 6 + worker 10 + webhook 8 = 24) x postgres_pool_size 10 must be 240, got ${local.n8n_pg_peak_connections}."
  }
}

run "burstable_sku_warns_when_pool_budget_exceeds_known_max_connections" {
  command = plan

  variables {
    pg_sku_name        = "B_Standard_B1ms"
    postgres_pool_size = 10
  }

  expect_failures = [check.postgres_pool_size_fits_known_max_connections]

  assert {
    condition     = local.pg_max_user_connections_known == 35 && local.n8n_pg_peak_connections == 240
    error_message = "B_Standard_B1ms's 35 known user connections must be exceeded by the default ceilings' 240-connection budget."
  }
}

run "burstable_sku_stays_clean_at_a_sandbox_sized_budget" {
  command = plan

  variables {
    pg_sku_name                  = "B_Standard_B1ms"
    postgres_pool_size           = 3
    n8n_main_hpa_min_replicas    = 1
    n8n_worker_keda_min_replicas = 1
    n8n_worker_keda_max_replicas = 1
    n8n_webhook_hpa_min_replicas = 1
    n8n_webhook_hpa_max_replicas = 1
  }

  # n8n_main_hpa_max_replicas stays at its default (6) on purpose: single-main
  # mode must clamp the modeled main ceiling to 1 regardless.
  assert {
    condition     = local.n8n_main_hpa_effective_max_replicas == 1
    error_message = "Single-main mode must clamp the modeled main ceiling to 1 even with n8n_main_hpa_max_replicas left at its default."
  }

  assert {
    condition     = local.n8n_pg_peak_connections == 9 && local.n8n_pg_peak_connections <= local.pg_max_user_connections_known
    error_message = "The docs/sandbox.md profile (1 main + 1 worker + 1 webhook at pool_size 3) must fit within B_Standard_B1ms's 35 user connections."
  }
}

run "connection_budget_stays_silent_at_exactly_the_known_limit" {
  command = plan

  variables {
    pg_sku_name                  = "B_Standard_B1ms"
    postgres_pool_size           = 1
    n8n_main_hpa_min_replicas    = 1
    n8n_worker_keda_min_replicas = 1
    n8n_worker_keda_max_replicas = 33
    n8n_webhook_hpa_min_replicas = 1
    n8n_webhook_hpa_max_replicas = 1
  }

  assert {
    condition     = local.n8n_pg_peak_connections == 35 && local.pg_max_user_connections_known == 35
    error_message = "1 main + 33 workers + 1 webhook at pool_size 1 must model exactly B_Standard_B1ms's 35 user connections, got ${local.n8n_pg_peak_connections}."
  }
}

run "connection_budget_warns_one_above_the_known_limit" {
  command = plan

  variables {
    pg_sku_name                  = "B_Standard_B1ms"
    postgres_pool_size           = 1
    n8n_main_hpa_min_replicas    = 1
    n8n_worker_keda_min_replicas = 1
    n8n_worker_keda_max_replicas = 34
    n8n_webhook_hpa_min_replicas = 1
    n8n_webhook_hpa_max_replicas = 1
  }

  expect_failures = [check.postgres_pool_size_fits_known_max_connections]

  assert {
    condition     = local.n8n_pg_peak_connections == 36
    error_message = "1 main + 34 workers + 1 webhook at pool_size 1 must model 36 connections, got ${local.n8n_pg_peak_connections}."
  }
}

run "connection_budget_counts_a_paused_replica_count_above_the_worker_max" {
  command = plan

  variables {
    pg_sku_name                          = "B_Standard_B1ms"
    postgres_pool_size                   = 1
    n8n_main_hpa_min_replicas            = 1
    n8n_worker_keda_min_replicas         = 1
    n8n_worker_keda_max_replicas         = 1
    n8n_webhook_hpa_min_replicas         = 1
    n8n_webhook_hpa_max_replicas         = 1
    n8n_worker_keda_pause                = true
    n8n_worker_keda_paused_replica_count = 34
  }

  expect_failures = [check.postgres_pool_size_fits_known_max_connections]

  assert {
    condition     = local.n8n_worker_modeled_max_replicas == 34 && local.n8n_pg_peak_connections == 36
    error_message = "A paused count of 34 above the worker max of 1 must be modeled (worker 34, peak 36), got worker ${local.n8n_worker_modeled_max_replicas} and peak ${local.n8n_pg_peak_connections}."
  }
}

run "connection_budget_keeps_the_worker_max_when_paused_without_a_count" {
  command = plan

  variables {
    n8n_worker_keda_pause = true
  }

  assert {
    condition     = local.n8n_worker_modeled_max_replicas == 10 && local.n8n_pg_peak_connections == 240
    error_message = "Pausing without a paused count freezes workers within the autoscaler maximum, so the worker term must stay at the default 10 (peak 240)."
  }
}

run "connection_budget_resolves_same_row_ds_and_ads_skus" {
  command = plan

  variables {
    pg_sku_name = "GP_Standard_D2ads_v5"
  }

  assert {
    condition     = local.pg_max_user_connections_known == 844
    error_message = "GP_Standard_D2ads_v5 shares the D2s_v3 row on Microsoft's limits page and must resolve to 844 user connections."
  }
}

run "unknown_sku_leaves_the_connection_budget_silent" {
  command = plan

  variables {
    pg_sku_name        = "GP_Standard_D32s_v3"
    postgres_pool_size = 1000
  }

  assert {
    condition     = local.pg_max_user_connections_known == null
    error_message = "An unrecognized pg_sku_name must resolve to a null known-connections lookup rather than a guessed limit."
  }
}

run "connection_budget_check_is_silent_on_the_external_database_path" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "external-pg.example.com"
    postgres_external_username = "n8n"
    postgres_external_password = "correct-horse-battery-staple"
    postgres_pool_size         = 1000
  }

  assert {
    condition     = local.n8n_pg_peak_connections == 24000
    error_message = "The arithmetic still computes on the external path (24 ceiling x 1000), but create_database = false must keep check.postgres_pool_size_fits_known_max_connections silent."
  }
}

run "connection_budget_counts_worker_pools" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools = [
      { name = "gpu", min_replicas = 1, max_replicas = 4 },
      { name = "secteam", min_replicas = 1, max_replicas = 3 },
    ]
  }

  assert {
    condition     = local.n8n_pool_max_replicas_sum == 7 && local.n8n_pg_peak_connections == 310
    error_message = "Worker pool ceilings (4 + 3 = 7) must add to the default 24-pod ceiling, giving 31 x postgres_pool_size 10 = 310, got pool sum ${local.n8n_pool_max_replicas_sum} and peak ${local.n8n_pg_peak_connections}."
  }
}

# ── Section 4: Azure Managed Redis topologies ───────────────────────────────

run "managed_redis_resources_in_plan" {
  command = plan

  override_resource {
    target          = azurerm_private_dns_zone.redis[0]
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/privateDnsZones/privatelink.redis.azure.net"
    }
  }

  assert {
    condition     = azurerm_managed_redis.n8n[0].name == local.redis_name
    error_message = "Managed Azure Managed Redis instance name must equal local.redis_name."
  }

  assert {
    condition     = azurerm_managed_redis.n8n[0].sku_name == var.redis_sku_name
    error_message = "Managed Azure Managed Redis sku_name must equal var.redis_sku_name (default Balanced_B1)."
  }

  assert {
    condition     = azurerm_managed_redis.n8n[0].public_network_access == "Disabled"
    error_message = "Managed Azure Managed Redis instance must have public network access disabled."
  }

  assert {
    condition     = azurerm_managed_redis.n8n[0].high_availability_enabled == var.redis_high_availability_enabled
    error_message = "Managed Azure Managed Redis high_availability_enabled must equal var.redis_high_availability_enabled (default false)."
  }

  assert {
    condition     = azurerm_managed_redis.n8n[0].default_database[0].clustering_policy == "NoCluster"
    error_message = "Managed Azure Managed Redis default_database.clustering_policy must always be NoCluster."
  }

  assert {
    condition     = azurerm_managed_redis.n8n[0].default_database[0].eviction_policy == "NoEviction"
    error_message = "Managed Azure Managed Redis default_database.eviction_policy must equal var.redis_eviction_policy (default NoEviction)."
  }

  assert {
    condition     = azurerm_managed_redis.n8n[0].default_database[0].client_protocol == "Encrypted"
    error_message = "Managed Azure Managed Redis default_database.client_protocol must always be Encrypted (TLS-only)."
  }

  assert {
    condition     = azurerm_managed_redis.n8n[0].default_database[0].access_keys_authentication_enabled == true
    error_message = "Managed Azure Managed Redis default_database.access_keys_authentication_enabled must always be true."
  }

  assert {
    condition     = azurerm_private_dns_zone.redis[0].name == "privatelink.redis.azure.net"
    error_message = "Azure Managed Redis private DNS zone name must be exactly 'privatelink.redis.azure.net'."
  }

  assert {
    condition     = azurerm_private_endpoint.redis[0].subnet_id == var.redis_subnet_id
    error_message = "Redis private endpoint must attach to var.redis_subnet_id."
  }

  assert {
    condition     = azurerm_private_endpoint.redis[0].private_service_connection[0].subresource_names[0] == "redisEnterprise"
    error_message = "Redis private endpoint must target the redisEnterprise subresource."
  }

  assert {
    condition     = azurerm_private_endpoint.redis[0].private_dns_zone_group[0].private_dns_zone_ids[0] == azurerm_private_dns_zone.redis[0].id
    error_message = "The Redis private endpoint must attach to the module-managed redis private DNS zone when redis_private_dns_zone_id is not set."
  }

  assert {
    condition     = azurerm_private_dns_zone_virtual_network_link.redis[0].private_dns_zone_id == azurerm_private_dns_zone.redis[0].id
    error_message = "The Redis VNet link must address the module-managed zone by its ID (azurerm 5.x)."
  }

  assert {
    condition     = local.redis_connection.tls_enabled == true
    error_message = "local.redis_connection.tls_enabled must be true when create_redis = true."
  }

  assert {
    condition     = local.redis_connection.username == null
    error_message = "local.redis_connection.username must be null when create_redis = true (access-key auth has no username)."
  }
}

run "caller_supplied_redis_private_dns_zone_id_skips_managed_zone" {
  command = plan

  variables {
    create_redis_private_dns_zone = false
    redis_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.redis.azure.net"
  }

  assert {
    condition     = length(azurerm_private_dns_zone.redis) == 0
    error_message = "No redis private DNS zone must be created when create_redis_private_dns_zone = false."
  }

  assert {
    condition     = length(azurerm_private_dns_zone_virtual_network_link.redis) == 0
    error_message = "No redis private DNS zone VNet link must be created when create_redis_private_dns_zone = false."
  }

  assert {
    condition     = azurerm_private_endpoint.redis[0].private_dns_zone_group[0].private_dns_zone_ids[0] == var.redis_private_dns_zone_id
    error_message = "The redis resource must attach to the caller-supplied redis_private_dns_zone_id."
  }
}

run "accepts_mixed_case_name_for_redis_private_dns_zone_id" {
  command = plan

  variables {
    create_redis_private_dns_zone = false
    redis_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/PrivateLink.Redis.Azure.net"
  }

  assert {
    condition     = azurerm_private_endpoint.redis[0].private_dns_zone_group[0].private_dns_zone_ids[0] == var.redis_private_dns_zone_id
    error_message = "A valid mixed case name zone must be accepted and attached."
  }
}

run "rejects_wrong_zone_name_for_redis_private_dns_zone_id" {
  command = plan

  variables {
    create_redis_private_dns_zone = false
    redis_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.redis.cache.windows.net"
  }

  expect_failures = [
    var.redis_private_dns_zone_id,
  ]
}

run "rejects_malformed_redis_private_dns_zone_id" {
  command = plan

  variables {
    create_redis_private_dns_zone = false
    redis_private_dns_zone_id     = "not-a-resource-id"
  }

  expect_failures = [
    var.redis_private_dns_zone_id,
  ]
}

run "rejects_create_redis_private_dns_zone_false_without_zone_id" {
  command = plan

  variables {
    create_redis_private_dns_zone = false
  }

  expect_failures = [
    var.redis_private_dns_zone_id,
  ]
}

run "warns_when_redis_private_dns_zone_id_set_while_module_owns_zone" {
  command = plan

  variables {
    redis_private_dns_zone_id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.redis.azure.net"
  }

  expect_failures = [
    check.redis_private_dns_zone_inputs_ignored,
  ]

  assert {
    condition     = length(azurerm_private_dns_zone.redis) == 1
    error_message = "The module must keep creating its own redis zone while create_redis_private_dns_zone = true, even when a zone ID is supplied."
  }
}

run "warns_when_redis_private_dns_zone_inputs_set_with_create_redis_false" {
  command = plan

  variables {
    create_redis                  = false
    redis_external_host           = "external-redis.example.com"
    redis_external_password       = "super-secret-external-password"
    create_redis_private_dns_zone = false
    redis_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.redis.azure.net"
  }

  expect_failures = [
    check.redis_private_dns_zone_inputs_ignored,
  ]

  assert {
    condition     = length(azurerm_private_dns_zone.redis) == 0
    error_message = "No redis private DNS zone must be created when create_redis = false."
  }
}

run "managed_redis_high_availability_renders" {
  command = plan

  variables {
    redis_high_availability_enabled = true
  }

  assert {
    condition     = azurerm_managed_redis.n8n[0].high_availability_enabled == true
    error_message = "high_availability_enabled must render true when var.redis_high_availability_enabled is true."
  }
}

run "rejects_malformed_redis_sku_name" {
  command = plan

  variables {
    redis_sku_name = "Balanced_B50"
  }

  expect_failures = [
    var.redis_sku_name,
  ]
}

run "managed_redis_eviction_policy_renders" {
  command = plan

  variables {
    redis_eviction_policy = "VolatileLRU"
  }

  assert {
    condition     = azurerm_managed_redis.n8n[0].default_database[0].eviction_policy == "VolatileLRU"
    error_message = "default_database.eviction_policy must render var.redis_eviction_policy when overridden."
  }
}

run "rejects_malformed_redis_eviction_policy" {
  command = plan

  variables {
    redis_eviction_policy = "Bogus"
  }

  expect_failures = [
    var.redis_eviction_policy,
  ]
}

run "redis_eviction_policy_with_external_redis_warns" {
  command = plan

  variables {
    create_redis               = false
    redis_external_host        = "external-redis.example.com"
    redis_external_password    = "super-secret-external-password"
    redis_external_port        = 6379
    redis_external_tls_enabled = false
    redis_eviction_policy      = "VolatileLRU"
  }

  expect_failures = [
    check.redis_tuning_requires_module_managed_redis,
  ]
}

run "external_redis_plan_creates_no_managed_resources" {
  command = plan

  variables {
    create_redis               = false
    redis_external_host        = "external-redis.example.com"
    redis_external_password    = "super-secret-external-password"
    redis_external_port        = 6379
    redis_external_tls_enabled = false
    redis_external_username    = "n8n_app"
  }

  assert {
    condition     = length(azurerm_managed_redis.n8n) == 0
    error_message = "No managed Azure Managed Redis instance must be created when create_redis = false."
  }

  assert {
    condition     = length(azurerm_private_dns_zone.redis) == 0
    error_message = "No Redis private DNS zone must be created when create_redis = false."
  }

  assert {
    condition     = length(azurerm_private_endpoint.redis) == 0
    error_message = "No Redis private endpoint must be created when create_redis = false."
  }

  assert {
    condition     = local.redis_connection.host == "external-redis.example.com"
    error_message = "local.redis_connection.host must equal redis_external_host when create_redis = false."
  }

  assert {
    condition     = local.redis_connection.port == 6379
    error_message = "local.redis_connection.port must equal redis_external_port when create_redis = false."
  }

  assert {
    condition     = local.redis_connection.tls_enabled == false
    error_message = "local.redis_connection.tls_enabled must equal redis_external_tls_enabled when create_redis = false."
  }

  assert {
    condition     = local.redis_connection.username == "n8n_app"
    error_message = "local.redis_connection.username must equal redis_external_username when create_redis = false."
  }

  assert {
    condition     = local.redis_connection.password == "super-secret-external-password"
    error_message = "local.redis_connection.password must equal redis_external_password when create_redis = false."
  }
}

run "rejects_external_redis_without_host" {
  command = plan

  variables {
    create_redis = false
  }

  expect_failures = [
    var.redis_external_host,
  ]
}

run "external_redis_plan_supports_unauthenticated_endpoint" {
  command = plan

  variables {
    create_redis        = false
    redis_external_host = "external-redis.example.com"
  }

  assert {
    condition     = local.redis_connection.username == null
    error_message = "local.redis_connection.username must be null for an unauthenticated external Redis endpoint."
  }

  assert {
    condition     = local.redis_connection.password == null
    error_message = "local.redis_connection.password must be null for an unauthenticated external Redis endpoint."
  }
}

# ── Section 5: Private Azure Blob storage ───────────────────────────────────

run "private_blob_storage_resources_in_plan" {
  command = plan

  override_resource {
    target          = azurerm_storage_container.n8n[0]
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/n8ntestn8nfiles/blobServices/default/containers/n8n-data"
    }
  }

  override_resource {
    target          = azurerm_private_dns_zone.blob[0]
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
    }
  }

  assert {
    condition     = azurerm_storage_account.n8n[0].name == local.storage_account_name
    error_message = "Storage account name must equal local.storage_account_name."
  }

  assert {
    condition     = azurerm_storage_account.n8n[0].public_network_access == "Disabled"
    error_message = "Storage account public network access must be disabled."
  }

  assert {
    condition     = azurerm_storage_account.n8n[0].allow_nested_items_to_be_public == false
    error_message = "Storage account must prohibit public nested items."
  }

  assert {
    condition     = azurerm_storage_account.n8n[0].https_traffic_only_enabled == true && azurerm_storage_account.n8n[0].min_tls_version == "TLS1_2"
    error_message = "Storage account must require HTTPS and TLS 1.2 or later."
  }

  assert {
    condition     = azurerm_storage_account.n8n[0].shared_access_key_enabled == false
    error_message = "Storage shared-key access must be disabled on the default managed-identity-only path."
  }

  assert {
    condition     = azurerm_storage_account.n8n[0].account_replication_type == var.storage_account_replication_type
    error_message = "Storage account replication must equal var.storage_account_replication_type."
  }

  assert {
    condition     = azurerm_storage_container.n8n[0].name == var.azure_blob_container_name && azurerm_storage_container.n8n[0].container_access_type == "private"
    error_message = "The managed Blob container must use the configured name and private access."
  }

  assert {
    condition     = azurerm_private_dns_zone.blob[0].name == "privatelink.blob.core.windows.net"
    error_message = "Blob private DNS zone must be privatelink.blob.core.windows.net."
  }

  assert {
    condition     = azurerm_private_dns_zone_virtual_network_link.blob[0].virtual_network_id == var.vnet_id
    error_message = "Blob private DNS zone must link to var.vnet_id."
  }

  assert {
    condition     = azurerm_private_dns_zone_virtual_network_link.blob[0].private_dns_zone_id == azurerm_private_dns_zone.blob[0].id
    error_message = "The Blob VNet link must address the module-managed zone by its ID (azurerm 5.x)."
  }

  assert {
    condition     = azurerm_private_endpoint.blob[0].subnet_id == var.private_endpoint_subnet_id
    error_message = "Blob private endpoint must attach to var.private_endpoint_subnet_id."
  }

  assert {
    condition     = azurerm_private_endpoint.blob[0].private_service_connection[0].subresource_names[0] == "blob"
    error_message = "Blob private endpoint must target the blob subresource."
  }

  assert {
    condition     = azurerm_private_endpoint.blob[0].private_dns_zone_group[0].private_dns_zone_ids[0] == azurerm_private_dns_zone.blob[0].id
    error_message = "The Blob private endpoint must attach to the module-managed blob private DNS zone when blob_private_dns_zone_id is not set."
  }

  assert {
    condition     = azurerm_role_assignment.n8n_blob_data_contributor[0].role_definition_name == "Storage Blob Data Contributor"
    error_message = "The n8n workload identity must receive Storage Blob Data Contributor for list, read, write, properties, copy, and delete operations."
  }

  assert {
    condition     = azurerm_role_assignment.n8n_blob_data_contributor[0].scope == azurerm_storage_container.n8n[0].id
    error_message = "The Blob data role assignment must be scoped to the managed container rather than the whole storage account."
  }

  assert {
    condition     = length(azurerm_storage_management_policy.n8n_binary) == 0
    error_message = "No Blob lifecycle policy must exist unless a binary retention period is explicitly supplied."
  }

  assert {
    condition     = nonsensitive(local.azure_blob_connection).auth_auto_detect == true
    error_message = "Managed identity and DefaultAzureCredential auto-detection must be the default Blob authentication path."
  }

}

run "caller_supplied_blob_private_dns_zone_id_skips_managed_zone" {
  command = plan

  variables {
    create_blob_private_dns_zone = false
    blob_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
  }

  assert {
    condition     = length(azurerm_private_dns_zone.blob) == 0
    error_message = "No blob private DNS zone must be created when create_blob_private_dns_zone = false."
  }

  assert {
    condition     = length(azurerm_private_dns_zone_virtual_network_link.blob) == 0
    error_message = "No blob private DNS zone VNet link must be created when create_blob_private_dns_zone = false."
  }

  assert {
    condition     = azurerm_private_endpoint.blob[0].private_dns_zone_group[0].private_dns_zone_ids[0] == var.blob_private_dns_zone_id
    error_message = "The blob resource must attach to the caller-supplied blob_private_dns_zone_id."
  }
}

run "accepts_mixed_case_name_for_blob_private_dns_zone_id" {
  command = plan

  variables {
    create_blob_private_dns_zone = false
    blob_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/PrivateLink.Blob.Core.Windows.Net"
  }

  assert {
    condition     = azurerm_private_endpoint.blob[0].private_dns_zone_group[0].private_dns_zone_ids[0] == var.blob_private_dns_zone_id
    error_message = "A valid mixed case name zone must be accepted and attached."
  }
}

run "rejects_wrong_zone_name_for_blob_private_dns_zone_id" {
  command = plan

  variables {
    create_blob_private_dns_zone = false
    blob_private_dns_zone_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.blob.wrong.name"
  }

  expect_failures = [
    var.blob_private_dns_zone_id,
  ]
}

run "rejects_malformed_blob_private_dns_zone_id" {
  command = plan

  variables {
    create_blob_private_dns_zone = false
    blob_private_dns_zone_id     = "not-a-resource-id"
  }

  expect_failures = [
    var.blob_private_dns_zone_id,
  ]
}

run "rejects_create_blob_private_dns_zone_false_without_zone_id" {
  command = plan

  variables {
    create_blob_private_dns_zone = false
  }

  expect_failures = [
    var.blob_private_dns_zone_id,
  ]
}

run "warns_when_blob_private_dns_zone_id_set_while_module_owns_zone" {
  command = plan

  variables {
    blob_private_dns_zone_id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
  }

  expect_failures = [
    check.blob_private_dns_zone_inputs_ignored,
  ]

  assert {
    condition     = length(azurerm_private_dns_zone.blob) == 1
    error_message = "The module must keep creating its own blob zone while create_blob_private_dns_zone = true, even when a zone ID is supplied."
  }
}

run "warns_when_blob_private_dns_zone_inputs_set_with_create_blob_storage_false" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "existingstorage"
    existing_blob_container_name          = "n8n-data"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/existingstorage/blobServices/default/containers/n8n-data"
    existing_blob_endpoint                = "https://existingstorage.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
    create_blob_private_dns_zone          = false
    blob_private_dns_zone_id              = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
  }

  expect_failures = [
    check.blob_private_dns_zone_inputs_ignored,
  ]

  assert {
    condition     = length(azurerm_private_dns_zone.blob) == 0
    error_message = "No blob private DNS zone must be created when create_blob_storage = false."
  }
}

run "binary_only_blob_retention_creates_scoped_policy" {
  command = plan

  variables {
    azure_blob_binary_retention_days = 30
  }

  assert {
    condition     = length(azurerm_storage_management_policy.n8n_binary) == 1
    error_message = "A binary-only container with a retention period must create one storage management policy."
  }

  assert {
    condition     = azurerm_storage_management_policy.n8n_binary[0].rule[0].filters[0].prefix_match == toset(["${var.azure_blob_container_name}/"])
    error_message = "Binary expiry must be scoped to the managed container prefix."
  }

  assert {
    condition     = azurerm_storage_management_policy.n8n_binary[0].rule[0].actions[0].base_blob[0].delete_after_days_since_modification_greater_than == 30
    error_message = "Binary expiry must use azure_blob_binary_retention_days."
  }
}

run "shared_execution_container_omits_blob_retention" {
  command = plan

  variables {
    azure_blob_binary_retention_days           = 30
    azure_blob_container_stores_execution_data = true
  }

  expect_failures = [
    check.azure_blob_lifecycle_requires_binary_only_container,
  ]

  assert {
    condition     = length(azurerm_storage_management_policy.n8n_binary) == 0
    error_message = "Lifecycle expiry must be omitted when execution data shares the Blob container, even when binary retention is configured."
  }
}

run "blob_delete_retention_omitted_by_default" {
  command = plan

  assert {
    condition     = length(azurerm_storage_account.n8n[0].blob_properties) == 0
    error_message = "blob_properties must be omitted entirely when blob_delete_retention_days is null (the default)."
  }
}

run "blob_delete_retention_renders_both_policies" {
  command = plan

  variables {
    blob_delete_retention_days = 14
  }

  assert {
    condition = (
      azurerm_storage_account.n8n[0].blob_properties[0].delete_retention_policy[0].days == 14 &&
      azurerm_storage_account.n8n[0].blob_properties[0].container_delete_retention_policy[0].days == 14
    )
    error_message = "blob_delete_retention_days must render both blob and container delete-retention policies at the same value."
  }
}

run "rejects_blob_delete_retention_days_out_of_bounds" {
  command = plan

  variables {
    blob_delete_retention_days = 400
  }

  expect_failures = [var.blob_delete_retention_days]
}

run "rejects_fractional_blob_delete_retention_days" {
  command = plan

  variables {
    blob_delete_retention_days = 14.5
  }

  expect_failures = [var.blob_delete_retention_days]
}

run "ignored_blob_delete_retention_days_warns_on_external_blob" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "existingaccount"
    existing_blob_container_name          = "existing-container"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/existingaccount/blobServices/default/containers/existing-container"
    existing_blob_endpoint                = "https://existingaccount.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
    blob_delete_retention_days            = 14
  }

  expect_failures = [
    check.blob_tuning_requires_module_managed_blob_storage,
  ]
}

run "blob_connection_string_compatibility_path" {
  command = plan

  variables {
    azure_blob_connection_string = "DefaultEndpointsProtocol=https;AccountName=n8ntestn8nfiles;AccountKey=synthetic;EndpointSuffix=core.windows.net"
    azure_blob_endpoint          = "https://n8ntestn8nfiles.blob.core.usgovcloudapi.net/"
  }

  assert {
    condition     = azurerm_storage_account.n8n[0].shared_access_key_enabled == true
    error_message = "Supplying a connection string must enable shared-key access on the managed account."
  }

  assert {
    condition     = nonsensitive(local.azure_blob_connection).auth_auto_detect == false
    error_message = "Supplying a connection string must disable DefaultAzureCredential auto-detection."
  }

  assert {
    condition     = nonsensitive(local.azure_blob_connection).endpoint == "https://n8ntestn8nfiles.blob.core.usgovcloudapi.net/"
    error_message = "The custom Blob endpoint must pass through verbatim."
  }
}

run "blob_account_key_compatibility_path" {
  command = plan

  variables {
    azure_blob_account_key = "synthetic-storage-account-key"
  }

  assert {
    condition     = azurerm_storage_account.n8n[0].shared_access_key_enabled == true
    error_message = "Supplying an account key must enable shared-key access on the managed account."
  }

  assert {
    condition     = nonsensitive(local.azure_blob_connection).auth_auto_detect == false
    error_message = "Supplying an account key must disable DefaultAzureCredential auto-detection."
  }
}

run "rejects_malformed_azure_blob_container_name" {
  command = plan

  variables {
    azure_blob_container_name = "Upper_Case"
  }

  expect_failures = [var.azure_blob_container_name]
}

run "rejects_blank_azure_blob_connection_string" {
  command = plan

  variables {
    azure_blob_connection_string = ""
  }

  expect_failures = [var.azure_blob_connection_string]
}

run "rejects_blank_azure_blob_account_key" {
  command = plan

  variables {
    azure_blob_account_key = ""
  }

  expect_failures = [var.azure_blob_account_key]
}

run "rejects_multiple_azure_blob_credentials" {
  command = plan

  variables {
    azure_blob_connection_string = "DefaultEndpointsProtocol=https;AccountName=n8ntestn8nfiles;AccountKey=synthetic"
    azure_blob_account_key       = "synthetic-storage-account-key"
  }

  expect_failures = [var.azure_blob_account_key]
}

run "rejects_malformed_azure_blob_endpoint" {
  command = plan

  variables {
    azure_blob_endpoint = "http://insecure.example.com"
  }

  expect_failures = [var.azure_blob_endpoint]
}

run "rejects_fractional_azure_blob_retention" {
  command = plan

  variables {
    azure_blob_binary_retention_days = 1.5
  }

  expect_failures = [var.azure_blob_binary_retention_days]
}

run "rejects_invalid_storage_account_replication_type" {
  command = plan

  variables {
    storage_account_replication_type = "INVALID"
  }

  expect_failures = [var.storage_account_replication_type]
}

# ── Section 6: Controllers and base n8n release ─────────────────────────────

run "controllers_and_base_n8n_release_in_plan" {
  command = plan

  assert {
    condition     = module.controllers.keda_namespace == local.keda_namespace && module.controllers.keda_installed == true
    error_message = "The root must call modules/controllers with local.keda_namespace and install KEDA by default."
  }

  assert {
    condition     = module.controllers.keda_release_name == "keda"
    error_message = "The default root plan must install the KEDA Helm release through modules/controllers."
  }

  # The literal root default, read back from the release modules/controllers
  # plans, so a revert or a broken pass-through both fail here. KEDA 2.21.0 is
  # the first release tested on Kubernetes 1.36 and the first patched release
  # for CVE-2026-77524; 2.15.0 was tested only on 1.28 through 1.30.
  assert {
    condition     = module.controllers.keda_chart_version == "2.21.0"
    error_message = "keda_chart_version must default to 2.21.0, got ${coalesce(module.controllers.keda_chart_version, "null")}."
  }

  assert {
    condition     = kubernetes_namespace.n8n[0].metadata[0].name == local.n8n_namespace && kubernetes_namespace.n8n[0].timeouts.delete == "5m"
    error_message = "The n8n namespace must use the root namespace local and preserve its bounded delete timeout."
  }

  assert {
    condition     = kubernetes_secret.n8n_db[0].metadata[0].namespace == local.n8n_namespace
    error_message = "n8n Secrets must derive their namespace from local.n8n_namespace."
  }

  assert {
    condition     = kubernetes_secret.n8n_redis[0].metadata[0].name == local.n8n_redis_secret_name
    error_message = "The Redis Secret name must match the KEDA TriggerAuthentication reference local."
  }

  assert {
    condition     = contains(keys(kubernetes_secret.n8n_license[0].data), "license-key")
    error_message = "The license Secret must expose the key used by license.existingSecret."
  }

  # The generated-fallback path (var.n8n_encryption_key = null → the random
  # password feeds the Secret) cannot be asserted at plan time: the mocked
  # random_password result is apply-time-unknown. The caller-supplied path is
  # asserted in run "caller_supplied_encryption_key_reaches_the_encryption_secret".
  assert {
    condition     = random_password.n8n_encryption_key[0].length == 48 && random_password.n8n_encryption_key[0].special
    error_message = "The n8n encryption key must retain 48 characters with special-character entropy."
  }

  assert {
    condition     = random_password.n8n_task_runners_token[0].length == 48 && !random_password.n8n_task_runners_token[0].special
    error_message = "The task-runner token must retain 48 base62 characters."
  }

  assert {
    condition     = helm_release.n8n[0].version == "2.0.0" && var.n8n_image_tag == null && local.n8n_image_known_current && !local.n8n_needs_legacy_webhook_url_env
    error_message = "The base release must pin chart 2.0.0 and leave n8n_image_tag null, so the chart's appVersion runs, counts as known current, and needs no legacy WEBHOOK_URL."
  }

  assert {
    condition = (
      toset(nonsensitive(keys(kubernetes_secret.n8n_encryption_key[0].data))) == toset(["N8N_ENCRYPTION_KEY", "N8N_HOST", "N8N_PORT", "N8N_PROTOCOL"]) &&
      nonsensitive(kubernetes_secret.n8n_encryption_key[0].data["N8N_HOST"]) == var.n8n_domain &&
      nonsensitive(kubernetes_secret.n8n_encryption_key[0].data["N8N_PORT"]) == "5678" &&
      nonsensitive(kubernetes_secret.n8n_encryption_key[0].data["N8N_PROTOCOL"]) == "http"
    )
    error_message = "Chart 2.0 reads only N8N_ENCRYPTION_KEY, but the Secret must keep N8N_HOST, N8N_PORT and N8N_PROTOCOL with their chart 1.x values for one release, so chart 1.x pods that start during the upgrade or after a rollback can still resolve them."
  }

  assert {
    condition     = kubernetes_secret_v1.n8n_env[0].metadata[0].name == "n8n-env-secret" && length(try(nonsensitive(kubernetes_secret_v1.n8n_env[0].data), {})) == 0 && length(local.n8n_secret_env_names) == 0 && !contains(keys(local.n8n_pod_annotations), "checksum/env-secret")
    error_message = "With no credential-bearing environment input set, n8n-env-secret must still exist (so its presence never depends on an apply-time value) but hold no keys, and no checksum/env-secret annotation may render."
  }

  assert {
    condition     = helm_release.n8n[0].wait && !helm_release.n8n[0].atomic && !helm_release.n8n[0].cleanup_on_fail && helm_release.n8n[0].timeout == 600
    error_message = "The n8n release must wait for the rollout at the 600-second timeout, and default to atomic = false / cleanup_on_fail = false (n8n_helm_atomic, issue #97)."
  }

  assert {
    condition     = time_sleep.n8n_helm_settle[0].create_duration == "60s"
    error_message = "The Helm settle gate must retain its safe default."
  }

  assert {
    condition     = strcontains(local.keda_trigger_authentication_yaml, "\"kind\": \"TriggerAuthentication\"")
    error_message = "The root must render a KEDA TriggerAuthentication manifest."
  }
}

run "external_authenticated_redis_is_shared_by_n8n_and_keda" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    redis_external_port        = 6379
    redis_external_tls_enabled = false
    redis_external_username    = "n8n_app"
    redis_external_password    = "synthetic-external-redis-password"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = kubernetes_secret.n8n_redis[0].data.username == "n8n_app" && kubernetes_secret.n8n_redis[0].data.password == "synthetic-external-redis-password"
    error_message = "The Redis Secret must hold the complete external authentication contract."
  }

  assert {
    condition     = strcontains(local.keda_trigger_authentication_yaml, "\"parameter\": \"username\"") && strcontains(local.keda_trigger_authentication_yaml, "\"parameter\": \"password\"")
    error_message = "KEDA TriggerAuthentication must reference both username and password keys when external ACL authentication is configured."
  }

  assert {
    condition     = !strcontains(local.keda_trigger_authentication_yaml, "synthetic-external-redis-password")
    error_message = "The KEDA manifest must never embed the Redis password value."
  }

  assert {
    condition = (
      strcontains(helm_release.n8n[0].values[0], "\"host\": \"redis.external.example.com\"") &&
      length(yamldecode(helm_release.n8n[0].values[0]).keda.worker.triggers) == 2 &&
      alltrue([
        for trigger in yamldecode(helm_release.n8n[0].values[0]).keda.worker.triggers :
        trigger.metadata.address == "redis.external.example.com:6379" &&
        trigger.metadata.enableTLS == "false" &&
        trigger.authenticationRef.name == local.n8n_redis_keda_auth_name
      ])
    )
    error_message = "n8n and both KEDA queue triggers must use the same canonical external Redis host, port, TLS, and authentication contract."
  }

  assert {
    condition     = strcontains(helm_release.n8n[0].values[0], "\"passwordSecret\":") && !strcontains(helm_release.n8n[0].values[0], "synthetic-external-redis-password")
    error_message = "The n8n Helm values must reference the Redis Secret without embedding its password."
  }

  assert {
    condition = (
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).image), "tag") &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).taskRunners.image), "tag")
    )
    error_message = "With n8n_image_tag null (the default), neither image.tag nor taskRunners.image.tag may be sent, so both images follow the chart's appVersion."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).multiMain.setup.keyTtl == 10 &&
      yamldecode(helm_release.n8n[0].values[0]).multiMain.setup.checkInterval == 3
    )
    error_message = "The chart values must pin the Redis migration-leader timing safeguards."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).license.existingSecret.name == "n8n-license-secret" &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).license), "activationKey")
    )
    error_message = "The chart must consume the license from a Secret rather than embedding it in Helm values."
  }
}

run "external_unauthenticated_redis_omits_authentication_references" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    redis_external_port        = 6379
    redis_external_tls_enabled = false
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = length(kubernetes_secret.n8n_redis[0].data) == 0 && !local.redis_authentication_enabled
    error_message = "An unauthenticated external Redis endpoint must create no credential data and activate no auth reference."
  }

  assert {
    condition     = strcontains(helm_release.n8n[0].values[0], "\"authenticationRef\":") && strcontains(helm_release.n8n[0].values[0], "\"name\": \"\"")
    error_message = "The KEDA trigger must leave authenticationRef empty for unauthenticated Redis."
  }
}

run "base_release_outputs_match_chart_service_contract" {
  command = plan

  assert {
    condition     = output.n8n_namespace == local.n8n_namespace
    error_message = "n8n_namespace must derive from the effective namespace local."
  }

  assert {
    condition     = output.n8n_service_name == "n8n-main" && output.n8n_webhook_service_name == "n8n-webhook-processor" && output.n8n_service_port == 5678
    error_message = "Service discovery outputs must match the pinned chart's rendered Service contract."
  }

  assert {
    condition     = tolist(output.n8n_webhook_path_prefixes) == tolist(["/webhook", "/webhook-waiting", "/form", "/form-waiting", "/mcp", "/webhook-waiting-slack", "/webhook-waiting-telegram"])
    error_message = "The webhook path output must match, in this order, the endpoint families and callback paths disabled on main pods. Append new entries; do not reorder."
  }

  assert {
    condition = alltrue([
      for path in ["/webhook-waiting-slack", "/webhook-waiting-telegram"] :
      contains(output.n8n_webhook_path_prefixes, path)
    ])
    error_message = "The Slack and Telegram HITL callbacks need their own entries: /webhook-waiting does not match /webhook-waiting-slack or /webhook-waiting-telegram on controllers that match whole path elements."
  }

  assert {
    condition     = tolist(output.n8n_test_webhook_path_prefixes) == tolist(["/webhook-test", "/form-test", "/mcp-test"])
    error_message = "The test-mode path output must list every editor test endpoint family served only by main pods."
  }

  assert {
    condition     = output.n8n_url == "https://${var.n8n_domain}"
    error_message = "n8n_url must expose the canonical HTTPS domain."
  }

}

# The helm provider 3.x models helm_release.metadata as a single object
# (2.x used a one-element list read as metadata[0]).
run "helm_release_revision_output_reads_the_metadata_object" {
  command = plan

  override_resource {
    target          = helm_release.n8n
    override_during = plan
    values = {
      metadata = {
        revision = 7
      }
    }
  }

  assert {
    condition     = output.n8n_helm_release_revision == 7
    error_message = "n8n_helm_release_revision must read the revision from helm_release.n8n[0].metadata, a single object on the helm provider 3.x."
  }
}

run "caller_supplied_encryption_key_reaches_the_encryption_secret" {
  command = plan

  variables {
    n8n_encryption_key = "restored-v3-encryption-key-0123456789"
  }

  assert {
    condition     = local.n8n_encryption_key == var.n8n_encryption_key
    error_message = "When var.n8n_encryption_key is set, the effective key must be the caller-supplied value, not the generated one."
  }

  assert {
    condition     = kubernetes_secret.n8n_encryption_key[0].data.N8N_ENCRYPTION_KEY == var.n8n_encryption_key
    error_message = "The encryption Secret must carry the caller-supplied key so a database restore decrypts with the original key."
  }
}

run "rejects_too_short_n8n_encryption_key" {
  command = plan

  variables {
    n8n_encryption_key = "short"
  }

  expect_failures = [var.n8n_encryption_key]
}

run "rejects_n8n_application_version_below_azure_floor" {
  command = plan

  variables {
    n8n_image_tag = "2.28.9"
  }

  expect_failures = [var.n8n_image_tag]
}

run "rejects_malformed_n8n_chart_version" {
  command = plan

  variables {
    n8n_image_tag     = "3.4.1"
    n8n_chart_version = "latest"
  }

  expect_failures = [var.n8n_chart_version]
}

run "rejects_malformed_keda_chart_version" {
  command = plan

  variables {
    keda_chart_version = "latest"
  }

  expect_failures = [var.keda_chart_version]
}

run "rejects_helm_settle_duration_below_floor" {
  command = plan

  variables {
    n8n_helm_post_install_settle_seconds = 10
  }

  expect_failures = [var.n8n_helm_post_install_settle_seconds]
}

run "rejects_negative_n8n_proxy_hops" {
  command = plan

  variables {
    n8n_proxy_hops = -1
  }

  expect_failures = [var.n8n_proxy_hops]
}

run "rejects_fractional_n8n_proxy_hops" {
  command = plan

  variables {
    n8n_proxy_hops = 1.5
  }

  expect_failures = [var.n8n_proxy_hops]
}

# N8N_PROXY_HOPS is reserved in local.n8n_managed_env_names, so every escape
# hatch must reject it and leave n8n_proxy_hops as the only source.
run "extra_env_rejects_proxy_hops_name" {
  command = plan

  variables {
    n8n_extra_env = [{ name = "N8N_PROXY_HOPS", value = "2" }]
  }

  expect_failures = [var.n8n_extra_env]
}

run "worker_extra_env_rejects_proxy_hops_name" {
  command = plan

  variables {
    n8n_worker_extra_env = [{ name = "N8N_PROXY_HOPS", value = "2" }]
  }

  expect_failures = [var.n8n_worker_extra_env]
}

run "worker_pools_reject_proxy_hops_name" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools = [{
      name      = "gpu"
      extra_env = [{ name = "N8N_PROXY_HOPS", value = "2" }]
    }]
  }

  expect_failures = [var.n8n_worker_pools]
}

# ── Section 7: n8n runtime and resource controls ─────────────────────────────

run "runtime_controls_defaults_render_in_helm_values" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      var.n8n_timezone == "UTC" &&
      var.n8n_log_level == "info" &&
      var.n8n_log_output == "console"
    )
    error_message = "Timezone and logging defaults must match the AWS sibling: UTC, info, and console."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).config.timezone == "UTC" &&
      yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_LOG_LEVEL"] == "info" &&
      yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_LOG_OUTPUT"] == "console" &&
      yamldecode(helm_release.n8n[0].values[0]).webhook.url == "https://n8n.example.com" &&
      yamldecode(helm_release.n8n[0].values[0]).editor.url == "https://n8n.example.com" &&
      yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_PROXY_HOPS"] == "1" &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.shared), "WEBHOOK_URL")
    )
    error_message = "Timezone, logging, canonical webhook/editor URLs, and one trusted proxy hop must render into the shared chart configuration without the deprecated WEBHOOK_URL name."
  }

  assert {
    condition = (
      var.n8n_main_cpu_request == "1000m" && var.n8n_main_cpu_limit == "2000m" &&
      var.n8n_main_memory_request == "2Gi" && var.n8n_main_memory_limit == "4Gi" &&
      var.n8n_worker_cpu_request == "500m" && var.n8n_worker_cpu_limit == "1000m" &&
      var.n8n_worker_memory_request == "1Gi" && var.n8n_worker_memory_limit == "2Gi" &&
      var.n8n_webhook_cpu_request == "300m" && var.n8n_webhook_cpu_limit == "800m" &&
      var.n8n_webhook_memory_request == "512Mi" && var.n8n_webhook_memory_limit == "1Gi"
    )
    error_message = "All main, worker, and webhook resource defaults must match the AWS sibling."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).resources.main.requests.cpu == "1000m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.main.requests.memory == "2Gi" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.main.limits.cpu == "2000m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.main.limits.memory == "4Gi" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.worker.requests.cpu == "500m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.worker.requests.memory == "1Gi" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.worker.limits.cpu == "1000m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.worker.limits.memory == "2Gi" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.webhookProcessor.requests.cpu == "300m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.webhookProcessor.requests.memory == "512Mi" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.webhookProcessor.limits.cpu == "800m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.webhookProcessor.limits.memory == "1Gi"
    )
    error_message = "Every per-pod CPU and memory default must render for all three n8n pod families."
  }

  assert {
    condition = (
      var.n8n_worker_concurrency == null &&
      var.n8n_execution_timeout == 7200 &&
      var.n8n_execution_timeout_max == 7200 &&
      var.n8n_execution_concurrency_limit == -1 &&
      var.n8n_pruning_max_age == 336 &&
      var.n8n_pruning_max_count == 10000
    )
    error_message = "Worker concurrency, execution, and pruning defaults must match the AWS sibling."
  }

  assert {
    condition = (
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).queueMode), "workerConcurrency") &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).executions), "concurrency") &&
      yamldecode(helm_release.n8n[0].values[0]).executions.timeout == 7200 &&
      yamldecode(helm_release.n8n[0].values[0]).executions.timeoutMax == 7200 &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.worker), "N8N_CONCURRENCY_PRODUCTION_LIMIT") &&
      yamldecode(helm_release.n8n[0].values[0]).executions.pruning.enabled &&
      yamldecode(helm_release.n8n[0].values[0]).executions.pruning.maxAge == 336 &&
      yamldecode(helm_release.n8n[0].values[0]).executions.pruning.maxCount == 10000 &&
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnError == "all" &&
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnSuccess == "all" &&
      !yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnProgress &&
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveManualExecutions
    )
    error_message = "Worker concurrency, execution limits, and pruning controls must render into chart-native values."
  }

  assert {
    condition = (
      var.n8n_termination_grace_period == 60 &&
      var.n8n_prestop_sleep == 10 &&
      yamldecode(helm_release.n8n[0].values[0]).lifecycle.main.terminationGracePeriodSeconds == 60 &&
      yamldecode(helm_release.n8n[0].values[0]).lifecycle.worker.terminationGracePeriodSeconds == 60 &&
      yamldecode(helm_release.n8n[0].values[0]).lifecycle.webhookProcessor.terminationGracePeriodSeconds == 60 &&
      yamldecode(helm_release.n8n[0].values[0]).lifecycle.main.preStop.command[2] == "sleep 10" &&
      yamldecode(helm_release.n8n[0].values[0]).lifecycle.worker.preStop.command[2] == "sleep 10" &&
      yamldecode(helm_release.n8n[0].values[0]).lifecycle.webhookProcessor.preStop.command[2] == "sleep 10"
    )
    error_message = "All pod families must receive the default 60-second termination grace and 10-second preStop drain."
  }

  assert {
    condition = (
      var.n8n_task_runners_enabled &&
      var.n8n_task_runner_image_tag == null &&
      var.n8n_task_runner_cpu_request == "200m" &&
      var.n8n_task_runner_cpu_limit == "1" &&
      var.n8n_task_runner_memory_request == "512Mi" &&
      var.n8n_task_runner_memory_limit == "1Gi" &&
      var.n8n_task_runner_auto_shutdown_timeout == 15 &&
      var.n8n_task_runner_request_timeout == 300 &&
      var.n8n_task_runner_python_enabled
    )
    error_message = "Every task-runner default must match the AWS sibling."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.enabled &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).taskRunners.image), "tag") &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).taskRunners), "nativePythonRunner") &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.launcher.autoShutdownTimeout == 15 &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.resources.requests.cpu == "200m" &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.resources.requests.memory == "512Mi" &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.resources.limits.cpu == "1" &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.resources.limits.memory == "1Gi" &&
      yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_RUNNERS_TASK_REQUEST_TIMEOUT"] == "300"
    )
    error_message = "Task-runner enablement, an omitted image tag (the chart's appVersion), no nativePythonRunner key (removed on chart 2.0.0), resources, and timeouts must render into Helm values."
  }

  assert {
    condition = (
      var.n8n_templates_enabled &&
      var.n8n_personalization_enabled &&
      !var.n8n_reinstall_missing_packages &&
      !var.n8n_community_packages_prevent_loading &&
      var.n8n_community_packages_registry == null &&
      !var.n8n_license_detach_floating_on_shutdown
    )
    error_message = "Template, personalization, community-package, and floating-license defaults must remain safe and non-disruptive."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_LICENSE_DETACH_FLOATING_ON_SHUTDOWN"] == "false" &&
      length([for k in keys(yamldecode(helm_release.n8n[0].values[0]).env.shared) : k if contains([
        "N8N_TEMPLATES_ENABLED",
        "N8N_PERSONALIZATION_ENABLED",
        "N8N_REINSTALL_MISSING_PACKAGES",
        "N8N_COMMUNITY_PACKAGES_PREVENT_LOADING",
        "N8N_COMMUNITY_PACKAGES_REGISTRY",
      ], k)]) == 0
    )
    error_message = "The floating-license safeguard must always render false while default-on or default-off feature variables remain omitted."
  }
}

run "n8n_proxy_hops_override_renders_in_helm_values" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    n8n_proxy_hops             = 2
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_PROXY_HOPS"] == "2"
    )
    error_message = "n8n_proxy_hops must override the rendered N8N_PROXY_HOPS value for a caller-owned ingress with extra proxy hops."
  }
}

run "n8n_proxy_hops_accepts_zero" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    create_ingress             = false
    n8n_proxy_hops             = 0
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_PROXY_HOPS"] == "0"
    )
    error_message = "n8n_proxy_hops = 0 must be accepted and render N8N_PROXY_HOPS=0 for a deployment with no HTTP proxy in front of n8n."
  }
}

# ── Independent editor/webhook base URLs (port-aws-040-enhancements section 11) ──

run "omits_webhook_url_override_by_default" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = var.n8n_webhook_url == null
    error_message = "n8n_webhook_url must default to null."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).webhook.url == "https://n8n.example.com" &&
      yamldecode(helm_release.n8n[0].values[0]).editor.url == "https://n8n.example.com"
    )
    error_message = "A null n8n_webhook_url must retain https://<n8n_domain> as both the webhook and editor base URLs."
  }
}

run "accepts_split_editor_and_webhook_hosts" {
  command = plan

  variables {
    n8n_domain                 = "admin.example.com"
    n8n_webhook_url            = "https://hooks.example.com"
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).webhook.url == "https://hooks.example.com" &&
      yamldecode(helm_release.n8n[0].values[0]).editor.url == "https://admin.example.com"
    )
    error_message = "A supplied n8n_webhook_url must advertise the public webhook host while the editor base URL stays on n8n_domain."
  }
}

run "accepts_webhook_url_with_valid_port_and_base_path" {
  command = plan

  variables {
    n8n_webhook_url            = "https://hooks.example.com:8443/n8n/"
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).webhook.url == "https://hooks.example.com:8443/n8n/"
    )
    error_message = "A caller-supplied webhook URL with a valid port and base path must be preserved as-is."
  }
}

run "rejects_webhook_url_missing_https_scheme" {
  command = plan

  variables {
    n8n_webhook_url = "http://hooks.example.com"
  }

  expect_failures = [var.n8n_webhook_url]
}

run "rejects_webhook_url_without_host" {
  command = plan

  variables {
    n8n_webhook_url = "https://"
  }

  expect_failures = [var.n8n_webhook_url]
}

run "rejects_webhook_url_with_credentials" {
  command = plan

  variables {
    n8n_webhook_url = "https://user:pass@hooks.example.com"
  }

  expect_failures = [var.n8n_webhook_url]
}

run "rejects_webhook_url_with_whitespace" {
  command = plan

  variables {
    n8n_webhook_url = "https://hooks.example.com/a b"
  }

  expect_failures = [var.n8n_webhook_url]
}

run "rejects_webhook_url_with_query_string" {
  command = plan

  variables {
    n8n_webhook_url = "https://hooks.example.com?foo=bar"
  }

  expect_failures = [var.n8n_webhook_url]
}

run "rejects_webhook_url_with_fragment" {
  command = plan

  variables {
    n8n_webhook_url = "https://hooks.example.com#frag"
  }

  expect_failures = [var.n8n_webhook_url]
}

run "rejects_webhook_url_with_invalid_port" {
  command = plan

  variables {
    n8n_webhook_url = "https://hooks.example.com:99999"
  }

  expect_failures = [var.n8n_webhook_url]
}

run "rejects_webhook_url_blank" {
  command = plan

  variables {
    n8n_webhook_url = ""
  }

  expect_failures = [var.n8n_webhook_url]
}

run "rejects_reserved_url_environment_names_in_extra_env" {
  command = plan

  variables {
    n8n_extra_env = [
      { name = "N8N_WEBHOOK_URL", value = "https://override.example.com" },
      { name = "N8N_EDITOR_BASE_URL", value = "https://override.example.com" },
    ]
  }

  expect_failures = [var.n8n_extra_env]
}

# Regression guard: chart 1.13.0 renders N8N_GRACEFUL_SHUTDOWN_TIMEOUT from
# redis.worker.timeout unconditionally on every n8n container (see the
# comment on this name in local.n8n_managed_env_names), so an extra_env
# duplicate would silently win over the chart's real value with no plan- or
# apply-time warning if this name were not reserved.
run "extra_env_rejects_graceful_shutdown_timeout_name" {
  command = plan

  variables {
    n8n_extra_env = [
      { name = "N8N_GRACEFUL_SHUTDOWN_TIMEOUT", value = "120" },
    ]
  }

  expect_failures = [var.n8n_extra_env]
}

# ── Execution-save policy controls (port-aws-040-enhancements section 5) ────

run "execution_save_policy_defaults" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      var.n8n_executions_data_save_on_success == "all" &&
      var.n8n_executions_data_save_on_error == "all" &&
      var.n8n_executions_data_save_on_progress == false &&
      var.n8n_executions_data_save_manual_executions == true &&
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnSuccess == "all" &&
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnError == "all" &&
      !yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnProgress &&
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveManualExecutions &&
      yamldecode(helm_release.n8n[0].values[0]).executions.pruning.enabled &&
      yamldecode(helm_release.n8n[0].values[0]).executions.pruning.maxAge == 336 &&
      yamldecode(helm_release.n8n[0].values[0]).executions.pruning.maxCount == 10000
    )
    error_message = "Execution-save policy inputs must default to all/all/false/true and leave pruning/storage settings unchanged."
  }
}

run "execution_save_policy_null_falls_back_to_default" {
  command = plan

  variables {
    create_database                            = false
    postgres_external_host                     = "postgres.external.example.com"
    postgres_external_username                 = "n8n_app"
    postgres_external_password                 = "synthetic-external-postgres-password"
    create_redis                               = false
    redis_external_host                        = "redis.external.example.com"
    n8n_executions_data_save_on_success        = null
    n8n_executions_data_save_on_error          = null
    n8n_executions_data_save_on_progress       = null
    n8n_executions_data_save_manual_executions = null
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnSuccess == "all" &&
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnError == "all" &&
      !yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnProgress &&
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveManualExecutions
    )
    error_message = "An explicit null for any execution-save policy input must fall back to its declared default."
  }
}

run "independent_execution_save_success_and_error_policies" {
  command = plan

  variables {
    create_database                     = false
    postgres_external_host              = "postgres.external.example.com"
    postgres_external_username          = "n8n_app"
    postgres_external_password          = "synthetic-external-postgres-password"
    create_redis                        = false
    redis_external_host                 = "redis.external.example.com"
    n8n_executions_data_save_on_success = "none"
    n8n_executions_data_save_on_error   = "all"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnSuccess == "none" &&
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnError == "all"
    )
    error_message = "n8n_executions_data_save_on_success and n8n_executions_data_save_on_error must be settable independently of each other."
  }
}

run "both_execution_save_policy_booleans_toggle" {
  command = plan

  variables {
    create_database                            = false
    postgres_external_host                     = "postgres.external.example.com"
    postgres_external_username                 = "n8n_app"
    postgres_external_password                 = "synthetic-external-postgres-password"
    create_redis                               = false
    redis_external_host                        = "redis.external.example.com"
    n8n_executions_data_save_on_progress       = true
    n8n_executions_data_save_manual_executions = false
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveOnProgress == true &&
      yamldecode(helm_release.n8n[0].values[0]).executions.data.saveManualExecutions == false &&
      yamldecode(helm_release.n8n[0].values[0]).executions.pruning.enabled &&
      yamldecode(helm_release.n8n[0].values[0]).executions.pruning.maxAge == 336 &&
      yamldecode(helm_release.n8n[0].values[0]).executions.pruning.maxCount == 10000
    )
    error_message = "Both execution-save policy booleans must be independently overridable without altering pruning defaults."
  }
}

run "rejects_invalid_execution_save_on_success_policy" {
  command = plan

  variables {
    n8n_executions_data_save_on_success = "sometimes"
  }

  expect_failures = [var.n8n_executions_data_save_on_success]
}

run "rejects_invalid_execution_save_on_error_policy" {
  command = plan

  variables {
    n8n_executions_data_save_on_error = "sometimes"
  }

  expect_failures = [var.n8n_executions_data_save_on_error]
}

run "rejects_raw_execution_save_policy_environment_names" {
  command = plan

  variables {
    n8n_extra_env = [
      { name = "EXECUTIONS_DATA_SAVE_ON_SUCCESS", value = "all" },
      { name = "EXECUTIONS_DATA_SAVE_ON_ERROR", value = "all" },
      { name = "EXECUTIONS_DATA_SAVE_ON_PROGRESS", value = "false" },
      { name = "EXECUTIONS_DATA_SAVE_MANUAL_EXECUTIONS", value = "true" },
    ]
  }

  expect_failures = [var.n8n_extra_env]
}

run "runtime_control_overrides_render_in_helm_values" {
  command = plan

  variables {
    create_database                         = false
    postgres_external_host                  = "postgres.external.example.com"
    postgres_external_username              = "n8n_app"
    postgres_external_password              = "synthetic-external-postgres-password"
    create_redis                            = false
    redis_external_host                     = "redis.external.example.com"
    n8n_timezone                            = "Europe/Berlin"
    n8n_log_level                           = "debug"
    n8n_log_output                          = "console,file"
    n8n_main_cpu_request                    = "1100m"
    n8n_main_cpu_limit                      = "2100m"
    n8n_main_memory_request                 = "3Gi"
    n8n_main_memory_limit                   = "5Gi"
    n8n_worker_cpu_request                  = "600m"
    n8n_worker_cpu_limit                    = "1100m"
    n8n_worker_memory_request               = "1536Mi"
    n8n_worker_memory_limit                 = "3Gi"
    n8n_webhook_cpu_request                 = "400m"
    n8n_webhook_cpu_limit                   = "900m"
    n8n_webhook_memory_request              = "768Mi"
    n8n_webhook_memory_limit                = "1536Mi"
    n8n_execution_timeout                   = -1
    n8n_execution_timeout_max               = 14400
    n8n_execution_concurrency_limit         = -1
    n8n_worker_concurrency                  = 8
    n8n_pruning_max_age                     = 24
    n8n_pruning_max_count                   = 0
    n8n_termination_grace_period            = 120
    n8n_prestop_sleep                       = 20
    n8n_task_runners_enabled                = false
    n8n_task_runner_cpu_request             = "250m"
    n8n_task_runner_cpu_limit               = "1200m"
    n8n_task_runner_memory_request          = "640Mi"
    n8n_task_runner_memory_limit            = "1280Mi"
    n8n_task_runner_auto_shutdown_timeout   = 0
    n8n_task_runner_request_timeout         = 600
    n8n_templates_enabled                   = false
    n8n_personalization_enabled             = false
    n8n_reinstall_missing_packages          = true
    n8n_community_packages_prevent_loading  = true
    n8n_community_packages_registry         = "https://npm.internal.example.com:4873/repository/npm"
    n8n_license_detach_floating_on_shutdown = true
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).config.timezone == "Europe/Berlin" &&
      yamldecode(helm_release.n8n[0].values[0]).queueMode.workerConcurrency == 8 &&
      yamldecode(helm_release.n8n[0].values[0]).executions.timeout == -1 &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.worker), "N8N_CONCURRENCY_PRODUCTION_LIMIT") &&
      yamldecode(helm_release.n8n[0].values[0]).executions.pruning.maxCount == 0
    )
    error_message = "Runtime overrides must flow through chart-native timezone, execution, and pruning values; n8n_worker_concurrency must render as queueMode.workerConcurrency, and n8n_execution_concurrency_limit = -1 must omit N8N_CONCURRENCY_PRODUCTION_LIMIT from env.worker entirely."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).resources.main.requests.cpu == "1100m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.main.requests.memory == "3Gi" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.main.limits.cpu == "2100m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.main.limits.memory == "5Gi" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.worker.requests.cpu == "600m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.worker.requests.memory == "1536Mi" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.worker.limits.cpu == "1100m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.worker.limits.memory == "3Gi" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.webhookProcessor.requests.cpu == "400m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.webhookProcessor.requests.memory == "768Mi" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.webhookProcessor.limits.cpu == "900m" &&
      yamldecode(helm_release.n8n[0].values[0]).resources.webhookProcessor.limits.memory == "1536Mi"
    )
    error_message = "Every main, worker, and webhook resource override must flow into Helm values."
  }

  assert {
    condition = (
      !yamldecode(helm_release.n8n[0].values[0]).taskRunners.enabled &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).taskRunners.image), "tag") &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).taskRunners), "nativePythonRunner") &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.launcher.autoShutdownTimeout == 0 &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.resources.requests.cpu == "250m" &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.resources.requests.memory == "640Mi" &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.resources.limits.cpu == "1200m" &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.resources.limits.memory == "1280Mi"
    )
    error_message = "Task-runner enablement, an omitted image tag (the chart's appVersion), no nativePythonRunner key (removed on chart 2.0.0), and auto-shutdown override must render."
  }

  assert {
    condition = alltrue([
      for name, value in {
        N8N_LOG_LEVEL                           = "debug"
        N8N_LOG_OUTPUT                          = "console,file"
        N8N_RUNNERS_TASK_REQUEST_TIMEOUT        = "600"
        N8N_LICENSE_DETACH_FLOATING_ON_SHUTDOWN = "true"
        N8N_TEMPLATES_ENABLED                   = "false"
        N8N_PERSONALIZATION_ENABLED             = "false"
        N8N_REINSTALL_MISSING_PACKAGES          = "true"
        N8N_COMMUNITY_PACKAGES_PREVENT_LOADING  = "true"
        N8N_COMMUNITY_PACKAGES_REGISTRY         = "https://npm.internal.example.com:4873/repository/npm"
      } : lookup(yamldecode(helm_release.n8n[0].values[0]).env.shared, name, null) == value
    ])
    error_message = "Every environment-backed runtime override must render on all n8n pod families through env.shared."
  }
}

run "rejects_invalid_runtime_string_formats" {
  command = plan

  variables {
    n8n_image_tag                   = "3.4.1"
    n8n_timezone                    = "Europe Berlin"
    n8n_log_level                   = "trace"
    n8n_log_output                  = "json"
    n8n_task_runner_image_tag       = " 2.35.0 "
    n8n_community_packages_registry = "npm.internal.example.com"
  }

  expect_failures = [
    var.n8n_timezone,
    var.n8n_log_level,
    var.n8n_log_output,
    var.n8n_task_runner_image_tag,
    var.n8n_community_packages_registry,
  ]
}

run "rejects_invalid_pod_resource_quantities" {
  command = plan

  variables {
    n8n_main_cpu_request           = "one core"
    n8n_main_cpu_limit             = "0"
    n8n_main_memory_request        = "two gigs"
    n8n_main_memory_limit          = "0Gi"
    n8n_worker_cpu_request         = "one core"
    n8n_worker_cpu_limit           = "0m"
    n8n_worker_memory_request      = "two gigs"
    n8n_worker_memory_limit        = "-1Gi"
    n8n_webhook_cpu_request        = "one core"
    n8n_webhook_cpu_limit          = "0"
    n8n_webhook_memory_request     = "two gigs"
    n8n_webhook_memory_limit       = "0Mi"
    n8n_task_runner_cpu_request    = "one core"
    n8n_task_runner_cpu_limit      = "0"
    n8n_task_runner_memory_request = "two gigs"
    n8n_task_runner_memory_limit   = "0Gi"
  }

  expect_failures = [
    var.n8n_main_cpu_request,
    var.n8n_main_cpu_limit,
    var.n8n_main_memory_request,
    var.n8n_main_memory_limit,
    var.n8n_worker_cpu_request,
    var.n8n_worker_cpu_limit,
    var.n8n_worker_memory_request,
    var.n8n_worker_memory_limit,
    var.n8n_webhook_cpu_request,
    var.n8n_webhook_cpu_limit,
    var.n8n_webhook_memory_request,
    var.n8n_webhook_memory_limit,
    var.n8n_task_runner_cpu_request,
    var.n8n_task_runner_cpu_limit,
    var.n8n_task_runner_memory_request,
    var.n8n_task_runner_memory_limit,
  ]
}

run "rejects_runtime_values_outside_supported_ranges" {
  command = plan

  variables {
    n8n_execution_timeout                 = 0
    n8n_execution_timeout_max             = 0
    n8n_execution_concurrency_limit       = 0
    n8n_pruning_max_age                   = 0
    n8n_pruning_max_count                 = -1
    n8n_termination_grace_period          = 59
    n8n_prestop_sleep                     = 9
    n8n_task_runner_auto_shutdown_timeout = -1
    n8n_task_runner_request_timeout       = 0
  }

  expect_failures = [
    var.n8n_execution_timeout,
    var.n8n_execution_timeout_max,
    var.n8n_execution_concurrency_limit,
    var.n8n_pruning_max_age,
    var.n8n_pruning_max_count,
    var.n8n_termination_grace_period,
    var.n8n_prestop_sleep,
    var.n8n_task_runner_auto_shutdown_timeout,
    var.n8n_task_runner_request_timeout,
  ]
}

# Chart 2.0 fails its render when a worker gets both queueMode.workerConcurrency
# and N8N_CONCURRENCY_PRODUCTION_LIMIT, so an explicit worker concurrency with
# a production limit must fail at plan time.
run "rejects_worker_concurrency_with_a_production_limit" {
  command = plan

  variables {
    n8n_worker_concurrency          = 10
    n8n_execution_concurrency_limit = 100
  }

  expect_failures = [var.n8n_execution_concurrency_limit]
}

# The default limit (-1) lets n8n_worker_concurrency stand alone.
run "worker_concurrency_alone_needs_no_limit_change" {
  command = plan

  variables {
    n8n_worker_concurrency = 10
  }

  assert {
    condition     = var.n8n_execution_concurrency_limit == -1
    error_message = "n8n_worker_concurrency must plan with the default n8n_execution_concurrency_limit."
  }
}

run "rejects_invalid_worker_concurrency" {
  command = plan

  variables {
    n8n_worker_concurrency = 0
  }

  expect_failures = [var.n8n_worker_concurrency]
}

run "rejects_fractional_worker_concurrency" {
  command = plan

  variables {
    n8n_worker_concurrency = 2.5
  }

  expect_failures = [var.n8n_worker_concurrency]
}

# nullable = false: an explicit null falls back to the default (-1).
run "execution_concurrency_limit_null_falls_back_to_default" {
  command = plan

  variables {
    n8n_execution_concurrency_limit = null
  }

  assert {
    condition     = var.n8n_execution_concurrency_limit == -1
    error_message = "An explicit null n8n_execution_concurrency_limit must fall back to -1."
  }
}

run "rejects_fractional_runtime_counts_and_durations" {
  command = plan

  variables {
    n8n_execution_timeout                 = 1.5
    n8n_execution_timeout_max             = 1.5
    n8n_execution_concurrency_limit       = 1.5
    n8n_pruning_max_age                   = 1.5
    n8n_pruning_max_count                 = 1.5
    n8n_termination_grace_period          = 60.5
    n8n_prestop_sleep                     = 10.5
    n8n_task_runner_auto_shutdown_timeout = 1.5
    n8n_task_runner_request_timeout       = 1.5
  }

  expect_failures = [
    var.n8n_execution_timeout,
    var.n8n_execution_timeout_max,
    var.n8n_execution_concurrency_limit,
    var.n8n_pruning_max_age,
    var.n8n_pruning_max_count,
    var.n8n_termination_grace_period,
    var.n8n_prestop_sleep,
    var.n8n_task_runner_auto_shutdown_timeout,
    var.n8n_task_runner_request_timeout,
  ]
}

# ── Section 8: Custom images, extensions, and arbitrary configuration ────────

run "custom_image_volumes_and_environment_render_on_all_pods" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"

    n8n_image_repository             = "registry.internal:5000/n8n/custom"
    n8n_image_tag                    = "3.4.1-custom"
    n8n_task_runner_image_tag        = "3.4.1"
    n8n_task_runner_image_repository = "registry.internal:5000/n8n/runners"
    n8n_image_pull_secrets           = ["registry-creds", "registry-fallback"]
    n8n_helm_timeout                 = 900
    n8n_custom_extensions_path       = "/opt/n8n-nodes"
    n8n_extra_volumes = [
      {
        name = "custom-nodes"
        config_map = {
          name         = "n8n-custom-nodes"
          default_mode = "0644"
        }
      },
      {
        name = "ca-bundle"
        secret = {
          secret_name  = "internal-ca"
          default_mode = "0444"
        }
      },
      {
        name = "shared-content"
        persistent_volume_claim = {
          claim_name = "shared-content"
          read_only  = true
        }
      },
    ]
    n8n_extra_volume_mounts = [
      { name = "custom-nodes", mount_path = "/opt/n8n-nodes" },
      { name = "ca-bundle", mount_path = "/etc/internal-ca", sub_path = "ca.pem" },
      { name = "shared-content", mount_path = "/mnt/shared", read_only = false },
    ]
    n8n_extra_env = [
      { name = "N8N_DEFAULT_LOCALE", value = "de" },
      { name = "NODE_OPTIONS", value = "--max-old-space-size=4096" },
    ]
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      local.n8n_manages_service_account &&
      local.n8n_service_account_name == "n8n-enterprise-pull" &&
      length(kubernetes_service_account_v1.n8n) == 1
    )
    error_message = "Image pull Secret names must switch the release to the module-managed, collision-free ServiceAccount."
  }

  assert {
    condition = (
      kubernetes_service_account_v1.n8n[0].metadata[0].annotations["azure.workload.identity/client-id"] == "33333333-3333-3333-3333-333333333333" &&
      toset([for secret in kubernetes_service_account_v1.n8n[0].image_pull_secret : secret.name]) == toset(var.n8n_image_pull_secrets)
    )
    error_message = "The module-managed ServiceAccount must preserve workload identity and reference every existing registry Secret by name."
  }

  assert {
    condition     = azurerm_federated_identity_credential.n8n_workload.subject == "system:serviceaccount:n8n:n8n-enterprise-pull"
    error_message = "The workload identity federated subject must follow the active module-managed ServiceAccount."
  }

  assert {
    condition = (
      helm_release.n8n[0].timeout == 900 &&
      yamldecode(helm_release.n8n[0].values[0]).image.repository == "registry.internal:5000/n8n/custom" &&
      yamldecode(helm_release.n8n[0].values[0]).image.tag == "3.4.1-custom" &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.image.tag == "3.4.1" &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.image.repository == "registry.internal:5000/n8n/runners" &&
      !yamldecode(helm_release.n8n[0].values[0]).serviceAccount.create &&
      yamldecode(helm_release.n8n[0].values[0]).serviceAccount.name == "n8n-enterprise-pull"
    )
    error_message = "Custom application and runner images (including the runner's own repository), Helm timeout, and external ServiceAccount selection must render into Helm values."
  }

  assert {
    condition = (
      local.n8n_extra_volumes[0].configMap.name == "n8n-custom-nodes" &&
      local.n8n_extra_volumes[0].configMap.defaultMode == 420 &&
      local.n8n_extra_volumes[1].secret.secretName == "internal-ca" &&
      local.n8n_extra_volumes[1].secret.defaultMode == 292 &&
      local.n8n_extra_volumes[2].persistentVolumeClaim.claimName == "shared-content" &&
      local.n8n_extra_volume_mounts[1].subPath == "ca.pem"
    )
    error_message = "Typed ConfigMap, Secret, PVC, mode, and sub-path inputs must translate to chart-compatible Kubernetes values."
  }

  assert {
    condition = (
      length(yamldecode(helm_release.n8n[0].values[0]).extraVolumes) == 3 &&
      length(yamldecode(helm_release.n8n[0].values[0]).extraVolumeMounts) == 3 &&
      yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_CUSTOM_EXTENSIONS"] == "/opt/n8n-nodes" &&
      yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_DEFAULT_LOCALE"] == "de"
    )
    error_message = "Top-level all-pod volumes, the extension path, and safe additional environment values must render once in the shared chart contract."
  }
}

run "rejects_invalid_custom_image_and_volume_inputs" {
  command = plan

  variables {
    n8n_image_tag          = "3.4.1"
    n8n_image_repository   = "https://registry.example.com/n8n"
    n8n_image_pull_secrets = ["registry-creds", "registry-creds"]
    n8n_helm_timeout       = 59.5
    n8n_extra_volumes = [
      {
        name       = "custom-nodes"
        config_map = { name = "custom-nodes" }
        secret     = { secret_name = "custom-nodes" }
      },
    ]
  }

  expect_failures = [
    var.n8n_image_repository,
    var.n8n_image_pull_secrets,
    var.n8n_helm_timeout,
    var.n8n_extra_volumes,
  ]
}

run "rejects_image_pull_secret_label_over_63_characters" {
  command = plan

  variables {
    n8n_image_pull_secrets = ["${join("", [for i in range(64) : "a"])}.registry-creds"]
  }

  expect_failures = [
    var.n8n_image_pull_secrets,
  ]
}

run "rejects_extra_mount_without_declared_volume" {
  command = plan

  variables {
    n8n_extra_volume_mounts = [
      { name = "missing-volume", mount_path = "/opt/n8n-nodes" },
    ]
  }

  expect_failures = [var.n8n_extra_volume_mounts]
}

run "rejects_multiple_custom_extension_paths" {
  command = plan

  variables {
    n8n_image_tag              = "3.4.1"
    n8n_image_repository       = "registry.example.com/n8n"
    n8n_task_runner_image_tag  = "3.4.1"
    n8n_custom_extensions_path = "/opt/nodes;/opt/more-nodes"
  }

  expect_failures = [var.n8n_custom_extensions_path]
}

run "rejects_unsafe_custom_extension_path" {
  command = plan

  variables {
    n8n_image_tag              = "3.4.1"
    n8n_image_repository       = "registry.example.com/n8n"
    n8n_task_runner_image_tag  = "3.4.1"
    n8n_custom_extensions_path = "/home/node/.n8n/custom"
  }

  expect_failures = [var.n8n_custom_extensions_path]
}

run "rejects_duplicate_additional_environment_names" {
  command = plan

  variables {
    n8n_extra_env = [
      { name = "N8N_DEFAULT_LOCALE", value = "de" },
      { name = "N8N_DEFAULT_LOCALE", value = "en" },
    ]
  }

  expect_failures = [var.n8n_extra_env]
}

run "rejects_reserved_additional_environment_names" {
  command = plan

  variables {
    n8n_extra_env = [
      { name = "DB_POSTGRESDB_HOST", value = "override" },
      { name = "QUEUE_BULL_REDIS_HOST", value = "override" },
      { name = "N8N_ENCRYPTION_KEY", value = "override" },
      { name = "N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_NAME", value = "override" },
      { name = "AZURE_CLIENT_ID", value = "override" },
      { name = "N8N_LICENSE_ACTIVATION_KEY", value = "override" },
      { name = "N8N_LICENSE_CERT", value = "override" },
    ]
  }

  expect_failures = [var.n8n_extra_env]
}

# The mixed fixture above already fails n8n_extra_env on several other
# reserved names, so it cannot prove DB_POSTGRESDB_SSL_CA alone is reserved
# (it would fail even if that one entry were allowed through). This isolates
# it: the chart renders that name from database.ssl.ca, so a caller entry
# would duplicate the CA the module delivers.
run "rejects_reserved_ssl_ca_environment_name" {
  command = plan

  variables {
    n8n_extra_env = [
      { name = "DB_POSTGRESDB_SSL_CA", value = "override" },
    ]
  }

  expect_failures = [var.n8n_extra_env]
}

# Isolated so the combined fixture above cannot mask N8N_LICENSE_CERT being
# accepted (the N8N_LICENSE_ prefix reservation is what rejects it).
run "rejects_reserved_license_cert_environment_name" {
  command = plan

  variables {
    n8n_extra_env = [
      { name = "N8N_LICENSE_CERT", value = "override" },
    ]
  }

  expect_failures = [var.n8n_extra_env]
}

# ── Credential overwrites (caller-managed Secret reference) ──────────────────

run "credentials_overwrite_secret_ref_defaults_to_null" {
  command = plan

  assert {
    condition = (
      var.n8n_credentials_overwrite_secret_ref == null &&
      length(local.n8n_credentials_overwrite_env) == 0 &&
      length(local.n8n_extra_volumes) == 0 &&
      length(local.n8n_extra_volume_mounts) == 0
    )
    error_message = "The credential overwrite Secret reference must default to null and emit no environment variable, volume, or mount."
  }
}

run "credentials_overwrite_secret_ref_wires_default_key" {
  command = plan

  # External PostgreSQL/Redis plus the workload-identity override make the
  # whole Helm values string plan-known, so the last assert can decode it
  # (same setup as custom_image_volumes_and_environment_render_on_all_pods).
  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"

    n8n_credentials_overwrite_secret_ref = {
      name = "n8n-credentials-overwrite"
    }
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = local.n8n_extra_volumes == [
      {
        name = "credentials-overwrite"
        secret = {
          secretName = "n8n-credentials-overwrite"
          items = [
            {
              key  = "credentials-overwrite.json"
              path = "credentials-overwrite.json"
            },
          ]
        }
      },
    ]
    error_message = "The managed volume must project only the default credential overwrite key from the caller-managed Secret."
  }

  assert {
    condition = local.n8n_extra_volume_mounts == [
      {
        name      = "credentials-overwrite"
        mountPath = "/etc/n8n/credentials-overwrite"
        readOnly  = true
      },
    ]
    error_message = "The credential overwrite Secret must be mounted read-only at its dedicated directory."
  }

  assert {
    condition = (
      length(local.n8n_credentials_overwrite_env) == 1 &&
      local.n8n_credentials_overwrite_env[0].name == "CREDENTIALS_OVERWRITE_DATA_FILE" &&
      local.n8n_credentials_overwrite_env[0].value == "/etc/n8n/credentials-overwrite/credentials-overwrite.json"
    )
    error_message = "CREDENTIALS_OVERWRITE_DATA_FILE must point at the projected default key."
  }

  # The locals above are what the chart values are built from; this closes the
  # loop on the rendered Helm contract so a future refactor of n8n.tf cannot
  # silently drop the env entry, the volume, or the mount from the release.
  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).env.shared["CREDENTIALS_OVERWRITE_DATA_FILE"] == "/etc/n8n/credentials-overwrite/credentials-overwrite.json" &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.shared), "CREDENTIALS_OVERWRITE_DATA") &&
      one([for volume in yamldecode(helm_release.n8n[0].values[0]).extraVolumes : volume.secret.secretName if volume.name == "credentials-overwrite"]) == "n8n-credentials-overwrite" &&
      one([for mount in yamldecode(helm_release.n8n[0].values[0]).extraVolumeMounts : mount.readOnly if mount.name == "credentials-overwrite"]) == true
    )
    error_message = "The rendered Helm values must carry CREDENTIALS_OVERWRITE_DATA_FILE, the credentials-overwrite Secret volume, and its read-only mount, and must not carry CREDENTIALS_OVERWRITE_DATA."
  }
}

run "credentials_overwrite_secret_ref_wires_custom_key" {
  command = plan

  variables {
    n8n_credentials_overwrite_secret_ref = {
      name = "n8n-credentials-overwrite"
      key  = "shared_oauth.json"
    }
  }

  assert {
    condition = (
      local.n8n_extra_volumes[0].secret.items[0].key == "shared_oauth.json" &&
      local.n8n_extra_volumes[0].secret.items[0].path == "shared_oauth.json" &&
      local.n8n_credentials_overwrite_env[0].value == "/etc/n8n/credentials-overwrite/shared_oauth.json"
    )
    error_message = "A custom Secret key must drive both the projected filename and CREDENTIALS_OVERWRITE_DATA_FILE."
  }
}

run "credentials_overwrite_secret_ref_appends_after_caller_volumes" {
  command = plan

  variables {
    n8n_credentials_overwrite_secret_ref = { name = "n8n-credentials-overwrite" }
    n8n_extra_volumes                    = [{ name = "custom-nodes", config_map = { name = "custom-nodes" } }]
    n8n_extra_volume_mounts              = [{ name = "custom-nodes", mount_path = "/opt/n8n-nodes" }]
  }

  assert {
    condition = (
      length(local.n8n_extra_volumes) == 2 &&
      local.n8n_extra_volumes[0].name == "custom-nodes" &&
      local.n8n_extra_volumes[1].name == "credentials-overwrite" &&
      length(local.n8n_extra_volume_mounts) == 2 &&
      local.n8n_extra_volume_mounts[0].mountPath == "/opt/n8n-nodes" &&
      local.n8n_extra_volume_mounts[1].mountPath == "/etc/n8n/credentials-overwrite"
    )
    error_message = "Caller-supplied volumes and mounts must be preserved in order, with the managed credential overwrite entries appended last."
  }
}

run "credentials_overwrite_secret_ref_rejects_invalid_secret_name" {
  command = plan

  variables {
    n8n_credentials_overwrite_secret_ref = {
      name = "N8N Credentials"
    }
  }

  expect_failures = [var.n8n_credentials_overwrite_secret_ref]
}

run "credentials_overwrite_secret_ref_rejects_invalid_key" {
  command = plan

  variables {
    n8n_credentials_overwrite_secret_ref = {
      name = "n8n-credentials-overwrite"
      key  = "nested/credentials.json"
    }
  }

  expect_failures = [var.n8n_credentials_overwrite_secret_ref]
}

run "credentials_overwrite_escape_hatch_remains_valid_when_reference_is_null" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"

    n8n_extra_env = [
      {
        name  = "CREDENTIALS_OVERWRITE_DATA_FILE"
        value = "/existing/credentials-overwrite.json"
      },
    ]
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  # The plan completing without expect_failures is what proves the validation
  # leaves the escape hatch alone while the reference is null. The assert adds
  # the other half: the module emits no CREDENTIALS_OVERWRITE_DATA_FILE of its
  # own, so the caller's entry is the only one in the rendered env list.
  assert {
    condition = (
      length(local.n8n_credentials_overwrite_env) == 0 &&
      contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.shared), "CREDENTIALS_OVERWRITE_DATA_FILE")
    )
    error_message = "With the Secret reference unset, the module must not emit its own CREDENTIALS_OVERWRITE_DATA_FILE next to the caller's escape-hatch entry."
  }
}

run "credentials_overwrite_secret_ref_rejects_overwrite_env_conflict" {
  command = plan

  variables {
    n8n_credentials_overwrite_secret_ref = {
      name = "n8n-credentials-overwrite"
    }
    n8n_extra_env = [
      { name = "CREDENTIALS_OVERWRITE_DATA", value = "{}" },
    ]
  }

  expect_failures = [var.n8n_credentials_overwrite_secret_ref]
}

run "credentials_overwrite_secret_ref_rejects_overwrite_file_env_conflict" {
  command = plan

  variables {
    n8n_credentials_overwrite_secret_ref = {
      name = "n8n-credentials-overwrite"
    }
    n8n_extra_env = [
      { name = "CREDENTIALS_OVERWRITE_DATA_FILE", value = "/existing/credentials-overwrite.json" },
    ]
  }

  expect_failures = [var.n8n_credentials_overwrite_secret_ref]
}

run "worker_extra_env_renders_only_on_worker" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    n8n_worker_extra_env = [
      { name = "N8N_WORKER_CUSTOM_TUNING_FLAG", value = "10" },
    ]
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).env.worker["N8N_WORKER_CUSTOM_TUNING_FLAG"] == "10" &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.shared), "N8N_WORKER_CUSTOM_TUNING_FLAG")
    )
    error_message = "n8n_worker_extra_env must render under env.worker and nowhere else."
  }
}

run "worker_extra_env_omitted_by_default" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }
  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).env.worker == {}
    error_message = "env.worker must be empty when n8n_worker_extra_env is empty and n8n_execution_concurrency_limit keeps its -1 default."
  }
}

run "worker_extra_env_rejects_reserved_name" {
  command = plan

  variables {
    n8n_worker_extra_env = [
      { name = "QUEUE_BULL_REDIS_HOST", value = "override" },
    ]
  }

  expect_failures = [var.n8n_worker_extra_env]
}

run "worker_extra_env_rejects_duplicate_name" {
  command = plan

  variables {
    n8n_worker_extra_env = [
      { name = "N8N_WORKER_CUSTOM_TUNING_FLAG", value = "10" },
      { name = "N8N_WORKER_CUSTOM_TUNING_FLAG", value = "20" },
    ]
  }

  expect_failures = [var.n8n_worker_extra_env]
}

run "worker_extra_env_rejects_invalid_identifier" {
  command = plan

  variables {
    n8n_worker_extra_env = [
      { name = "1_BAD_NAME", value = "x" },
    ]
  }

  expect_failures = [var.n8n_worker_extra_env]
}

run "worker_extra_env_rejects_graceful_shutdown_timeout_name" {
  command = plan

  variables {
    n8n_worker_extra_env = [{ name = "N8N_GRACEFUL_SHUTDOWN_TIMEOUT", value = "120" }]
  }

  expect_failures = [var.n8n_worker_extra_env]
}

run "credentials_overwrite_secret_ref_rejects_worker_overwrite_env_conflict" {
  command = plan

  variables {
    n8n_credentials_overwrite_secret_ref = {
      name = "n8n-credentials-overwrite"
    }
    n8n_worker_extra_env = [
      { name = "CREDENTIALS_OVERWRITE_DATA", value = "{}" },
    ]
  }

  expect_failures = [var.n8n_credentials_overwrite_secret_ref]
}

run "credentials_overwrite_secret_ref_rejects_pool_overwrite_env_conflict" {
  command = plan

  variables {
    n8n_credentials_overwrite_secret_ref = {
      name = "n8n-credentials-overwrite"
    }
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools = [
      {
        name      = "gpu"
        extra_env = [{ name = "CREDENTIALS_OVERWRITE_DATA", value = "{}" }]
      },
    ]
  }

  expect_failures = [var.n8n_credentials_overwrite_secret_ref]
}

run "credentials_overwrite_secret_ref_rejects_volume_name_conflict" {
  command = plan

  variables {
    n8n_credentials_overwrite_secret_ref = {
      name = "n8n-credentials-overwrite"
    }
    n8n_extra_volumes = [
      { name = "credentials-overwrite", secret = { secret_name = "existing-overwrite" } },
    ]
    n8n_extra_volume_mounts = [
      { name = "credentials-overwrite", mount_path = "/existing/credentials-overwrite" },
    ]
  }

  expect_failures = [var.n8n_credentials_overwrite_secret_ref]
}

run "credentials_overwrite_secret_ref_rejects_mount_path_conflict" {
  command = plan

  variables {
    n8n_credentials_overwrite_secret_ref = {
      name = "n8n-credentials-overwrite"
    }
    n8n_extra_volumes = [
      { name = "existing-overwrite", secret = { secret_name = "existing-overwrite" } },
    ]
    n8n_extra_volume_mounts = [
      { name = "existing-overwrite", mount_path = "/etc/n8n/credentials-overwrite" },
    ]
  }

  expect_failures = [var.n8n_credentials_overwrite_secret_ref]
}

run "warns_when_custom_extensions_have_no_backing_content" {
  command = plan

  variables {
    n8n_custom_extensions_path = "/opt/n8n-nodes"
  }

  expect_failures = [check.custom_extensions_path_requires_a_source]
}

run "warns_when_custom_image_has_no_explicit_runner_tag" {
  command = plan

  variables {
    n8n_image_tag        = "3.4.1"
    n8n_image_repository = "registry.example.com/n8n"
  }

  expect_failures = [check.custom_image_tag_needs_a_task_runner_tag]
}

run "warns_when_runner_tag_mismatches_application_version" {
  command = plan

  variables {
    n8n_image_repository      = "registry.example.com/n8n"
    n8n_image_tag             = "3.4.1-custom"
    n8n_task_runner_image_tag = "3.4.0"
  }

  expect_failures = [check.task_runner_image_tag_matches_application_version]
}

run "warns_when_image_pull_secrets_are_inert" {
  command = plan

  variables {
    n8n_image_pull_secrets = ["registry-creds"]
  }

  expect_failures = [check.image_pull_secrets_need_a_custom_image]
}

run "image_pull_secrets_with_only_a_runner_mirror_do_not_warn" {
  command = plan

  variables {
    n8n_image_tag                    = "3.4.1"
    n8n_image_pull_secrets           = ["registry-creds"]
    n8n_task_runner_image_repository = "registry.example.com/runners"
    n8n_task_runner_image_tag        = "3.4.1"
  }
}

# A runner mirror is only an image in effect while task runners run. With
# them off, the pull secrets are inert again and the repository itself is
# ignored, so both warnings fire. Same pairing as terraform-aws-n8n's
# image_pull_secrets_with_a_disabled_runner_mirror_warns.
run "image_pull_secrets_with_a_disabled_runner_mirror_warns" {
  command = plan

  variables {
    n8n_image_pull_secrets           = ["registry-creds"]
    n8n_task_runner_image_repository = "registry.example.com/runners"
    n8n_task_runners_enabled         = false
  }

  expect_failures = [
    check.task_runner_image_repository_requires_task_runners,
    check.image_pull_secrets_need_a_custom_image,
  ]
}

# Without an explicit runner tag the sidecar inherits n8n_image_tag, which the
# mirror may not carry. custom_image_tag_needs_a_task_runner_tag stays quiet
# here even with a custom application image, because its message names the
# public n8nio/runners image that is no longer in use.
run "warns_when_runner_mirror_has_no_explicit_tag" {
  command = plan

  variables {
    n8n_image_tag                    = "3.4.1"
    n8n_image_repository             = "registry.example.com/n8n"
    n8n_task_runner_image_repository = "registry.example.com/runners"
  }

  expect_failures = [check.custom_task_runner_repository_needs_an_explicit_tag]
}

# The same warning must not depend on a custom application image.
run "warns_when_runner_only_mirror_has_no_explicit_tag" {
  command = plan

  variables {
    n8n_task_runner_image_repository = "registry.example.com/runners"
  }

  expect_failures = [check.custom_task_runner_repository_needs_an_explicit_tag]
}

run "rejects_runner_repository_with_a_scheme" {
  command = plan

  variables {
    n8n_task_runner_image_repository = "https://registry.example.com/runners"
  }

  expect_failures = [var.n8n_task_runner_image_repository]
}

run "rejects_runner_repository_with_a_tag" {
  command = plan

  variables {
    n8n_task_runner_image_repository = "registry.example.com/runners:2.35.0"
  }

  expect_failures = [var.n8n_task_runner_image_repository]
}

run "rejects_runner_repository_with_a_digest" {
  command = plan

  variables {
    n8n_task_runner_image_repository = "registry.example.com/runners@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  }

  expect_failures = [var.n8n_task_runner_image_repository]
}

run "rejects_runner_repository_with_an_uppercase_path" {
  command = plan

  variables {
    n8n_task_runner_image_repository = "registry.example.com/Runners"
  }

  expect_failures = [var.n8n_task_runner_image_repository]
}

run "rejects_runner_repository_with_a_trailing_slash" {
  command = plan

  variables {
    n8n_task_runner_image_repository = "registry.example.com/runners/"
  }

  expect_failures = [var.n8n_task_runner_image_repository]
}

# 248 characters pass the grammar, but Docker normalizes a single-component
# name to "library/<name>", a 256-character path.
run "rejects_bare_runner_repository_over_the_normalized_length" {
  command = plan

  variables {
    n8n_task_runner_image_repository = join("", [for i in range(248) : "a"])
  }

  expect_failures = [var.n8n_task_runner_image_repository]
}

# 247 characters plus the implicit "library/" is exactly 255, the limit.
run "accepts_bare_runner_repository_at_the_normalized_limit" {
  command = plan

  variables {
    n8n_image_tag                    = "3.4.1"
    n8n_task_runner_image_repository = join("", [for i in range(247) : "a"])
    n8n_task_runner_image_tag        = "3.4.1"
  }
}

# docker.io/ is stripped as the host and the single remaining component still
# gains "library/", so this normalizes to the same 256-character path.
run "rejects_docker_hub_alias_runner_repository_over_the_normalized_length" {
  command = plan

  variables {
    n8n_task_runner_image_repository = "docker.io/${join("", [for i in range(248) : "a"])}"
  }

  expect_failures = [var.n8n_task_runner_image_repository]
}

run "rejects_bare_application_repository_over_the_normalized_length" {
  command = plan

  variables {
    n8n_image_tag             = "3.4.1"
    n8n_image_repository      = join("", [for i in range(248) : "a"])
    n8n_task_runner_image_tag = "3.4.1"
  }

  expect_failures = [var.n8n_image_repository]
}

# The registry host does not count toward Docker's 255-character path limit,
# so a 255-character path behind a registry is valid for both repositories.
# Both repositories must render, and taskRunners.image must carry no
# repository key when the input is null (checked by the next run).
run "accepts_a_255_character_repository_path_behind_a_registry" {
  command = plan

  variables {
    n8n_image_tag              = "3.4.1"
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"

    n8n_image_repository             = "registry.example.com/${join("", [for i in range(255) : "a"])}"
    n8n_task_runner_image_repository = "registry.example.com/${join("", [for i in range(255) : "b"])}"
    n8n_task_runner_image_tag        = "3.4.1"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      length(yamldecode(helm_release.n8n[0].values[0]).image.repository) == 276 &&
      length(yamldecode(helm_release.n8n[0].values[0]).taskRunners.image.repository) == 276
    )
    error_message = "A 255-character path behind a registry host must pass validation and render for both the application and runner images."
  }
}

run "runner_repository_is_omitted_from_helm_values_when_null" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).taskRunners.image), "repository") &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).taskRunners.image), "tag")
    )
    error_message = "With n8n_task_runner_image_repository null, taskRunners.image must omit repository so the chart's n8nio/runners default applies, and with n8n_image_tag also null the tag must be omitted so the runner follows the chart's appVersion."
  }
}

run "warns_when_extra_volume_is_not_mounted" {
  command = plan

  variables {
    n8n_extra_volumes = [
      { name = "unused-config", config_map = { name = "unused-config" } },
    ]
  }

  expect_failures = [check.extra_volumes_should_be_mounted]
}

run "warns_when_runner_tag_is_inert" {
  command = plan

  variables {
    n8n_image_tag             = "3.4.1"
    n8n_task_runners_enabled  = false
    n8n_task_runner_image_tag = "3.4.1"
  }

  expect_failures = [check.task_runner_image_tag_requires_task_runners]
}

# ── Section 9: Binary data, execution data, and observability ────────────────

run "azure_binary_defaults_and_disabled_observability_render" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  override_resource {
    target          = azurerm_storage_account.n8n[0]
    override_during = plan
    values = {
      id                    = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/n8ntestn8nfiles"
      name                  = "n8ntestn8nfiles"
      primary_blob_endpoint = "https://n8ntestn8nfiles.blob.core.windows.net/"
    }
  }

  override_resource {
    target          = azurerm_storage_container.n8n[0]
    override_during = plan
    values = {
      id   = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/n8ntestn8nfiles/blobServices/default/containers/n8n-data"
      name = "n8n-data"
    }
  }

  assert {
    condition = (
      var.n8n_binary_data_storage_mode == "azure" &&
      !var.azure_blob_retain_read_access &&
      var.n8n_execution_data_storage_mode == "database" &&
      local.n8n_azure_storage_enabled
    )
    error_message = "The default must write binary data to Azure, retain Azure reads, and keep execution data in PostgreSQL."
  }

  assert {
    condition = alltrue([
      for name, value in {
        N8N_DEFAULT_BINARY_DATA_MODE                = "azure"
        N8N_EXECUTION_DATA_STORAGE_MODE             = "database"
        N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_NAME     = "n8ntestn8nfiles"
        N8N_EXTERNAL_STORAGE_AZURE_CONTAINER_NAME   = "n8n-data"
        N8N_EXTERNAL_STORAGE_AZURE_AUTH_AUTO_DETECT = "true"
      } : lookup(yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared, name, null) == value
    ])
    error_message = "Azure binary defaults and DefaultAzureCredential settings must render through the all-pod environment contract."
  }

  assert {
    condition     = !contains(keys(yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared), "N8N_AVAILABLE_BINARY_DATA_MODES")
    error_message = "N8N_AVAILABLE_BINARY_DATA_MODES must not render; n8n 2.x ignores it and logs it as deprecated."
  }

  assert {
    condition = length([
      for k in keys(yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared) : k
      if k == "N8N_METRICS" || startswith(k, "N8N_OTEL_") || startswith(k, "N8N_LOG_STREAMING_")
    ]) == 0
    error_message = "Metrics, OpenTelemetry, and log-streaming variables must be absent at their disabled defaults."
  }

  assert {
    condition     = yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared["N8N_ENFORCE_SETTINGS_FILE_PERMISSIONS"] == "true"
    error_message = "N8N_ENFORCE_SETTINGS_FILE_PERMISSIONS must always render true now that no shared-filesystem mode exists."
  }
}

run "azure_execution_mode_is_independent_from_binary_mode" {
  command = plan

  variables {
    create_database                            = false
    postgres_external_host                     = "postgres.external.example.com"
    postgres_external_username                 = "n8n_app"
    postgres_external_password                 = "synthetic-external-postgres-password"
    create_redis                               = false
    redis_external_host                        = "redis.external.example.com"
    n8n_binary_data_storage_mode               = "database"
    n8n_execution_data_storage_mode            = "azure"
    azure_blob_container_stores_execution_data = true
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  override_resource {
    target          = azurerm_storage_account.n8n[0]
    override_during = plan
    values = {
      id                    = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/n8ntestn8nfiles"
      name                  = "n8ntestn8nfiles"
      primary_blob_endpoint = "https://n8ntestn8nfiles.blob.core.windows.net/"
    }
  }

  override_resource {
    target          = azurerm_storage_container.n8n[0]
    override_during = plan
    values = {
      id   = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/n8ntestn8nfiles/blobServices/default/containers/n8n-data"
      name = "n8n-data"
    }
  }

  assert {
    condition = (
      yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared["N8N_DEFAULT_BINARY_DATA_MODE"] == "database" &&
      yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared["N8N_EXECUTION_DATA_STORAGE_MODE"] == "azure" &&
      local.n8n_azure_storage_enabled &&
      length(azurerm_storage_management_policy.n8n_binary) == 0
    )
    error_message = "Azure execution offload must work independently from the database binary backend and must suppress broad Blob expiry."
  }
}

run "connection_string_auth_takes_precedence" {
  command = plan

  variables {
    create_database              = false
    postgres_external_host       = "postgres.external.example.com"
    postgres_external_username   = "n8n_app"
    postgres_external_password   = "synthetic-external-postgres-password"
    create_redis                 = false
    redis_external_host          = "redis.external.example.com"
    azure_blob_connection_string = "DefaultEndpointsProtocol=https;AccountName=n8ntestn8nfiles;AccountKey=synthetic"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  override_resource {
    target          = azurerm_storage_account.n8n[0]
    override_during = plan
    values = {
      id                    = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/n8ntestn8nfiles"
      name                  = "n8ntestn8nfiles"
      primary_blob_endpoint = "https://n8ntestn8nfiles.blob.core.windows.net/"
    }
  }

  override_resource {
    target          = azurerm_storage_container.n8n[0]
    override_during = plan
    values = {
      id   = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/n8ntestn8nfiles/blobServices/default/containers/n8n-data"
      name = "n8n-data"
    }
  }

  assert {
    condition = (
      yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared["N8N_EXTERNAL_STORAGE_AZURE_CONNECTION_STRING"] == { secretKeyRef = { name = "n8n-env-secret", key = "N8N_EXTERNAL_STORAGE_AZURE_CONNECTION_STRING", optional = true } } &&
      nonsensitive(kubernetes_secret_v1.n8n_env[0].data["N8N_EXTERNAL_STORAGE_AZURE_CONNECTION_STRING"]) == "DefaultEndpointsProtocol=https;AccountName=n8ntestn8nfiles;AccountKey=synthetic" &&
      !strcontains(nonsensitive(helm_release.n8n[0].values[0]), "AccountKey=synthetic") &&
      contains(keys(yamldecode(nonsensitive(helm_release.n8n[0].values[0])).podAnnotations), "checksum/env-secret") &&
      length([for k in keys(yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared) : k if contains([
        "N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_NAME",
        "N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_KEY",
        "N8N_EXTERNAL_STORAGE_AZURE_AUTH_AUTO_DETECT",
      ], k)]) == 0
    )
    error_message = "Connection-string authentication must take precedence, reach env.shared only as a secretKeyRef to n8n-env-secret (never as a literal in the Helm values), roll pods through checksum/env-secret, and omit account-name, account-key, and auto-detect variables."
  }
}

run "rejects_filesystem_binary_data_storage_mode" {
  command = plan

  variables {
    n8n_binary_data_storage_mode = "filesystem"
  }

  expect_failures = [var.n8n_binary_data_storage_mode]
}

run "rejects_inline_memory_binary_data_storage_mode" {
  command = plan

  variables {
    n8n_binary_data_storage_mode = "default"
  }

  expect_failures = [var.n8n_binary_data_storage_mode]
}

run "rejects_filesystem_execution_data_storage_mode" {
  command = plan

  variables {
    n8n_execution_data_storage_mode = "filesystem"
  }

  expect_failures = [var.n8n_execution_data_storage_mode]
}

run "rejects_azure_execution_mode_without_lifecycle_guard" {
  command = plan

  variables {
    n8n_execution_data_storage_mode = "azure"
  }

  expect_failures = [var.n8n_execution_data_storage_mode]
}

# The n8n-3.x floor (helm_release.n8n's precondition) is unconditional,
# unlike the Azure-mode-specific 2.29 floor below it: it applies even to a
# database-only deployment that never touches Azure storage, because every
# chart 2.x release needs n8n 3.x regardless of storage mode.
run "database_only_mode_still_enforces_the_n8n_3_floor" {
  command = plan

  variables {
    n8n_binary_data_storage_mode    = "database"
    n8n_execution_data_storage_mode = "database"
    n8n_image_tag                   = "2.28.9"
  }

  expect_failures = [helm_release.n8n]
}

run "retained_azure_read_access_keeps_blob_connection" {
  command = plan

  variables {
    n8n_binary_data_storage_mode    = "database"
    n8n_execution_data_storage_mode = "database"
    azure_blob_retain_read_access   = true
  }

  assert {
    condition     = local.n8n_azure_storage_enabled && length(azurerm_role_assignment.n8n_blob_data_contributor) == 1
    error_message = "azure_blob_retain_read_access must keep the Azure connection and Blob role assignment after writes move to database."
  }
}

# Covers leaving Azure for both binary and execution data on a caller-managed
# container: the retained role must target the caller's container, not a
# module-managed one that does not exist on this path.
run "retained_azure_read_access_scopes_role_to_existing_container" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "existingaccount"
    existing_blob_container_name          = "existing-container"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/existingaccount/blobServices/default/containers/existing-container"
    existing_blob_endpoint                = "https://existingaccount.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
    n8n_binary_data_storage_mode          = "database"
    n8n_execution_data_storage_mode       = "database"
    azure_blob_retain_read_access         = true
  }

  assert {
    condition = (
      length(azurerm_storage_container.n8n) == 0 &&
      length(azurerm_role_assignment.n8n_blob_data_contributor) == 1 &&
      azurerm_role_assignment.n8n_blob_data_contributor[0].scope == "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/existingaccount/blobServices/default/containers/existing-container" &&
      nonsensitive(local.azure_blob_connection).container_name == "existing-container"
    )
    error_message = "azure_blob_retain_read_access with create_blob_storage = false must keep the role assignment scoped to existing_blob_container_id and the connection on existing_blob_container_name."
  }
}

# The three runs below decode the rendered Helm values, so they use external
# PostgreSQL/Redis and an identity override to keep helm_release.n8n[0].values
# known at plan time (see AGENTS.md).
run "retained_azure_read_access_renders_existing_container_connection" {
  command = plan

  variables {
    create_database                       = false
    postgres_external_host                = "external-pg.example.com"
    postgres_external_username            = "n8n"
    postgres_external_password            = "external-password-value"
    create_redis                          = false
    redis_external_host                   = "redis.external.example.com"
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "existingaccount"
    existing_blob_container_name          = "existing-container"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/existingaccount/blobServices/default/containers/existing-container"
    existing_blob_endpoint                = "https://existingaccount.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
    n8n_binary_data_storage_mode          = "database"
    n8n_execution_data_storage_mode       = "database"
    azure_blob_retain_read_access         = true
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = alltrue([
      for name, value in {
        N8N_DEFAULT_BINARY_DATA_MODE                = "database"
        N8N_EXECUTION_DATA_STORAGE_MODE             = "database"
        N8N_EXTERNAL_STORAGE_AZURE_CONTAINER_NAME   = "existing-container"
        N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_NAME     = "existingaccount"
        N8N_EXTERNAL_STORAGE_AZURE_AUTH_AUTO_DETECT = "true"
      } : lookup(yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared, name, null) == value
    ])
    error_message = "Retained Azure read access on a caller-managed container must render that container's connection with workload-identity auto-detection while both write modes are database."
  }
}

run "retained_azure_read_access_renders_account_key_connection" {
  command = plan

  variables {
    create_database                 = false
    postgres_external_host          = "external-pg.example.com"
    postgres_external_username      = "n8n"
    postgres_external_password      = "external-password-value"
    create_redis                    = false
    redis_external_host             = "redis.external.example.com"
    n8n_binary_data_storage_mode    = "database"
    n8n_execution_data_storage_mode = "database"
    azure_blob_retain_read_access   = true
    azure_blob_account_key          = "synthetic-storage-account-key"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      length(azurerm_role_assignment.n8n_blob_data_contributor) == 0 &&
      lookup(yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared, "N8N_EXTERNAL_STORAGE_AZURE_CONTAINER_NAME", null) == "n8n-data" &&
      lookup(yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared, "N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_KEY", null) == { secretKeyRef = { name = "n8n-env-secret", key = "N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_KEY", optional = true } } &&
      nonsensitive(keys(kubernetes_secret_v1.n8n_env[0].data)) == tolist(["N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_KEY"]) &&
      nonsensitive(kubernetes_secret_v1.n8n_env[0].data["N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_KEY"]) == "synthetic-storage-account-key" &&
      !strcontains(nonsensitive(helm_release.n8n[0].values[0]), "synthetic-storage-account-key") &&
      !contains(keys(yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared), "N8N_EXTERNAL_STORAGE_AZURE_AUTH_AUTO_DETECT")
    )
    error_message = "Retained Azure read access with account-key authentication must render the container, the account key only as a secretKeyRef to n8n-env-secret, no auto-detection, and no workload-identity role assignment."
  }
}

run "database_only_modes_render_no_azure_connection" {
  command = plan

  variables {
    create_database                 = false
    postgres_external_host          = "external-pg.example.com"
    postgres_external_username      = "n8n"
    postgres_external_password      = "external-password-value"
    create_redis                    = false
    redis_external_host             = "redis.external.example.com"
    n8n_binary_data_storage_mode    = "database"
    n8n_execution_data_storage_mode = "database"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = length([
      for k in keys(yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared) : k
      if startswith(k, "N8N_EXTERNAL_STORAGE_AZURE_")
    ]) == 0
    error_message = "Without an Azure mode or azure_blob_retain_read_access, no Azure storage connection variable may render."
  }
}

# Tombstone for the input removed after 0.1.0. Any non-null value, including
# the old default, must fail with the migration message rather than be
# silently ignored.
run "rejects_removed_available_binary_data_modes" {
  command = plan

  variables {
    n8n_available_binary_data_modes = ["azure"]
  }

  expect_failures = [var.n8n_available_binary_data_modes]
}

run "rejects_removed_available_binary_data_modes_after_leaving_azure" {
  command = plan

  variables {
    n8n_binary_data_storage_mode    = "database"
    n8n_available_binary_data_modes = ["database", "azure"]
  }

  expect_failures = [var.n8n_available_binary_data_modes]
}

run "database_only_modes_grant_no_blob_role" {
  command = plan

  variables {
    n8n_binary_data_storage_mode    = "database"
    n8n_execution_data_storage_mode = "database"
  }

  assert {
    condition     = !local.n8n_azure_storage_enabled && length(azurerm_role_assignment.n8n_blob_data_contributor) == 0
    error_message = "A database-only deployment without azure_blob_retain_read_access must not grant the workload identity Blob Data Contributor."
  }
}

# n8n reads N8N_WEBHOOK_URL from 2.30.0 on; an older image reads only the
# legacy WEBHOOK_URL and would otherwise advertise http://<host>:5678.
run "renders_legacy_webhook_url_for_pre_2_30_images" {
  command = plan

  # This pins an n8n version below 3.0, which chart 2.x cannot run, so the
  # image-version precondition on helm_release.n8n fails the plan as well
  # (no prerelease exemption, matching terraform-aws-n8n). The asserts here
  # still pin the version logic itself.
  expect_failures = [helm_release.n8n]

  variables {
    n8n_binary_data_storage_mode    = "database"
    n8n_execution_data_storage_mode = "database"
    n8n_image_tag                   = "2.29.9-custom"
    n8n_task_runner_image_tag       = "2.29.9"
    n8n_webhook_url                 = "https://hooks.example.com"
  }

  assert {
    condition = (
      local.n8n_needs_legacy_webhook_url_env &&
      length(local.n8n_legacy_webhook_url_env) == 1 &&
      local.n8n_legacy_webhook_url_env[0].name == "WEBHOOK_URL" &&
      local.n8n_legacy_webhook_url_env[0].value == "https://hooks.example.com"
    )
    error_message = "An n8n image older than 2.30.0 must receive WEBHOOK_URL with the same value as N8N_WEBHOOK_URL."
  }
}

run "omits_legacy_webhook_url_from_2_30_0" {
  command = plan

  # This pins an n8n version below 3.0, which chart 2.x cannot run, so the
  # image-version precondition on helm_release.n8n fails the plan as well
  # (no prerelease exemption, matching terraform-aws-n8n). The asserts here
  # still pin the version logic itself.
  expect_failures = [helm_release.n8n]

  variables {
    n8n_image_tag = "2.30.0"
  }

  assert {
    condition     = !local.n8n_needs_legacy_webhook_url_env && length(local.n8n_legacy_webhook_url_env) == 0
    error_message = "n8n 2.30.0 and later read N8N_WEBHOOK_URL, so the deprecated WEBHOOK_URL must not render."
  }
}

run "retained_azure_read_access_enforces_n8n_2_29_floor" {
  command = plan

  variables {
    n8n_binary_data_storage_mode    = "database"
    n8n_execution_data_storage_mode = "database"
    azure_blob_retain_read_access   = true
    n8n_image_tag                   = "2.28.9"
  }

  expect_failures = [var.n8n_image_tag]
}

run "observability_controls_render_on_all_pods" {
  command = plan

  variables {
    create_database                    = false
    postgres_external_host             = "postgres.external.example.com"
    postgres_external_username         = "n8n_app"
    postgres_external_password         = "synthetic-external-postgres-password"
    create_redis                       = false
    redis_external_host                = "redis.external.example.com"
    n8n_metrics_enabled                = true
    n8n_otel_enabled                   = true
    n8n_otel_exporter_otlp_endpoint    = "https://otel.example.com:4318"
    n8n_otel_exporter_otlp_headers     = "authorization=Bearer synthetic-token"
    n8n_otel_exporter_service_name     = "n8n-test"
    n8n_otel_traces_sample_rate        = 0.25
    n8n_otel_traces_include_node_spans = false
    n8n_otel_traces_inject_outbound    = false
    n8n_otel_traces_production_only    = false
    n8n_log_streaming_managed_by_env   = true
    n8n_log_streaming_destinations = [
      {
        type             = "webhook"
        label            = "Audit"
        enabled          = true
        subscribedEvents = ["n8n.audit", "n8n.workflow"]
        url              = "https://logs.example.com/n8n"
        method           = "POST"
        sendHeaders      = true
        specifyHeaders   = "keypair"
        headerParameters = {
          parameters = [{ name = "Authorization", value = "Bearer synthetic-log-token" }]
        }
        circuitBreaker = { maxFailures = 5, failureWindow = 60000 }
      },
      {
        type     = "syslog"
        label    = "SIEM"
        host     = "syslog.example.com"
        port     = 6514
        protocol = "tls"
        facility = 16
      },
      {
        type  = "sentry"
        label = "Sentry"
        dsn   = "https://public@sentry.example.com/1"
      },
    ]
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  override_resource {
    target          = azurerm_storage_account.n8n[0]
    override_during = plan
    values = {
      id                    = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/n8ntestn8nfiles"
      name                  = "n8ntestn8nfiles"
      primary_blob_endpoint = "https://n8ntestn8nfiles.blob.core.windows.net/"
    }
  }

  override_resource {
    target          = azurerm_storage_container.n8n[0]
    override_during = plan
    values = {
      id   = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/n8ntestn8nfiles/blobServices/default/containers/n8n-data"
      name = "n8n-data"
    }
  }

  assert {
    condition = alltrue([
      for name, value in {
        N8N_METRICS                        = "true"
        N8N_OTEL_ENABLED                   = "true"
        N8N_OTEL_EXPORTER_OTLP_ENDPOINT    = "https://otel.example.com:4318"
        N8N_OTEL_EXPORTER_SERVICE_NAME     = "n8n-test"
        N8N_OTEL_TRACES_SAMPLE_RATE        = "0.25"
        N8N_OTEL_TRACES_INCLUDE_NODE_SPANS = "false"
        N8N_OTEL_TRACES_INJECT_OUTBOUND    = "false"
        N8N_OTEL_TRACES_PRODUCTION_ONLY    = "false"
        N8N_LOG_STREAMING_MANAGED_BY_ENV   = "true"
      } : lookup(yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared, name, null) == value
    ])
    error_message = "Metrics and every OpenTelemetry control must render through the shared all-pod environment list."
  }

  assert {
    condition = (
      yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared["N8N_OTEL_EXPORTER_OTLP_HEADERS"] == { secretKeyRef = { name = "n8n-env-secret", key = "N8N_OTEL_EXPORTER_OTLP_HEADERS", optional = true } } &&
      yamldecode(nonsensitive(helm_release.n8n[0].values[0])).env.shared["N8N_LOG_STREAMING_DESTINATIONS"] == { secretKeyRef = { name = "n8n-env-secret", key = "N8N_LOG_STREAMING_DESTINATIONS", optional = true } } &&
      toset(nonsensitive(keys(kubernetes_secret_v1.n8n_env[0].data))) == toset(["N8N_OTEL_EXPORTER_OTLP_HEADERS", "N8N_LOG_STREAMING_DESTINATIONS"]) &&
      nonsensitive(kubernetes_secret_v1.n8n_env[0].data["N8N_OTEL_EXPORTER_OTLP_HEADERS"]) == "authorization=Bearer synthetic-token" &&
      kubernetes_secret_v1.n8n_env[0].metadata[0].name == "n8n-env-secret" &&
      !strcontains(nonsensitive(helm_release.n8n[0].values[0]), "synthetic-token") &&
      !strcontains(nonsensitive(helm_release.n8n[0].values[0]), "synthetic-log-token") &&
      !strcontains(nonsensitive(helm_release.n8n[0].values[0]), "sentry.example.com")
    )
    error_message = "OTLP headers and log-streaming destinations can carry credentials: they must reach env.shared only as secretKeyRefs to n8n-env-secret, which holds the values, and never appear as literals in the Helm values (chart 2.0 writes literals into ConfigMaps)."
  }

  assert {
    condition = (
      issensitive(var.n8n_otel_exporter_otlp_headers) &&
      issensitive(var.n8n_log_streaming_destinations) &&
      length(nonsensitive(local.n8n_log_streaming_destinations)) == 3 &&
      !contains(keys(nonsensitive(local.n8n_log_streaming_destinations)[0]), "dsn")
    )
    error_message = "Observability credentials must remain sensitive and absent optional destination fields must be removed before JSON encoding."
  }

  assert {
    condition = (
      strcontains(nonsensitive(kubernetes_secret_v1.n8n_env[0].data["N8N_LOG_STREAMING_DESTINATIONS"]), "\"type\":\"webhook\"") &&
      strcontains(nonsensitive(kubernetes_secret_v1.n8n_env[0].data["N8N_LOG_STREAMING_DESTINATIONS"]), "\"type\":\"syslog\"") &&
      strcontains(nonsensitive(kubernetes_secret_v1.n8n_env[0].data["N8N_LOG_STREAMING_DESTINATIONS"]), "\"type\":\"sentry\"")
    )
    error_message = "Typed webhook, syslog, and Sentry destinations must be JSON encoded into N8N_LOG_STREAMING_DESTINATIONS."
  }
}

run "rejects_invalid_observability_inputs" {
  command = plan

  variables {
    n8n_otel_exporter_otlp_endpoint = "grpc://otel.example.com"
    n8n_otel_exporter_otlp_headers  = ""
    n8n_otel_exporter_service_name  = ""
    n8n_otel_traces_sample_rate     = 1.5
    n8n_log_streaming_destinations = [
      { type = "webhook" },
      { type = "syslog", host = "syslog.example.com", port = 70000 },
    ]
  }

  expect_failures = [
    var.n8n_otel_exporter_otlp_endpoint,
    var.n8n_otel_exporter_otlp_headers,
    var.n8n_otel_exporter_service_name,
    var.n8n_otel_traces_sample_rate,
    var.n8n_log_streaming_destinations,
  ]
}

run "warns_when_otel_tuning_is_disabled" {
  command = plan

  variables {
    n8n_otel_exporter_otlp_endpoint = "https://otel.example.com:4318"
    n8n_otel_exporter_otlp_headers  = "authorization=Bearer synthetic-token"
  }

  expect_failures = [check.otel_tuning_requires_master_switch]

  assert {
    condition     = length(try(nonsensitive(kubernetes_secret_v1.n8n_env[0].data), {})) == 0 && length(local.n8n_secret_env_names) == 0
    error_message = "Inert OTLP headers (n8n_otel_enabled = false) must not reach n8n-env-secret."
  }
}

run "warns_when_log_streaming_destinations_are_ui_managed" {
  command = plan

  variables {
    n8n_log_streaming_destinations = [
      { type = "sentry", dsn = "https://public@sentry.example.com/1" },
    ]
  }

  expect_failures = [check.log_streaming_destinations_require_managed_by_env]

  assert {
    condition     = length(try(nonsensitive(kubernetes_secret_v1.n8n_env[0].data), {})) == 0 && length(local.n8n_secret_env_names) == 0
    error_message = "Inert log-streaming destinations (n8n_log_streaming_managed_by_env = false) must not reach n8n-env-secret."
  }
}

run "warns_when_otel_headers_secret_ref_is_disabled" {
  command = plan

  variables {
    n8n_otel_exporter_otlp_headers_secret_ref = { name = "caller-otel-headers" }
  }

  expect_failures = [check.otel_tuning_requires_master_switch]

  assert {
    condition     = length(local.n8n_caller_secret_env_refs) == 0
    error_message = "An inert OTLP headers reference (n8n_otel_enabled = false) must not render a secretKeyRef."
  }
}

run "warns_when_log_streaming_destinations_secret_ref_is_ui_managed" {
  command = plan

  variables {
    n8n_log_streaming_destinations_secret_ref = { name = "caller-log-streaming" }
  }

  expect_failures = [check.log_streaming_destinations_require_managed_by_env]

  assert {
    condition     = length(local.n8n_caller_secret_env_refs) == 0
    error_message = "An inert log-streaming reference (n8n_log_streaming_managed_by_env = false) must not render a secretKeyRef."
  }
}

run "rejects_storage_and_observability_environment_overrides" {
  command = plan

  variables {
    n8n_extra_env = [
      { name = "N8N_DEFAULT_BINARY_DATA_MODE", value = "filesystem" },
      { name = "N8N_EXECUTION_DATA_STORAGE_MODE", value = "filesystem" },
      { name = "N8N_METRICS", value = "true" },
      { name = "N8N_OTEL_ENABLED", value = "true" },
      { name = "N8N_LOG_STREAMING_MANAGED_BY_ENV", value = "true" },
    ]
  }

  expect_failures = [var.n8n_extra_env]
}

# ── Section 10: Workload autoscaling and capacity checks ────────────────────

run "workload_autoscalers_and_replica_floors_render" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      var.n8n_main_hpa_min_replicas == 2 &&
      var.n8n_main_hpa_max_replicas == 6 &&
      var.n8n_main_hpa_cpu_threshold == 60 &&
      var.n8n_webhook_hpa_min_replicas == 2 &&
      var.n8n_webhook_hpa_max_replicas == 8 &&
      var.n8n_webhook_hpa_cpu_threshold == 65 &&
      var.n8n_worker_keda_min_replicas == 1 &&
      var.n8n_worker_keda_max_replicas == 10 &&
      var.n8n_worker_keda_jobs_per_replica == 5
    )
    error_message = "Main, webhook, and worker autoscaler defaults must match the AWS sibling."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).hpa.main.enabled &&
      yamldecode(helm_release.n8n[0].values[0]).hpa.main.minReplicas == 2 &&
      yamldecode(helm_release.n8n[0].values[0]).hpa.main.maxReplicas == 6 &&
      yamldecode(helm_release.n8n[0].values[0]).hpa.main.targetCPUUtilizationPercentage == 60
    )
    error_message = "The chart-managed main HPA must use the configured floor, ceiling, and CPU target."
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).hpa.webhookProcessor.enabled == false
    error_message = "hpa.webhookProcessor.enabled must be false: chart 2.0 renders its own n8n-webhook-processor HPA by default, which collides on name with the Terraform-managed HPA scaling.tf owns."
  }

  assert {
    condition = (
      kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook[0].spec[0].scale_target_ref[0].name == "n8n-webhook-processor" &&
      kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook[0].spec[0].min_replicas == 2 &&
      kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook[0].spec[0].max_replicas == 8 &&
      kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook[0].spec[0].metric[0].resource[0].target[0].average_utilization == 65
    )
    error_message = "The module-managed webhook HPA must target only the webhook Deployment with the configured scaling bounds."
  }

  assert {
    condition = (
      kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook[0].spec[0].behavior[0].scale_up[0].stabilization_window_seconds == 0 &&
      kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook[0].spec[0].behavior[0].scale_up[0].select_policy == "Max" &&
      length(kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook[0].spec[0].behavior[0].scale_up[0].policy) == 2
    )
    error_message = "The webhook HPA must preserve immediate default scale-up and Kubernetes' default scale-up policies."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).multiMain.replicas == 2 &&
      yamldecode(helm_release.n8n[0].values[0]).queueMode.workerReplicaCount == 1 &&
      yamldecode(helm_release.n8n[0].values[0]).webhookProcessor.replicaCount == 2
    )
    error_message = "Every Helm deployment replica count must equal its matching autoscaler floor."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).keda.worker.minReplicaCount == 1 &&
      yamldecode(helm_release.n8n[0].values[0]).keda.worker.maxReplicaCount == 10 &&
      length(yamldecode(helm_release.n8n[0].values[0]).keda.worker.triggers) == 2 &&
      toset([for trigger in yamldecode(helm_release.n8n[0].values[0]).keda.worker.triggers : trigger.metadata.listName]) == toset(["bull:jobs:wait", "bull:jobs:active"]) &&
      alltrue([for trigger in yamldecode(helm_release.n8n[0].values[0]).keda.worker.triggers : trigger.metadata.listLength == "5"])
    )
    error_message = "Worker KEDA must own only the worker Deployment and scale from both queue lists using the configured jobs-per-replica target."
  }
}

run "raised_autoscaler_floors_drive_helm_replica_counts" {
  command = plan

  variables {
    create_database                                       = false
    postgres_external_host                                = "postgres.external.example.com"
    postgres_external_username                            = "n8n_app"
    postgres_external_password                            = "synthetic-external-postgres-password"
    create_redis                                          = false
    redis_external_host                                   = "redis.external.example.com"
    n8n_main_hpa_min_replicas                             = 3
    n8n_webhook_hpa_min_replicas                          = 4
    n8n_worker_keda_min_replicas                          = 5
    n8n_webhook_hpa_scale_up_stabilization_window_seconds = 300
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).multiMain.replicas == 3 &&
      yamldecode(helm_release.n8n[0].values[0]).queueMode.workerReplicaCount == 5 &&
      yamldecode(helm_release.n8n[0].values[0]).webhookProcessor.replicaCount == 4 &&
      kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook[0].spec[0].min_replicas == 4 &&
      kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook[0].spec[0].behavior[0].scale_up[0].stabilization_window_seconds == 300
    )
    error_message = "Raised floors and the webhook stabilization window must reach both Helm and the module-owned HPA."
  }
}

run "rejects_inverted_main_autoscaler_range" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas = 8
    n8n_main_hpa_max_replicas = 6
  }

  expect_failures = [var.n8n_main_hpa_min_replicas]
}

run "rejects_inverted_webhook_autoscaler_range" {
  command = plan

  variables {
    n8n_webhook_hpa_min_replicas = 10
    n8n_webhook_hpa_max_replicas = 8
  }

  expect_failures = [var.n8n_webhook_hpa_min_replicas]
}

run "rejects_inverted_worker_autoscaler_range" {
  command = plan

  variables {
    n8n_worker_keda_min_replicas = 20
    n8n_worker_keda_max_replicas = 10
  }

  expect_failures = [var.n8n_worker_keda_min_replicas]
}

# External database and Redis keep helm_release.n8n[0].values known at plan time;
# the module-managed Redis hostname is only known after apply.
run "omits_worker_pause_annotations_by_default" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "external-pg.example.com"
    postgres_external_username = "n8n"
    postgres_external_password = "external-password-value"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).keda.worker.pause == false && yamldecode(helm_release.n8n[0].values[0]).keda.worker.pausedReplicaCount == null
    error_message = "Worker KEDA autoscaling must not be paused by default, with no held replica count."
  }
}

run "renders_paused_worker_autoscaling_with_a_held_count" {
  command = plan

  variables {
    create_database                      = false
    postgres_external_host               = "external-pg.example.com"
    postgres_external_username           = "n8n"
    postgres_external_password           = "external-password-value"
    create_redis                         = false
    redis_external_host                  = "redis.external.example.com"
    n8n_worker_keda_pause                = true
    n8n_worker_keda_paused_replica_count = 0
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).keda.worker.pause == true && yamldecode(helm_release.n8n[0].values[0]).keda.worker.pausedReplicaCount == 0
    error_message = "n8n_worker_keda_pause and n8n_worker_keda_paused_replica_count must reach keda.worker.pause / pausedReplicaCount, including a zero hold count."
  }
}

run "rejects_negative_paused_worker_replica_count" {
  command = plan

  variables {
    n8n_worker_keda_pause                = true
    n8n_worker_keda_paused_replica_count = -1
  }

  expect_failures = [var.n8n_worker_keda_paused_replica_count]
}

run "warns_when_paused_worker_replica_count_is_inert" {
  command = plan

  variables {
    n8n_worker_keda_paused_replica_count = 2
  }

  expect_failures = [check.worker_keda_paused_replica_count_requires_pause]
}

# keda.worker.pause's version floor (1.13.0) predates chart 2.0 by several
# minors, and n8n_chart_version now rejects every chart below major 2 (no
# prerelease exemption, variables.tf): no accepted n8n_chart_version on the
# default repository can be numerically below that floor any more, so the
# warning half of this check is unreachable there. It still applies to
# local.n8n_chart_version_is_prerelease's sibling, a custom
# n8n_chart_repository (skips_worker_pause_chart_check_on_a_mirrored_chart
# below), and the numeric-compare behavior itself is covered by
# allows_worker_pause_on_supported_charts and
# allows_worker_pause_on_a_later_major_chart.
run "allows_worker_pause_on_supported_charts" {
  command = plan

  variables {
    n8n_worker_keda_pause                = true
    n8n_worker_keda_paused_replica_count = 0
  }

  assert {
    condition     = local.n8n_worker_keda_pause_supported
    error_message = "The default chart 2.0.0 must count as pause-capable."
  }
}

# The version floor that warns at 1.12.0 upstream proves nothing about a
# mirror's chart, so the check stays silent there, like the shutdown check.
run "skips_worker_pause_chart_check_on_a_mirrored_chart" {
  command = plan

  variables {
    n8n_image_tag         = "3.4.1"
    n8n_chart_repository  = "oci://mirror.example.com/n8n-helm-chart"
    n8n_chart_version     = "2.0.0"
    n8n_worker_keda_pause = true
  }

  assert {
    condition     = local.n8n_worker_keda_pause_supported
    error_message = "A custom n8n_chart_repository must not be judged by the upstream pause version floor."
  }
}

run "allows_worker_pause_on_a_later_major_chart" {
  command = plan

  variables {
    n8n_chart_version     = "2.0.0"
    n8n_worker_keda_pause = true
  }

  assert {
    condition     = local.n8n_worker_keda_pause_supported
    error_message = "A later major chart must count as pause-capable (numeric compare, not string compare)."
  }
}

run "rejects_invalid_autoscaler_tuning_values" {
  command = plan

  variables {
    n8n_main_hpa_cpu_threshold                            = 0
    n8n_webhook_hpa_cpu_threshold                         = 101
    n8n_webhook_hpa_scale_up_stabilization_window_seconds = 3601
    n8n_worker_keda_jobs_per_replica                      = 0
  }

  expect_failures = [
    var.n8n_main_hpa_cpu_threshold,
    var.n8n_webhook_hpa_cpu_threshold,
    var.n8n_webhook_hpa_scale_up_stabilization_window_seconds,
    var.n8n_worker_keda_jobs_per_replica,
  ]
}

run "rejects_fractional_autoscaler_counts" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas    = 2.5
    n8n_webhook_hpa_max_replicas = 8.5
    n8n_worker_keda_max_replicas = 10.5
  }

  expect_failures = [
    var.n8n_main_hpa_min_replicas,
    var.n8n_webhook_hpa_max_replicas,
    var.n8n_worker_keda_max_replicas,
  ]
}

run "known_sku_warns_when_autoscaler_maxima_exceed_capacity" {
  command = plan

  variables {
    n8n_main_hpa_max_replicas = 100
  }

  expect_failures = [
    check.autoscaling_maxima_fit_aks_capacity,
    check.postgres_pool_size_fits_known_max_connections,
  ]

  assert {
    condition = (
      local.aks_node_vcpus == 4 &&
      local.aks_modeled_system_node_count + local.aks_modeled_user_node_count == 12 &&
      local.n8n_peak_cpu_request_millis > local.n8n_schedulable_cpu_millis
    )
    error_message = "The default Standard_D4s_v4 map and both AKS pool ceilings must drive an objective over-capacity warning."
  }
}

run "known_larger_sku_capacity_fit_stays_clean" {
  command = plan

  variables {
    aks_node_vm_size             = "Standard_D8s_v4"
    aks_node_count_max           = 2
    n8n_main_hpa_max_replicas    = 10
    n8n_webhook_hpa_max_replicas = 20
    n8n_worker_keda_max_replicas = 15
  }

  assert {
    condition = (
      local.aks_node_vcpus == 8 &&
      local.aks_modeled_system_node_count + local.aks_modeled_user_node_count == 4 &&
      local.n8n_peak_cpu_request_millis <= local.n8n_schedulable_cpu_millis
    )
    error_message = "A known 8-vCPU SKU with internally consistent maxima must fit without a capacity warning."
  }
}

run "unknown_vm_sku_silences_advisory_capacity_check" {
  command = plan

  variables {
    aks_node_vm_size          = "Standard_CustomMonster_v1"
    n8n_main_hpa_max_replicas = 200
  }

  expect_failures = [check.postgres_pool_size_fits_known_max_connections]

  assert {
    condition = (
      local.aks_node_vcpus_derived == null &&
      !local.n8n_capacity_model_readable &&
      kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook[0].spec[0].max_replicas == 8
    )
    error_message = "A syntactically valid VM SKU outside the reviewed map must suppress only the advisory check and leave the plan intact."
  }
}

run "mixed_pool_sizes_sum_separate_capacity_contributions" {
  command = plan

  variables {
    aks_node_vm_size          = "Standard_D2s_v4"
    aks_node_count_max        = 4
    aks_system_node_vm_size   = "Standard_D8s_v4"
    aks_system_node_count_max = 2
  }

  assert {
    condition = (
      local.aks_node_vcpus == 2 &&
      local.aks_system_node_vcpus == 8 &&
      local.aks_modeled_user_node_count == 4 &&
      local.aks_modeled_system_node_count == 2 &&
      local.n8n_capacity_model_readable
    )
    error_message = "A system pool overridden to a different, known VM size must contribute its own vCPU count and ceiling to the capacity model instead of assuming the user pool's size."
  }

  # Independently derived: user 4 x (2000m - 100m reserved - 260m daemons) =
  # 6560m, plus system 2 x (8000m - 180m - 260m) = 15120m, less 820m cluster
  # control requests = 20860m.
  assert {
    condition     = local.n8n_schedulable_cpu_millis == 20860
    error_message = "Mixed pool sizes must sum each pool's own schedulable CPU before subtracting cluster control requests once (expected 20860m)."
  }
}

# Boundary pair for the mixed-size model: the default maxima request 15400m.
# Two Standard_D2s_v4 system nodes leave 4 x 1640m + 2 x 1640m - 820m = 9020m
# with a 4-node D2s_v4 user pool, so the plan must warn; a system pool of two
# Standard_D8s_v4 nodes (20860m above) fits.
run "mixed_pool_sizes_warn_when_small_system_pool_leaves_too_little" {
  command = plan

  variables {
    aks_node_vm_size          = "Standard_D2s_v4"
    aks_node_count_max        = 4
    aks_system_node_vm_size   = "Standard_D2s_v4"
    aks_system_node_count_max = 2
  }

  expect_failures = [check.autoscaling_maxima_fit_aks_capacity]
}

run "mixed_pool_sizes_fit_with_larger_system_pool" {
  command = plan

  variables {
    aks_node_vm_size          = "Standard_D2s_v4"
    aks_node_count_max        = 4
    aks_system_node_vm_size   = "Standard_D8s_v4"
    aks_system_node_count_max = 2
  }

  assert {
    condition     = local.n8n_peak_cpu_request_millis <= local.n8n_schedulable_cpu_millis
    error_message = "The default maxima must fit the mixed-size pools; otherwise the warning run above proves nothing."
  }
}

# A tainted system pool contributes nothing to n8n capacity, so its SKU must
# neither count nor silence the user-pool-only model.
run "tainted_system_pool_ignores_system_overrides_in_capacity_model" {
  command = plan

  variables {
    aks_system_pool_critical_addons_only = true
    aks_system_node_vm_size              = "Standard_CustomMonster_v1"
    aks_system_node_count_max            = 3
  }

  assert {
    condition = (
      local.aks_modeled_system_node_count == 0 &&
      local.n8n_capacity_model_readable &&
      local.n8n_schedulable_cpu_millis == var.aks_node_count_max * local.aks_node_schedulable_cpu_millis - 300
    )
    error_message = "With the system pool tainted, an unmapped system SKU must not silence the check, and only the user pool less KEDA's 300m may count."
  }
}

run "unknown_system_vm_sku_silences_advisory_capacity_check_even_with_known_user_sku" {
  command = plan

  variables {
    aks_node_vm_size        = "Standard_D8s_v4"
    aks_system_node_vm_size = "Standard_CustomMonster_v1"
  }

  assert {
    condition = (
      local.aks_node_vcpus_derived != null &&
      local.aks_system_node_vcpus_derived == null &&
      !local.n8n_capacity_model_readable
    )
    error_message = "The capacity model must stay silent when either pool's effective VM size is outside the reviewed SKU map, even when the other pool's size is known."
  }
}

# ── Single-main topology and maintenance safeguards ─────────────────────────

run "default_main_topology_is_multi_main" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).multiMain.enabled == true &&
      yamldecode(helm_release.n8n[0].values[0]).multiMain.replicas == 2 &&
      yamldecode(helm_release.n8n[0].values[0]).replicaCount == 2 &&
      yamldecode(helm_release.n8n[0].values[0]).strategy == {} &&
      yamldecode(helm_release.n8n[0].values[0]).pdb.minAvailable == 1 &&
      yamldecode(helm_release.n8n[0].values[0]).hpa.main.minReplicas == 2 &&
      yamldecode(helm_release.n8n[0].values[0]).hpa.main.maxReplicas == 6 &&
      local.n8n_main_hpa_effective_max_replicas == 6
    )
    error_message = "Leaving main topology inputs unchanged must preserve multi-main, its floor/ceiling, chart rollout defaults, and a PDB protecting one replica."
  }
}

run "single_main_with_higher_ceiling_clamps_effective_maximum" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas  = 1
    n8n_main_hpa_max_replicas  = 20
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).multiMain.enabled == false &&
      yamldecode(helm_release.n8n[0].values[0]).replicaCount == 1 &&
      yamldecode(helm_release.n8n[0].values[0]).strategy.type == "Recreate" &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).strategy), "rollingUpdate") &&
      yamldecode(helm_release.n8n[0].values[0]).pdb.minAvailable == 0 &&
      yamldecode(helm_release.n8n[0].values[0]).hpa.main.minReplicas == 1 &&
      yamldecode(helm_release.n8n[0].values[0]).hpa.main.maxReplicas == 1 &&
      local.n8n_main_hpa_effective_max_replicas == 1
    )
    error_message = "A main minimum of 1 must select single-main, disable multi-main, clamp the HPA/effective ceiling to 1 regardless of the configured maximum, use Recreate without rollingUpdate, and allow voluntary eviction through a zero-minimum PDB."
  }
}

run "restoring_multi_main_replicas_reverts_all_safeguards" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas  = 3
    n8n_main_hpa_max_replicas  = 10
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).multiMain.enabled == true &&
      yamldecode(helm_release.n8n[0].values[0]).multiMain.replicas == 3 &&
      yamldecode(helm_release.n8n[0].values[0]).replicaCount == 3 &&
      yamldecode(helm_release.n8n[0].values[0]).strategy == {} &&
      yamldecode(helm_release.n8n[0].values[0]).pdb.minAvailable == 1 &&
      yamldecode(helm_release.n8n[0].values[0]).hpa.main.maxReplicas == 10 &&
      local.n8n_main_hpa_effective_max_replicas == 10
    )
    error_message = "Raising the main minimum back above 1 must restore multi-main, its configured ceiling, chart rollout behavior, and a PDB minimum of 1."
  }
}

run "single_main_retains_default_floating_license_detach" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas  = 1
    n8n_main_hpa_max_replicas  = 1
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_LICENSE_DETACH_FLOATING_ON_SHUTDOWN"] == "false"
    error_message = "Single-main must retain the same N8N_LICENSE_DETACH_FLOATING_ON_SHUTDOWN=false default as multi-main."
  }
}

run "multi_main_retains_default_floating_license_detach" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_LICENSE_DETACH_FLOATING_ON_SHUTDOWN"] == "false"
    error_message = "Multi-main (the default) must render N8N_LICENSE_DETACH_FLOATING_ON_SHUTDOWN=false."
  }
}

run "raising_unused_single_main_maximum_does_not_raise_capacity_demand" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas = 1
    n8n_main_hpa_max_replicas = 1
  }

  assert {
    condition     = local.n8n_main_hpa_effective_max_replicas == 1 && local.n8n_peak_cpu_request_millis == (local.n8n_cpu_request_millis.main + local.n8n_main_task_runner_cpu_millis) + var.n8n_worker_keda_max_replicas * (local.n8n_cpu_request_millis.worker + local.n8n_cpu_request_millis.task_runner) + var.n8n_webhook_hpa_max_replicas * local.n8n_cpu_request_millis.webhook
    error_message = "Single-main capacity demand must use the clamped effective ceiling of 1 main replica, not the configured maximum."
  }
}

run "single_main_high_maximum_matches_capacity_demand_at_maximum_one" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas = 1
    n8n_main_hpa_max_replicas = 20
  }

  assert {
    condition     = local.n8n_main_hpa_effective_max_replicas == 1 && local.n8n_peak_cpu_request_millis == (local.n8n_cpu_request_millis.main + local.n8n_main_task_runner_cpu_millis) + var.n8n_worker_keda_max_replicas * (local.n8n_cpu_request_millis.worker + local.n8n_cpu_request_millis.task_runner) + var.n8n_webhook_hpa_max_replicas * local.n8n_cpu_request_millis.webhook
    error_message = "Raising the unused single-main maximum from 1 to 20 must not change modeled CPU demand — it must remain identical to the maximum-1 case."
  }
}

run "rejects_single_main_minimum_below_one" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas = 0
  }

  expect_failures = [var.n8n_main_hpa_min_replicas]
}

run "rejects_main_maximum_below_one" {
  command = plan

  variables {
    n8n_main_hpa_max_replicas = 0
  }

  expect_failures = [var.n8n_main_hpa_max_replicas]
}

# ── Section 11: Default Application Gateway ingress ─────────────────────────

run "public_application_gateway_ingress_renders_by_default" {
  command = plan

  assert {
    condition = (
      length(azurerm_application_gateway.n8n) == 1 &&
      length(azurerm_public_ip.appgw) == 1 &&
      length(azurerm_user_assigned_identity.appgw_tls_cert) == 1 &&
      length(azurerm_user_assigned_identity.agic) == 1 &&
      length(azurerm_kubernetes_cluster.n8n[0].ingress_application_gateway) == 1 &&
      length(kubernetes_ingress_v1.n8n) == 1
    )
    error_message = "Managed ingress defaults must create the public gateway, identities, AKS AGIC addon, and Kubernetes Ingress."
  }

  assert {
    condition     = azurerm_application_gateway.n8n[0].http2_enabled == false
    error_message = "The Application Gateway frontend must keep HTTP/2 disabled to prevent intermittent editor asset resets."
  }

  assert {
    condition = (
      azurerm_application_gateway.n8n[0].timeouts.create == null &&
      azurerm_application_gateway.n8n[0].timeouts.update == null &&
      azurerm_application_gateway.n8n[0].timeouts.delete == "20m"
    )
    error_message = "The Application Gateway must bound delete to 20m and leave create/update at the provider's default."
  }

  assert {
    condition = (
      azurerm_public_ip.appgw[0].allocation_method == "Static" &&
      azurerm_public_ip.appgw[0].sku == "Standard" &&
      length(azurerm_application_gateway.n8n[0].frontend_ip_configuration) == 1
    )
    error_message = "Public mode must use one static Standard public IP as the only Application Gateway frontend."
  }

  assert {
    condition = (
      azurerm_application_gateway.n8n[0].sku[0].name == "WAF_v2" &&
      azurerm_application_gateway.n8n[0].sku[0].capacity == 2 &&
      length(azurerm_application_gateway.n8n[0].autoscale_configuration) == 0 &&
      azurerm_application_gateway.n8n[0].ssl_policy[0].policy_name == "AppGwSslPolicy20220101S" &&
      one([for listener in azurerm_application_gateway.n8n[0].http_listener : listener.protocol if listener.name == "default-listener"]) == "Https"
    )
    error_message = "The default gateway must use fixed two-instance WAF_v2 capacity and the explicit modern TLS policy."
  }

  assert {
    condition = (
      length(azurerm_web_application_firewall_policy.appgw) == 1 &&
      azurerm_web_application_firewall_policy.appgw[0].policy_settings[0].mode == "Detection" &&
      azurerm_web_application_firewall_policy.appgw[0].managed_rules[0].managed_rule_set[0].version == "3.2"
    )
    error_message = "WAF_v2 must create an OWASP 3.2 policy in Detection mode by default."
  }

  assert {
    condition     = azurerm_web_application_firewall_policy.appgw[0].policy_settings[0].file_upload_enforcement == false
    error_message = "The WAF policy must pin file_upload_enforcement = false, the value azurerm 4.x always sent, so a provider default change cannot start enforcing the upload limit on existing gateways."
  }

  assert {
    condition = (
      azurerm_network_security_group.appgw[0].name == local.appgw_nsg_name &&
      azurerm_subnet_network_security_group_association.appgw[0].subnet_id == var.appgw_subnet_id &&
      one([for rule in azurerm_network_security_group.appgw[0].security_rule : rule.source_address_prefix if rule.name == "AllowN8nFrontend"]) == "Internet"
    )
    error_message = "The gateway subnet NSG must allow public frontend traffic by default and attach to appgw_subnet_id."
  }

  assert {
    condition = (
      azurerm_role_assignment.agic_addon_appgw_contributor[0].role_definition_name == "Contributor" &&
      azurerm_role_assignment.agic_addon_appgw_tls_uami_operator[0].role_definition_name == "Managed Identity Operator" &&
      azurerm_role_assignment.agic_addon_appgw_subnet_network_contributor[0].role_definition_name == "Network Contributor" &&
      azurerm_role_assignment.agic_addon_rg_reader[0].role_definition_name == "Reader"
    )
    error_message = "The AGIC addon identity must receive its gateway, TLS identity, subnet, and resource-group permissions."
  }

  assert {
    condition = (
      kubernetes_ingress_v1.n8n[0].metadata[0].annotations["appgw.ingress.kubernetes.io/ssl-redirect"] == "true" &&
      kubernetes_ingress_v1.n8n[0].metadata[0].annotations["appgw.ingress.kubernetes.io/cookie-based-affinity"] == "true" &&
      !contains(keys(kubernetes_ingress_v1.n8n[0].metadata[0].annotations), "appgw.ingress.kubernetes.io/use-private-ip")
    )
    error_message = "The public AGIC Ingress must preserve TLS redirect, main-session affinity, and public frontend selection."
  }
}

run "internal_application_gateway_omits_public_frontend" {
  command = plan

  variables {
    appgw_frontend_mode      = "internal"
    appgw_private_ip_address = "10.0.8.10"
  }

  assert {
    condition     = length(azurerm_public_ip.appgw) == 0
    error_message = "Internal mode must create no public IP resource."
  }

  assert {
    condition = (
      azurerm_application_gateway.n8n[0].frontend_ip_configuration[0].private_ip_address_allocation == "Static" &&
      azurerm_application_gateway.n8n[0].frontend_ip_configuration[0].subnet_id == var.appgw_subnet_id &&
      azurerm_application_gateway.n8n[0].frontend_ip_configuration[0].public_ip_address_id == null
    )
    error_message = "Internal mode must use one statically allocated private frontend in appgw_subnet_id."
  }

  assert {
    condition = (
      kubernetes_ingress_v1.n8n[0].metadata[0].annotations["appgw.ingress.kubernetes.io/use-private-ip"] == "true" &&
      one([for rule in azurerm_network_security_group.appgw[0].security_rule : rule.source_address_prefix if rule.name == "AllowN8nFrontend"]) == "VirtualNetwork"
    )
    error_message = "Internal mode must direct AGIC to the private frontend and allow routable VNet sources when no CIDR restriction is set."
  }

  assert {
    condition     = output.appgw_public_ip_address == null && output.appgw_fqdn == null
    error_message = "Public ingress outputs must be null in internal mode."
  }
}

run "disabled_ingress_creates_no_gateway_or_controller_resources" {
  command = plan

  variables {
    create_ingress = false
  }

  assert {
    condition = (
      length(azurerm_application_gateway.n8n) == 0 &&
      length(azurerm_public_ip.appgw) == 0 &&
      length(azurerm_network_security_group.appgw) == 0 &&
      length(azurerm_subnet_network_security_group_association.appgw) == 0 &&
      length(azurerm_web_application_firewall_policy.appgw) == 0 &&
      length(azurerm_user_assigned_identity.appgw_tls_cert) == 0 &&
      length(azurerm_user_assigned_identity.agic) == 0 &&
      length(azurerm_kubernetes_cluster.n8n[0].ingress_application_gateway) == 0 &&
      length(kubernetes_ingress_v1.n8n) == 0
    )
    error_message = "create_ingress = false must omit Application Gateway, public IP, NSG, identities, AGIC integration, and Ingress."
  }

  assert {
    condition = (
      output.app_gateway_id == null &&
      output.appgw_public_ip_address == null &&
      output.appgw_private_ip_address == null &&
      output.appgw_fqdn == null &&
      output.n8n_service_name == "n8n-main" &&
      output.n8n_webhook_service_name == "n8n-webhook-processor" &&
      output.n8n_service_port == 5678
    )
    error_message = "Disabled ingress must return null gateway outputs while preserving caller-owned routing service metadata."
  }
}

run "application_gateway_autoscaling_waf_and_annotations_render" {
  command = plan

  variables {
    appgw_autoscaling_enabled    = true
    appgw_autoscale_min_capacity = 3
    appgw_autoscale_max_capacity = 20
    appgw_waf_mode               = "Prevention"
    ingress_annotations = {
      "appgw.ingress.kubernetes.io/rewrite-rule-set" = "n8n-rewrites"
    }
  }

  assert {
    condition = (
      azurerm_application_gateway.n8n[0].autoscale_configuration[0].min_capacity == 3 &&
      azurerm_application_gateway.n8n[0].autoscale_configuration[0].max_capacity == 20
    )
    error_message = "Autoscaling mode must render the configured minimum and maximum capacity."
  }

  assert {
    condition     = azurerm_web_application_firewall_policy.appgw[0].policy_settings[0].mode == "Prevention"
    error_message = "The module-managed WAF policy must honor Prevention mode."
  }

  assert {
    condition     = kubernetes_ingress_v1.n8n[0].metadata[0].annotations["appgw.ingress.kubernetes.io/rewrite-rule-set"] == "n8n-rewrites"
    error_message = "Caller AGIC annotations must merge over module defaults."
  }

  # A caller rewrite rule set replaces the module's X-Forwarded-For rewrite.
  expect_failures = [check.ingress_annotations_override_module_controls]
}

run "caller_managed_waf_policy_is_attached_without_duplicate_policy" {
  command = plan

  variables {
    appgw_waf_policy_id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/applicationGatewayWebApplicationFirewallPolicies/shared-waf"
  }

  assert {
    condition = (
      length(azurerm_web_application_firewall_policy.appgw) == 0 &&
      azurerm_application_gateway.n8n[0].firewall_policy_id == var.appgw_waf_policy_id
    )
    error_message = "A caller-managed WAF policy ID must attach directly without creating a competing module policy."
  }
}

run "source_restricted_gateway_preserves_azure_control_traffic" {
  command = plan

  variables {
    appgw_allowed_inbound_cidrs = ["203.0.113.0/24", "198.51.100.7/32"]
  }

  assert {
    condition = (
      toset(one([for rule in azurerm_network_security_group.appgw[0].security_rule : rule.source_address_prefixes if rule.name == "AllowN8nFrontend"])) == toset(var.appgw_allowed_inbound_cidrs) &&
      one([for rule in azurerm_network_security_group.appgw[0].security_rule : rule.destination_port_ranges if rule.name == "AllowN8nFrontend"]) == toset(["80", "443"])
    )
    error_message = "Frontend NSG access must be limited to the configured IPv4 CIDRs on ports 80 and 443."
  }

  assert {
    condition = (
      one([for rule in azurerm_network_security_group.appgw[0].security_rule : rule.destination_port_range if rule.name == "AllowGatewayManager"]) == "65200-65535" &&
      one([for rule in azurerm_network_security_group.appgw[0].security_rule : rule.source_address_prefix if rule.name == "AllowGatewayManager"]) == "GatewayManager" &&
      one([for rule in azurerm_network_security_group.appgw[0].security_rule : rule.source_address_prefix if rule.name == "AllowAzureLoadBalancer"]) == "AzureLoadBalancer" &&
      one([for rule in azurerm_network_security_group.appgw[0].security_rule : rule.access if rule.name == "DenyOtherInbound"]) == "Deny"
    )
    error_message = "Source restrictions must preserve GatewayManager and AzureLoadBalancer traffic before denying all other inbound connections."
  }
}

run "every_ingress_host_routes_all_webhook_prefixes_before_main" {
  command = plan

  variables {
    n8n_additional_domains = ["AUTOMATION.EXAMPLE.COM", "hooks.example.net"]
  }

  assert {
    condition     = tolist(local.n8n_ingress_domains) == tolist(["n8n.example.com", "automation.example.com", "hooks.example.net"])
    error_message = "Ingress domains must keep the canonical host first and normalize additional domains to lowercase."
  }

  assert {
    condition = alltrue([
      for rule in kubernetes_ingress_v1.n8n[0].spec[0].rule :
      [for path in rule.http[0].path : path.path] == concat(local.n8n_test_webhook_path_prefixes, local.n8n_webhook_path_prefixes, ["/"])
    ])
    error_message = "Every host must declare the three test-mode prefixes, then every webhook path, then the main-service catch-all."
  }

  assert {
    condition = alltrue(flatten([
      for rule in kubernetes_ingress_v1.n8n[0].spec[0].rule : [
        for path in slice(rule.http[0].path, 0, length(local.n8n_test_webhook_path_prefixes)) :
        path.backend[0].service[0].name == "n8n-main" && path.backend[0].service[0].port[0].number == 5678
      ]
    ]))
    error_message = "Every test-mode prefix on every host must target the main Service on port 5678 ahead of the production webhook prefixes."
  }

  assert {
    condition = alltrue(flatten([
      for rule in kubernetes_ingress_v1.n8n[0].spec[0].rule : [
        for path in slice(rule.http[0].path, length(local.n8n_test_webhook_path_prefixes), length(local.n8n_test_webhook_path_prefixes) + length(local.n8n_webhook_path_prefixes)) :
        path.backend[0].service[0].name == "n8n-webhook-processor" && path.backend[0].service[0].port[0].number == 5678
      ]
    ]))
    error_message = "Every webhook prefix on every host must target the webhook-processor Service on port 5678."
  }

  assert {
    condition = alltrue([
      for rule in kubernetes_ingress_v1.n8n[0].spec[0].rule :
      rule.http[0].path[length(local.n8n_test_webhook_path_prefixes) + length(local.n8n_webhook_path_prefixes)].backend[0].service[0].name == "n8n-main"
    ])
    error_message = "The final catch-all path on every host must target the main Service."
  }
}

run "warns_when_ingress_annotations_override_module_controls" {
  command = plan

  variables {
    ingress_annotations = {
      "appgw.ingress.kubernetes.io/request-timeout" = "60"
    }
  }

  expect_failures = [check.ingress_annotations_override_module_controls]
}

# Application Gateway v2 rejects a dynamic private frontend (observed live:
# ApplicationGatewayFrontendIpPrivateIpAddressInvalidAllocationType), so the
# internal frontend must carry a static address.
run "internal_frontend_uses_the_static_private_address" {
  command = plan

  variables {
    appgw_frontend_mode      = "internal"
    appgw_private_ip_address = "10.0.8.10"
  }

  assert {
    condition = (
      azurerm_application_gateway.n8n[0].frontend_ip_configuration[0].private_ip_address_allocation == "Static" &&
      azurerm_application_gateway.n8n[0].frontend_ip_configuration[0].private_ip_address == "10.0.8.10"
    )
    error_message = "The internal frontend must be Static at appgw_private_ip_address, never Dynamic."
  }

  assert {
    condition     = length(azurerm_public_ip.appgw) == 0
    error_message = "An internal frontend must not create a public IP."
  }
}

run "internal_frontend_requires_a_private_address" {
  command = plan

  variables {
    appgw_frontend_mode = "internal"
  }

  expect_failures = [var.appgw_private_ip_address]
}

run "rejects_a_malformed_private_address" {
  command = plan

  variables {
    appgw_frontend_mode      = "internal"
    appgw_private_ip_address = "10.0.8.256"
  }

  expect_failures = [var.appgw_private_ip_address]
}

run "warns_when_a_private_address_is_set_on_a_public_frontend" {
  command = plan

  variables {
    appgw_private_ip_address = "10.0.8.10"
  }

  expect_failures = [check.appgw_private_ip_requires_internal_frontend]
}

run "warns_when_ingress_tuning_is_inert" {
  command = plan

  variables {
    create_ingress           = false
    appgw_frontend_mode      = "internal"
    appgw_private_ip_address = "10.0.8.10"
  }

  expect_failures = [
    check.ingress_tuning_requires_module_managed_ingress,
    check.appgw_private_ip_requires_internal_frontend,
  ]
}

# Frontend settings are inert without the module-managed gateway, so the
# private address is required only when create_ingress is true: internal mode
# with no address must plan with just the inert-tuning warning.
run "disabled_ingress_does_not_require_a_private_address" {
  command = plan

  variables {
    create_ingress      = false
    appgw_frontend_mode = "internal"
  }

  expect_failures = [check.ingress_tuning_requires_module_managed_ingress]

  assert {
    condition     = length(azurerm_application_gateway.n8n) == 0 && output.appgw_private_ip_address == null
    error_message = "create_ingress = false must create no gateway and expose no private frontend address."
  }
}

run "rejects_invalid_application_gateway_inputs" {
  command = plan

  variables {
    appgw_frontend_mode          = "private"
    appgw_sku_name               = "Basic"
    appgw_capacity               = 0
    appgw_autoscale_min_capacity = 20
    appgw_autoscale_max_capacity = 10
    appgw_ssl_policy             = "latest"
    appgw_waf_mode               = "Block"
    appgw_allowed_inbound_cidrs  = ["2001:db8::/64"]
    ingress_annotations          = { "" = "" }
    n8n_additional_domains       = ["duplicate.example.com", "DUPLICATE.EXAMPLE.COM"]
  }

  expect_failures = [
    var.appgw_frontend_mode,
    var.appgw_sku_name,
    var.appgw_capacity,
    var.appgw_autoscale_min_capacity,
    var.appgw_ssl_policy,
    var.appgw_waf_mode,
    var.appgw_allowed_inbound_cidrs,
    var.ingress_annotations,
    var.n8n_additional_domains,
  ]
}

run "rejects_malformed_application_gateway_waf_policy_id" {
  command = plan

  variables {
    appgw_waf_policy_id = "not-a-policy-id"
  }

  expect_failures = [var.appgw_waf_policy_id]
}

# ── Section 12: DNS and certificate integration ─────────────────────────────

run "public_azure_dns_routes_every_normalized_domain" {
  command = plan

  variables {
    create_public_dns_record = true
    public_dns_zone_id       = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-dns-rg/providers/Microsoft.Network/dnsZones/example.com"
    n8n_additional_domains   = ["AUTOMATION.EXAMPLE.COM", "hooks.example.com"]
  }

  override_resource {
    target          = azurerm_public_ip.appgw[0]
    override_during = plan
    values = {
      ip_address = "203.0.113.10"
    }
  }

  assert {
    condition = (
      local.public_dns_records_managed &&
      !local.private_dns_records_managed &&
      toset(keys(azurerm_dns_a_record.n8n)) == toset(["n8n.example.com", "automation.example.com", "hooks.example.com"])
    )
    error_message = "The public Azure DNS path must create one record for every normalized managed-ingress host."
  }

  assert {
    condition = alltrue([
      for domain, record in azurerm_dns_a_record.n8n :
      record.zone_name == "example.com" &&
      record.resource_group_name == "n8ntest-dns-rg" &&
      record.name == trimsuffix(domain, ".example.com") &&
      record.records == toset(["203.0.113.10"])
    ])
    error_message = "Every public DNS record must use the caller-owned zone and target the managed Application Gateway public IP."
  }
}

run "private_azure_dns_routes_internal_frontend" {
  command = plan

  variables {
    appgw_frontend_mode       = "internal"
    appgw_private_ip_address  = "10.0.4.10"
    create_private_dns_record = true
    private_dns_zone_id       = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-dns-rg/providers/Microsoft.Network/privateDnsZones/internal.example.com"
    n8n_domain                = "n8n.internal.example.com"
    n8n_additional_domains    = ["hooks.internal.example.com"]
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.n8n[0]
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/applicationGateways/n8ntest-appgw"
      frontend_ip_configuration = {
        private_ip_address = "10.0.4.10"
      }
    }
  }

  assert {
    condition = (
      local.private_dns_records_managed &&
      !local.public_dns_records_managed &&
      toset(keys(azurerm_private_dns_a_record.n8n)) == toset(["n8n.internal.example.com", "hooks.internal.example.com"])
    )
    error_message = "The private Azure DNS path must create one record for every internal managed-ingress host."
  }

  assert {
    condition = alltrue([
      for domain, record in azurerm_private_dns_a_record.n8n :
      record.private_dns_zone_id == var.private_dns_zone_id &&
      record.name == trimsuffix(domain, ".internal.example.com") &&
      record.records == toset(["10.0.4.10"])
    ])
    error_message = "Every private DNS record must use the caller-owned private zone and target the internal Application Gateway frontend."
  }
}

# azurerm 5.x addresses private DNS records by zone ID and replaces them when
# that string changes. Records created by azurerm 4.x carry a lowercased zone
# name in their ID, so the module must send the same lowercased form even
# when the caller's zone ID uses other casing.
run "private_dns_record_zone_id_uses_lowercased_zone_name" {
  command = plan

  variables {
    appgw_frontend_mode       = "internal"
    appgw_private_ip_address  = "10.0.4.10"
    create_private_dns_record = true
    private_dns_zone_id       = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/N8NTest-DNS-RG/providers/Microsoft.Network/privateDnsZones/Internal.Example.com"
    n8n_domain                = "n8n.internal.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.n8n[0]
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/applicationGateways/n8ntest-appgw"
      frontend_ip_configuration = {
        private_ip_address = "10.0.4.10"
      }
    }
  }

  assert {
    condition     = azurerm_private_dns_a_record.n8n["n8n.internal.example.com"].private_dns_zone_id == "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/N8NTest-DNS-RG/providers/Microsoft.Network/privateDnsZones/internal.example.com"
    error_message = "The private DNS record must keep the caller's resource group segment and lowercase only the zone name, matching the zone ID azurerm 5.x derives from records created by 4.x."
  }

  assert {
    condition     = azurerm_private_dns_a_record.n8n["n8n.internal.example.com"].name == "n8n"
    error_message = "The record name must be relative to the lowercased zone name."
  }
}

# azurerm 4.x built every private DNS record ID from the provider's
# subscription ID (Account.SubscriptionId), never from the zone ID, and
# 5.x rebuilds private_dns_zone_id verbatim from that record ID on refresh. A
# zone ID whose subscription differs from the provider's only in letter case
# must therefore send the provider's string, or every record is replaced.
run "private_dns_record_zone_id_uses_the_provider_subscription_casing" {
  command = plan

  variables {
    appgw_frontend_mode       = "internal"
    appgw_private_ip_address  = "10.0.4.10"
    create_private_dns_record = true
    private_dns_zone_id       = "/subscriptions/AAAAAAAA-1111-1111-1111-111111111111/resourceGroups/n8ntest-dns-rg/providers/Microsoft.Network/privateDnsZones/internal.example.com"
    n8n_domain                = "n8n.internal.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id = "/subscriptions/aaaaaaaa-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.n8n[0]
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/applicationGateways/n8ntest-appgw"
      frontend_ip_configuration = {
        private_ip_address = "10.0.4.10"
      }
    }
  }

  assert {
    condition     = azurerm_private_dns_a_record.n8n["n8n.internal.example.com"].private_dns_zone_id == "/subscriptions/aaaaaaaa-1111-1111-1111-111111111111/resourceGroups/n8ntest-dns-rg/providers/Microsoft.Network/privateDnsZones/internal.example.com"
    error_message = "When the zone ID's subscription matches the provider's ignoring case, the record must use the provider's subscription string, which is what azurerm 4.x wrote into the record ID."
  }
}

# A zone in another subscription is addressed through that subscription:
# azurerm 5.x supports it, and no 4.x record can exist there (4.x always
# wrote into the provider's subscription).
run "private_dns_record_zone_id_keeps_a_different_subscription" {
  command = plan

  variables {
    appgw_frontend_mode       = "internal"
    appgw_private_ip_address  = "10.0.4.10"
    create_private_dns_record = true
    private_dns_zone_id       = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/internal.example.com"
    n8n_domain                = "n8n.internal.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.n8n[0]
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/applicationGateways/n8ntest-appgw"
      frontend_ip_configuration = {
        private_ip_address = "10.0.4.10"
      }
    }
  }

  assert {
    condition     = azurerm_private_dns_a_record.n8n["n8n.internal.example.com"].private_dns_zone_id == "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/connectivity-rg/providers/Microsoft.Network/privateDnsZones/internal.example.com"
    error_message = "A private DNS zone in a different subscription must keep that subscription in the record's zone ID."
  }
}

run "application_gateway_certificate_role_uses_minimum_scope" {
  command = plan

  variables {
    app_gateway_keyvault_id                      = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-shared-rg/providers/Microsoft.KeyVault/vaults/n8ntest-shared-kv"
    app_gateway_keyvault_role_assignment_enabled = true
  }

  override_resource {
    target          = azurerm_user_assigned_identity.appgw_tls_cert[0]
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-appgw-tls"
      client_id    = "55555555-5555-5555-5555-555555555555"
      principal_id = "66666666-6666-6666-6666-666666666666"
    }
  }

  assert {
    condition = (
      length(azurerm_role_assignment.appgw_kv_secrets_user) == 1 &&
      azurerm_role_assignment.appgw_kv_secrets_user[0].scope == var.app_gateway_keyvault_id &&
      azurerm_role_assignment.appgw_kv_secrets_user[0].role_definition_name == "Key Vault Secrets User" &&
      azurerm_role_assignment.appgw_kv_secrets_user[0].principal_id == "66666666-6666-6666-6666-666666666666"
    )
    error_message = "The App Gateway TLS identity must receive only Key Vault Secrets User at the supplied vault scope."
  }

  assert {
    condition = (
      length(time_sleep.appgw_kv_secrets_user_rbac_propagation) == 1 &&
      time_sleep.appgw_kv_secrets_user_rbac_propagation[0].create_duration == "120s" &&
      one([for cert in azurerm_application_gateway.n8n[0].ssl_certificate : cert.key_vault_secret_id if cert.name == "appgw-ssl-cert"]) == var.app_gateway_tls_cert_secret_id
    )
    error_message = "The gateway must preserve the caller-supplied certificate Secret URI and the Key Vault RBAC propagation gate."
  }
}

run "caller_owned_ingress_omits_dns_and_certificate_roles" {
  command = plan

  variables {
    create_ingress                               = false
    create_public_dns_record                     = true
    public_dns_zone_id                           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-dns-rg/providers/Microsoft.Network/dnsZones/example.com"
    app_gateway_keyvault_id                      = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-shared-rg/providers/Microsoft.KeyVault/vaults/n8ntest-shared-kv"
    app_gateway_keyvault_role_assignment_enabled = true
  }

  expect_failures = [
    check.dns_requires_module_managed_ingress,
    check.keyvault_role_assignment_requires_module_managed_ingress,
  ]

  assert {
    condition = (
      length(azurerm_dns_a_record.n8n) == 0 &&
      length(azurerm_private_dns_a_record.n8n) == 0 &&
      length(azurerm_role_assignment.appgw_kv_secrets_user) == 0 &&
      length(time_sleep.appgw_kv_secrets_user_rbac_propagation) == 0
    )
    error_message = "Caller-owned ingress must create no application DNS records or module-gateway certificate role assignments."
  }
}

run "rejects_dns_zone_and_frontend_mismatches" {
  command = plan

  variables {
    appgw_frontend_mode      = "internal"
    appgw_private_ip_address = "10.0.8.10"
    create_public_dns_record = true
    public_dns_zone_id       = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-dns-rg/providers/Microsoft.Network/dnsZones/example.com"
  }

  expect_failures = [var.public_dns_zone_id]
}

run "rejects_both_public_and_private_dns_zones" {
  command = plan

  variables {
    create_public_dns_record  = true
    create_private_dns_record = true
    public_dns_zone_id        = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-dns-rg/providers/Microsoft.Network/dnsZones/example.com"
    private_dns_zone_id       = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-dns-rg/providers/Microsoft.Network/privateDnsZones/example.com"
  }

  expect_failures = [
    var.create_public_dns_record,
    var.private_dns_zone_id,
  ]
}

run "rejects_domain_outside_selected_dns_zone" {
  command = plan

  variables {
    create_public_dns_record = true
    public_dns_zone_id       = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-dns-rg/providers/Microsoft.Network/dnsZones/example.com"
    n8n_additional_domains   = ["hooks.other.example.net"]
  }

  expect_failures = [var.public_dns_zone_id]
}

run "rejects_public_dns_toggle_without_zone_id" {
  command = plan

  variables {
    create_public_dns_record = true
  }

  expect_failures = [var.public_dns_zone_id]
}

run "rejects_public_dns_zone_id_without_toggle" {
  command = plan

  variables {
    public_dns_zone_id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-dns-rg/providers/Microsoft.Network/dnsZones/example.com"
  }

  expect_failures = [var.public_dns_zone_id]
}

run "rejects_malformed_public_dns_zone_id" {
  command = plan

  variables {
    create_public_dns_record = true
    public_dns_zone_id       = "not-a-public-zone-id"
  }

  expect_failures = [var.public_dns_zone_id]
}

run "rejects_malformed_private_dns_zone_id" {
  command = plan

  variables {
    appgw_frontend_mode       = "internal"
    appgw_private_ip_address  = "10.0.8.10"
    create_private_dns_record = true
    private_dns_zone_id       = "not-a-private-zone-id"
  }

  expect_failures = [var.private_dns_zone_id]
}

run "rejects_malformed_canonical_host" {
  command = plan

  variables {
    n8n_domain = "bad..example.com"
  }

  expect_failures = [var.n8n_domain]
}

run "rejects_malformed_additional_host" {
  command = plan

  variables {
    n8n_additional_domains = ["-hooks.example.com"]
  }

  expect_failures = [var.n8n_additional_domains]
}

# ── Section 1 (add-customer-managed-modularity): ownership contracts ───────
# Every new create_*/install_* switch defaults to module ownership, every
# existing-resource reference is required only when its switch is false,
# every credential source pair is mutually exclusive, and every ignored
# reference on the module-managed path warns without failing the plan.

run "customer_managed_ownership_switches_default_to_module_managed" {
  command = plan

  assert {
    condition     = var.create_aks == true
    error_message = "create_aks must default to true."
  }

  assert {
    condition     = var.create_blob_storage == true
    error_message = "create_blob_storage must default to true."
  }

  assert {
    condition     = var.create_namespace == true
    error_message = "create_namespace must default to true."
  }

  assert {
    condition     = var.create_postgres_private_dns_zone == true
    error_message = "create_postgres_private_dns_zone must default to true."
  }

  assert {
    condition     = var.create_redis_private_dns_zone == true
    error_message = "create_redis_private_dns_zone must default to true."
  }

  assert {
    condition     = var.create_blob_private_dns_zone == true
    error_message = "create_blob_private_dns_zone must default to true."
  }

  assert {
    condition     = var.install_keda == true
    error_message = "install_keda must default to true."
  }

  assert {
    condition     = var.n8n_webhook_hpa_enabled == true
    error_message = "n8n_webhook_hpa_enabled must default to true."
  }

  assert {
    condition     = var.n8n_namespace == "n8n"
    error_message = "n8n_namespace must default to 'n8n'."
  }

  assert {
    condition     = var.keda_namespace == "keda"
    error_message = "keda_namespace must default to 'keda'."
  }

  assert {
    condition     = var.keda_chart_repository == "https://kedacore.github.io/charts"
    error_message = "keda_chart_repository must default to the public kedacore charts repository."
  }

  assert {
    condition     = var.n8n_chart_repository == "oci://ghcr.io/n8n-io/n8n-helm-chart"
    error_message = "n8n_chart_repository must default to the public upstream n8n Helm chart repository."
  }

  assert {
    condition     = local.effective_aks_cluster_name == azurerm_kubernetes_cluster.n8n[0].name
    error_message = "local.effective_aks_cluster_name must resolve to the module-managed cluster name by default."
  }

  assert {
    condition     = local.effective_blob_container_name == azurerm_storage_container.n8n[0].name
    error_message = "local.effective_blob_container_name must resolve to the module-managed container name by default."
  }

  assert {
    condition     = local.n8n_license_key_uses_secret_ref == false
    error_message = "local.n8n_license_key_uses_secret_ref must be false when n8n_license_key_secret_ref is not set."
  }

  assert {
    condition     = local.n8n_encryption_key_uses_secret_ref == false
    error_message = "local.n8n_encryption_key_uses_secret_ref must be false when n8n_encryption_key_secret_ref is not set."
  }
}

run "rejects_malformed_n8n_namespace" {
  command = plan

  variables {
    n8n_namespace = "Not_Valid"
  }

  expect_failures = [var.n8n_namespace]
}

run "rejects_malformed_keda_namespace" {
  command = plan

  variables {
    keda_namespace = "Not_Valid"
  }

  expect_failures = [var.keda_namespace]
}

run "rejects_malformed_keda_chart_repository" {
  command = plan

  variables {
    keda_chart_repository = "not-a-url"
  }

  expect_failures = [var.keda_chart_repository]
}

run "rejects_malformed_n8n_chart_repository" {
  command = plan

  variables {
    n8n_image_tag        = "3.4.1"
    n8n_chart_repository = "not-a-url"
  }

  expect_failures = [var.n8n_chart_repository]
}

# Credentials in the URL would land in plans and state.
run "rejects_n8n_chart_repository_with_embedded_credentials" {
  command = plan

  variables {
    n8n_image_tag        = "3.4.1"
    n8n_chart_repository = "oci://user:token@mirror.example.com/n8n-helm-chart"
  }

  expect_failures = [var.n8n_chart_repository]
}

run "rejects_n8n_chart_repository_without_a_host" {
  command = plan

  variables {
    n8n_image_tag        = "3.4.1"
    n8n_chart_repository = "https:///charts"
  }

  expect_failures = [var.n8n_chart_repository]
}

run "rejects_n8n_chart_repository_with_a_hyphen_only_host" {
  command = plan

  variables {
    n8n_image_tag        = "3.4.1"
    n8n_chart_repository = "oci://-"
  }

  expect_failures = [var.n8n_chart_repository]
}

run "rejects_n8n_chart_repository_with_an_empty_host_label" {
  command = plan

  variables {
    n8n_image_tag        = "3.4.1"
    n8n_chart_repository = "oci://foo..bar/n8n-helm-chart"
  }

  expect_failures = [var.n8n_chart_repository]
}

run "accepts_n8n_chart_repository_with_a_dns_host_and_port" {
  command = plan

  variables {
    n8n_image_tag        = "3.4.1"
    n8n_chart_repository = "oci://registry-1.internal.example.com:5000/n8n-helm-chart"
  }

  assert {
    condition     = helm_release.n8n[0].repository == "oci://registry-1.internal.example.com:5000/n8n-helm-chart"
    error_message = "A hyphenated multi-label host with a port is a valid mirror URL."
  }
}

run "accepts_n8n_chart_repository_with_a_port_or_ipv6_host" {
  command = plan

  variables {
    n8n_image_tag        = "3.4.1"
    n8n_chart_repository = "oci://[2001:db8::1]:5000/n8n-helm-chart"
  }

  assert {
    condition     = helm_release.n8n[0].repository == "oci://[2001:db8::1]:5000/n8n-helm-chart" && !local.n8n_chart_is_upstream
    error_message = "A bracketed IPv6 host with a port is a valid mirror URL and must count as a custom repository."
  }
}

# ── Existing AKS contract ───────────────────────────────────────────────────

run "rejects_existing_aks_missing_cluster_name" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
  }

  expect_failures = [var.existing_aks_cluster_name]
}

run "rejects_existing_aks_missing_resource_group_name" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_cluster_prerequisites_confirmed = true
  }

  expect_failures = [var.existing_aks_resource_group_name]
}

run "rejects_existing_aks_unconfirmed_prerequisites" {
  command = plan

  variables {
    create_aks                       = false
    create_ingress                   = false
    existing_aks_cluster_name        = "shared-aks"
    existing_aks_resource_group_name = "shared-aks-rg"
  }

  expect_failures = [var.existing_aks_cluster_prerequisites_confirmed]
}

run "warns_when_existing_aks_reference_is_ignored" {
  command = plan

  variables {
    existing_aks_cluster_name = "shared-aks"
  }

  expect_failures = [check.existing_aks_reference_ignored_when_module_managed]
}

run "existing_aks_plan_creates_no_managed_resources" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n) == 0
    error_message = "No azurerm_kubernetes_cluster.n8n instance must be created when create_aks = false."
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster_node_pool.n8n_user) == 0
    error_message = "No azurerm_kubernetes_cluster_node_pool.n8n_user instance must be created when create_aks = false."
  }

  assert {
    condition     = length(time_sleep.aks_api_warmup) == 0
    error_message = "No time_sleep.aks_api_warmup instance must be created when create_aks = false; the existing cluster's API is assumed already warm."
  }

  assert {
    condition     = length(data.azurerm_kubernetes_cluster.existing) == 1
    error_message = "data.azurerm_kubernetes_cluster.existing must be read exactly once when create_aks = false."
  }

  assert {
    condition     = local.effective_aks_cluster_name == var.existing_aks_cluster_name
    error_message = "local.effective_aks_cluster_name must resolve to the supplied existing_aks_cluster_name when create_aks = false."
  }

  assert {
    condition     = local.effective_aks_resource_group_name == var.existing_aks_resource_group_name
    error_message = "local.effective_aks_resource_group_name must resolve to the supplied existing_aks_resource_group_name when create_aks = false."
  }

  assert {
    condition     = local.effective_aks_oidc_issuer_url == data.azurerm_kubernetes_cluster.existing[0].oidc_issuer_url
    error_message = "local.effective_aks_oidc_issuer_url must resolve to the existing cluster data source's oidc_issuer_url when create_aks = false."
  }

  assert {
    condition     = azurerm_federated_identity_credential.n8n_workload.issuer == local.effective_aks_oidc_issuer_url
    error_message = "The n8n workload federated identity credential must use the effective AKS OIDC issuer URL regardless of create_aks."
  }

  assert {
    condition     = local.n8n_capacity_model_readable == false
    error_message = "The advisory AKS capacity model must stay silent (unreadable) when create_aks = false; the existing cluster's capacity is caller-owned."
  }
}

run "rejects_managed_ingress_on_existing_aks" {
  command = plan

  variables {
    create_aks                                   = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
  }

  expect_failures = [var.create_ingress]
}

run "warns_when_aks_tuning_is_inert_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_node_vm_size                             = "Standard_D8s_v4"
  }

  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

run "accepts_aks_local_account_disabled_without_entra_rbac_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_local_account_disabled                   = true
  }

  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

run "warns_when_aks_node_os_disk_size_gb_is_inert_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_node_os_disk_size_gb                     = 256
  }

  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

run "warns_when_aks_system_pool_critical_addons_only_is_inert_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_system_pool_critical_addons_only         = true
  }

  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

run "warns_when_aks_system_node_overrides_are_inert_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_system_node_vm_size                      = "Standard_D8s_v4"
    aks_system_node_count_min                    = 1
    aks_system_node_count_max                    = 3
  }

  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

run "warns_when_aks_sku_tier_is_inert_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_sku_tier                                 = "Standard"
  }

  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

# The CHANGELOG upgrade note for the 1.36 default: a create_aks = false caller
# still passing the previous default explicitly gets the non-failing warning.
run "warns_when_aks_kubernetes_version_is_inert_on_existing_cluster" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    aks_kubernetes_version                       = "1.35"
  }

  expect_failures = [check.aks_tuning_requires_module_managed_aks]
}

run "aks_tuning_check_stays_silent_on_default_external_path" {
  command = plan

  variables {
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "shared-aks"
    existing_aks_resource_group_name             = "shared-aks-rg"
    existing_aks_cluster_prerequisites_confirmed = true
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n) == 0
    error_message = "No managed AKS cluster resource must be created when create_aks = false."
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster_node_pool.n8n_user) == 0
    error_message = "No managed AKS user node pool resource must be created when create_aks = false."
  }
}

# ── Customer-managed Blob contract ──────────────────────────────────────────

run "rejects_existing_blob_missing_account_name" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_container_name          = "n8n-data"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/shared-rg/providers/Microsoft.Storage/storageAccounts/sharedn8nfiles/blobServices/default/containers/n8n-data"
    existing_blob_endpoint                = "https://sharedn8nfiles.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
  }

  expect_failures = [var.existing_blob_storage_account_name]
}

run "rejects_existing_blob_missing_container_name" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "sharedn8nfiles"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/shared-rg/providers/Microsoft.Storage/storageAccounts/sharedn8nfiles/blobServices/default/containers/n8n-data"
    existing_blob_endpoint                = "https://sharedn8nfiles.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
  }

  expect_failures = [var.existing_blob_container_name]
}

run "rejects_existing_blob_missing_container_id" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "sharedn8nfiles"
    existing_blob_container_name          = "n8n-data"
    existing_blob_endpoint                = "https://sharedn8nfiles.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
  }

  expect_failures = [var.existing_blob_container_id]
}

run "rejects_malformed_existing_blob_container_id" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "sharedn8nfiles"
    existing_blob_container_name          = "n8n-data"
    existing_blob_container_id            = "not-a-container-id"
    existing_blob_endpoint                = "https://sharedn8nfiles.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
  }

  expect_failures = [var.existing_blob_container_id]
}

run "rejects_existing_blob_container_id_for_different_account" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "sharedn8nfiles"
    existing_blob_container_name          = "n8n-data"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/shared-rg/providers/Microsoft.Storage/storageAccounts/othern8nfiles/blobServices/default/containers/n8n-data"
    existing_blob_endpoint                = "https://sharedn8nfiles.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
  }

  expect_failures = [var.existing_blob_container_id]
}

run "rejects_existing_blob_container_id_for_different_container" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "sharedn8nfiles"
    existing_blob_container_name          = "n8n-data"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/shared-rg/providers/Microsoft.Storage/storageAccounts/sharedn8nfiles/blobServices/default/containers/other-data"
    existing_blob_endpoint                = "https://sharedn8nfiles.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
  }

  expect_failures = [var.existing_blob_container_id]
}

run "rejects_existing_blob_missing_endpoint" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "sharedn8nfiles"
    existing_blob_container_name          = "n8n-data"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/shared-rg/providers/Microsoft.Storage/storageAccounts/sharedn8nfiles/blobServices/default/containers/n8n-data"
    existing_blob_prerequisites_confirmed = true
  }

  expect_failures = [var.existing_blob_endpoint]
}

run "rejects_existing_blob_unconfirmed_prerequisites" {
  command = plan

  variables {
    create_blob_storage                = false
    existing_blob_storage_account_name = "sharedn8nfiles"
    existing_blob_container_name       = "n8n-data"
    existing_blob_container_id         = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/shared-rg/providers/Microsoft.Storage/storageAccounts/sharedn8nfiles/blobServices/default/containers/n8n-data"
    existing_blob_endpoint             = "https://sharedn8nfiles.blob.core.windows.net/"
  }

  expect_failures = [var.existing_blob_prerequisites_confirmed]
}

run "warns_when_existing_blob_reference_is_ignored" {
  command = plan

  variables {
    existing_blob_storage_account_name = "sharedn8nfiles"
  }

  expect_failures = [check.existing_blob_reference_ignored_when_module_managed]
}

run "accepts_full_customer_managed_blob_contract" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "sharedn8nfiles"
    existing_blob_container_name          = "n8n-data"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/shared-rg/providers/Microsoft.Storage/storageAccounts/sharedn8nfiles/blobServices/default/containers/n8n-data"
    existing_blob_endpoint                = "https://sharedn8nfiles.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
  }

  assert {
    condition     = local.effective_blob_storage_account_name == "sharedn8nfiles"
    error_message = "local.effective_blob_storage_account_name must use the caller-supplied account name when create_blob_storage is false."
  }

  assert {
    condition     = local.effective_blob_container_id == var.existing_blob_container_id
    error_message = "local.effective_blob_container_id must use the caller-supplied container ID when create_blob_storage is false."
  }
}

run "existing_blob_plan_creates_no_managed_resources" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "sharedn8nfiles"
    existing_blob_container_name          = "n8n-data"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/shared-rg/providers/Microsoft.Storage/storageAccounts/sharedn8nfiles/blobServices/default/containers/n8n-data"
    existing_blob_endpoint                = "https://sharedn8nfiles.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
  }

  assert {
    condition     = length(azurerm_storage_account.n8n) == 0
    error_message = "No azurerm_storage_account.n8n instance must be created when create_blob_storage = false."
  }

  assert {
    condition     = length(azurerm_storage_container.n8n) == 0
    error_message = "No azurerm_storage_container.n8n instance must be created when create_blob_storage = false."
  }

  assert {
    condition     = length(azurerm_private_dns_zone.blob) == 0
    error_message = "No azurerm_private_dns_zone.blob instance must be created when create_blob_storage = false."
  }

  assert {
    condition     = length(azurerm_private_dns_zone_virtual_network_link.blob) == 0
    error_message = "No azurerm_private_dns_zone_virtual_network_link.blob instance must be created when create_blob_storage = false."
  }

  assert {
    condition     = length(azurerm_private_endpoint.blob) == 0
    error_message = "No azurerm_private_endpoint.blob instance must be created when create_blob_storage = false."
  }

  assert {
    condition     = length(azurerm_storage_management_policy.n8n_binary) == 0
    error_message = "No azurerm_storage_management_policy.n8n_binary instance must be created when create_blob_storage = false."
  }

  assert {
    condition     = length(azurerm_role_assignment.n8n_blob_data_contributor) == 1
    error_message = "The n8n workload identity's role assignment must still be created, scoped to the supplied existing_blob_container_id, because automatic authentication is selected by default."
  }

  assert {
    condition     = azurerm_role_assignment.n8n_blob_data_contributor[0].scope == var.existing_blob_container_id
    error_message = "The Blob data role assignment must be scoped to local.effective_blob_container_id, not a module-managed container, on the customer-managed path."
  }

  assert {
    condition     = nonsensitive(local.azure_blob_connection).account_name == var.existing_blob_storage_account_name
    error_message = "local.azure_blob_connection must render the supplied existing_blob_storage_account_name into every n8n pod environment."
  }

  assert {
    condition     = nonsensitive(local.azure_blob_connection).endpoint == var.existing_blob_endpoint
    error_message = "local.azure_blob_connection must render the supplied existing_blob_endpoint into every n8n pod environment."
  }

  assert {
    condition = (
      length(local.azure_blob_endpoint_env) == 1 &&
      nonsensitive(local.azure_blob_endpoint_env[0].name) == "N8N_EXTERNAL_STORAGE_AZURE_ENDPOINT" &&
      nonsensitive(local.azure_blob_endpoint_env[0].value) == var.existing_blob_endpoint
    )
    error_message = "The n8n Helm environment must render existing_blob_endpoint as N8N_EXTERNAL_STORAGE_AZURE_ENDPOINT on the customer-managed Blob path."
  }
}

run "existing_blob_with_compatibility_credential_omits_role_assignment" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "sharedn8nfiles"
    existing_blob_container_name          = "n8n-data"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/shared-rg/providers/Microsoft.Storage/storageAccounts/sharedn8nfiles/blobServices/default/containers/n8n-data"
    existing_blob_endpoint                = "https://sharedn8nfiles.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
    azure_blob_account_key                = "synthetic-storage-account-key"
  }

  assert {
    condition     = length(azurerm_role_assignment.n8n_blob_data_contributor) == 0
    error_message = "The n8n workload identity's role assignment must be omitted when a compatibility credential is supplied, because n8n does not use workload identity for Blob access in that mode."
  }
}

run "warns_when_blob_tuning_is_inert_on_existing_storage" {
  command = plan

  variables {
    create_blob_storage                   = false
    existing_blob_storage_account_name    = "sharedn8nfiles"
    existing_blob_container_name          = "n8n-data"
    existing_blob_container_id            = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/shared-rg/providers/Microsoft.Storage/storageAccounts/sharedn8nfiles/blobServices/default/containers/n8n-data"
    existing_blob_endpoint                = "https://sharedn8nfiles.blob.core.windows.net/"
    existing_blob_prerequisites_confirmed = true
    storage_account_replication_type      = "ZRS"
  }

  expect_failures = [check.blob_tuning_requires_module_managed_blob_storage]
}

run "module_managed_blob_storage_is_unchanged_by_default" {
  command = plan

  assert {
    condition     = length(azurerm_storage_account.n8n) == 1
    error_message = "Exactly one azurerm_storage_account.n8n instance must be created by default (create_blob_storage = true)."
  }

  assert {
    condition     = length(azurerm_storage_container.n8n) == 1
    error_message = "Exactly one azurerm_storage_container.n8n instance must be created by default."
  }

  assert {
    condition     = length(azurerm_role_assignment.n8n_blob_data_contributor) == 1
    error_message = "The n8n workload identity's role assignment must still be created by default."
  }

  assert {
    condition     = local.effective_blob_container_name == azurerm_storage_container.n8n[0].name
    error_message = "local.effective_blob_container_name must resolve to the module-managed container's name by default."
  }
}

# ── KEDA installation contract ──────────────────────────────────────────────

run "rejects_install_keda_false_unconfirmed_prerequisites" {
  command = plan

  variables {
    install_keda = false
  }

  expect_failures = [var.existing_keda_prerequisites_confirmed]
}

run "warns_when_existing_keda_prerequisites_are_ignored" {
  command = plan

  variables {
    existing_keda_prerequisites_confirmed = true
  }

  expect_failures = [check.existing_keda_prerequisites_ignored_when_module_managed]
}

run "accepts_install_keda_false_with_confirmed_prerequisites" {
  command = plan

  variables {
    install_keda                          = false
    existing_keda_prerequisites_confirmed = true
  }

  assert {
    condition     = var.install_keda == false
    error_message = "install_keda must be settable to false when prerequisites are confirmed."
  }

  assert {
    condition     = module.controllers.keda_installed == false && module.controllers.keda_release_name == null
    error_message = "modules/controllers must create no KEDA release when install_keda = false, and its release output must be null."
  }

  # The chart-rendered worker ScaledObject and the root TriggerAuthentication
  # are unaffected by install_keda — only the controller installation itself
  # is skipped (design.md decision 7).
  assert {
    condition     = strcontains(local.keda_trigger_authentication_yaml, "\"kind\": \"TriggerAuthentication\"")
    error_message = "The root TriggerAuthentication manifest must still render when install_keda = false."
  }
}

run "passes_custom_keda_chart_settings_through_to_controllers" {
  command = plan

  variables {
    keda_chart_repository = "https://mirror.example.com/keda-charts"
    keda_chart_version    = "2.16.1"
  }

  assert {
    condition     = module.controllers.keda_release_name == "keda"
    error_message = "modules/controllers must still install KEDA when only the chart repository and version are overridden."
  }

  assert {
    condition     = module.controllers.keda_chart_version == "2.16.1"
    error_message = "The root keda_chart_version must reach the KEDA release in modules/controllers."
  }
}

run "passes_custom_n8n_chart_repository_to_the_helm_release" {
  command = plan

  variables {
    n8n_image_tag        = "3.4.1"
    n8n_chart_repository = "oci://mirror.example.com/n8n-helm-chart"
  }

  assert {
    condition     = helm_release.n8n[0].repository == "oci://mirror.example.com/n8n-helm-chart"
    error_message = "helm_release.n8n[0].repository must follow n8n_chart_repository, not stay hardcoded to the upstream GHCR path."
  }
}

# ── Caller-managed namespace and webhook HPA ────────────────────────────────

run "rejects_malformed_namespace_when_caller_managed" {
  command = plan

  variables {
    create_namespace = false
    n8n_namespace    = "Not_Valid"
  }

  expect_failures = [var.n8n_namespace]
}

run "caller_managed_namespace_creates_no_namespace_resource" {
  command = plan

  variables {
    create_namespace = false
    n8n_namespace    = "platform-n8n"
  }

  assert {
    condition     = length(kubernetes_namespace.n8n) == 0
    error_message = "No kubernetes_namespace.n8n instance must be created when create_namespace = false."
  }

  assert {
    condition     = local.n8n_namespace == "platform-n8n"
    error_message = "local.n8n_namespace must resolve to the caller-supplied n8n_namespace regardless of create_namespace."
  }

  assert {
    condition     = kubernetes_secret.n8n_db[0].metadata[0].namespace == "platform-n8n"
    error_message = "n8n Secrets must target the caller-managed namespace when create_namespace = false."
  }

  # With no namespace resource to read, the output must fall back to the
  # caller-supplied name rather than indexing into the empty resource.
  assert {
    condition     = output.n8n_namespace == "platform-n8n"
    error_message = "The n8n_namespace output must resolve to the caller-supplied name when create_namespace = false."
  }

  assert {
    condition     = helm_release.n8n[0].namespace == "platform-n8n"
    error_message = "The n8n Helm release must target the caller-managed namespace when create_namespace = false."
  }

  assert {
    condition     = kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook[0].metadata[0].namespace == "platform-n8n"
    error_message = "The webhook HPA must target the caller-managed namespace when create_namespace = false."
  }

  assert {
    condition     = output.n8n_namespace == "platform-n8n"
    error_message = "n8n_namespace output must reflect the caller-managed namespace when create_namespace = false."
  }
}

run "module_managed_namespace_is_unchanged_by_default" {
  command = plan

  assert {
    condition     = length(kubernetes_namespace.n8n) == 1
    error_message = "Exactly one kubernetes_namespace.n8n instance must be created by default (create_namespace = true)."
  }

  assert {
    condition     = kubernetes_namespace.n8n[0].metadata[0].name == "n8n"
    error_message = "The module-managed namespace must default to 'n8n'."
  }
}

run "disabled_webhook_hpa_creates_no_hpa_resource" {
  command = plan

  variables {
    n8n_webhook_hpa_enabled    = false
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = length(kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook) == 0
    error_message = "No kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook instance must be created when n8n_webhook_hpa_enabled = false."
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).webhookProcessor.replicaCount == var.n8n_webhook_hpa_min_replicas
    error_message = "The chart-rendered webhook replica floor must still be set to n8n_webhook_hpa_min_replicas when the module-managed HPA is disabled."
  }
}

run "warns_when_webhook_hpa_tuning_is_ignored" {
  command = plan

  variables {
    n8n_webhook_hpa_enabled      = false
    n8n_webhook_hpa_max_replicas = 20
  }

  expect_failures = [check.webhook_hpa_tuning_requires_module_managed_webhook_hpa]
}

run "module_managed_webhook_hpa_is_unchanged_by_default" {
  command = plan

  assert {
    condition     = length(kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook) == 1
    error_message = "Exactly one kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook instance must be created by default (n8n_webhook_hpa_enabled = true)."
  }
}

# ── Caller-managed Kubernetes Secret credential references ─────────────────

run "rejects_neither_license_key_nor_secret_ref" {
  command = plan

  variables {
    n8n_license_key = null
  }

  expect_failures = [var.n8n_license_key]
}

run "rejects_both_license_key_and_secret_ref" {
  command = plan

  variables {
    n8n_license_key            = "test-license-key-value"
    n8n_license_key_secret_ref = { name = "n8n-license", key = "license-key" }
  }

  expect_failures = [var.n8n_license_key]
}

run "accepts_license_key_secret_ref_alone" {
  command = plan

  variables {
    n8n_license_key            = null
    n8n_license_key_secret_ref = { name = "n8n-license", key = "license-key" }
  }

  assert {
    condition     = local.n8n_license_key_uses_secret_ref == true
    error_message = "local.n8n_license_key_uses_secret_ref must be true when n8n_license_key_secret_ref is set."
  }
}

run "rejects_empty_license_key_secret_ref_fields" {
  command = plan

  variables {
    n8n_license_key            = null
    n8n_license_key_secret_ref = { name = "", key = "license-key" }
  }

  expect_failures = [var.n8n_license_key_secret_ref]
}

run "rejects_both_encryption_key_and_secret_ref" {
  command = plan

  variables {
    n8n_encryption_key            = "supplied-encryption-key-value"
    n8n_encryption_key_secret_ref = { name = "n8n-encryption", key = "N8N_ENCRYPTION_KEY" }
  }

  expect_failures = [var.n8n_encryption_key]
}

run "accepts_encryption_key_secret_ref_alone" {
  command = plan

  variables {
    n8n_encryption_key_secret_ref = { name = "n8n-encryption", key = "N8N_ENCRYPTION_KEY" }
  }

  assert {
    condition     = local.n8n_encryption_key_uses_secret_ref == true
    error_message = "local.n8n_encryption_key_uses_secret_ref must be true when n8n_encryption_key_secret_ref is set."
  }
}

run "rejects_postgres_password_secret_ref_with_managed_database" {
  command = plan

  variables {
    postgres_password_secret_ref = { name = "postgres-password", key = "password" }
  }

  expect_failures = [var.postgres_password_secret_ref]
}

# ── PostgreSQL write-only password opt-in (issue #26) ────────────────────────

run "accepts_postgres_password_write_only_with_secret_ref" {
  command = plan

  variables {
    postgres_password_write_only       = true
    postgres_admin_password_wo         = "An-Ephemeral-Value-Never-Persisted-1"
    postgres_admin_password_wo_version = 2
    postgres_password_secret_ref       = { name = "platform-n8n-db-password", key = "password" }
  }

  assert {
    condition     = length(random_password.postgres_admin) == 0
    error_message = "random_password.postgres_admin must not be generated when postgres_password_write_only is set."
  }

  assert {
    condition     = length(kubernetes_secret.n8n_db) == 0
    error_message = "kubernetes_secret.n8n_db must not exist when postgres_password_write_only is set — the module cannot copy a write-only value into a Secret."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].administrator_password == null
    error_message = "administrator_password must be null when postgres_password_write_only is set; the password flows through administrator_password_wo instead."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n[0].administrator_password_wo_version == 2
    error_message = "administrator_password_wo_version must reflect postgres_admin_password_wo_version."
  }

  assert {
    condition     = local.postgres_connection.password == null
    error_message = "local.postgres_connection.password must be null when postgres_password_write_only is set — the value never leaves the write-only argument."
  }

  assert {
    condition     = local.postgres_password_secret_name == "platform-n8n-db-password"
    error_message = "local.postgres_password_secret_name must reflect postgres_password_secret_ref when postgres_password_write_only is set."
  }

  assert {
    condition     = output.postgres_admin_password == null
    error_message = "output.postgres_admin_password must be null when postgres_password_write_only is set — the password never leaves the write-only administrator_password_wo argument."
  }
}

run "rejects_postgres_password_write_only_without_secret_ref" {
  command = plan

  variables {
    postgres_password_write_only = true
    postgres_admin_password_wo   = "An-Ephemeral-Value-Never-Persisted-1"
  }

  expect_failures = [var.postgres_password_secret_ref]
}

run "rejects_postgres_password_write_only_without_password" {
  command = plan

  variables {
    postgres_password_write_only = true
    postgres_password_secret_ref = { name = "platform-n8n-db-password", key = "password" }
  }

  expect_failures = [var.postgres_admin_password_wo]
}

run "rejects_postgres_password_write_only_with_external_database" {
  command = plan

  variables {
    create_database              = false
    postgres_external_host       = "external-pg.example.com"
    postgres_external_username   = "n8n"
    postgres_external_password   = "super-secret-external-password"
    postgres_password_write_only = true
    postgres_admin_password_wo   = "An-Ephemeral-Value-Never-Persisted-1"
    postgres_password_secret_ref = null
  }

  expect_failures = [var.postgres_password_write_only]
}

run "rejects_postgres_admin_password_wo_when_write_only_disabled" {
  command = plan

  variables {
    postgres_admin_password_wo = "An-Ephemeral-Value-Never-Persisted-1"
  }

  expect_failures = [var.postgres_admin_password_wo]
}

run "rejects_nonpositive_postgres_admin_password_wo_version" {
  command = plan

  variables {
    postgres_admin_password_wo_version = 0
  }

  expect_failures = [var.postgres_admin_password_wo_version]
}

run "rejects_fractional_postgres_admin_password_wo_version" {
  command = plan

  variables {
    postgres_admin_password_wo_version = 1.5
  }

  expect_failures = [var.postgres_admin_password_wo_version]
}

run "rejects_module_managed_secret_name_on_write_only_path" {
  command = plan

  variables {
    postgres_password_write_only = true
    postgres_admin_password_wo   = "An-Ephemeral-Value-Never-Persisted-1"
    postgres_password_secret_ref = { name = "n8n-db-secret", key = "password" }
  }

  expect_failures = [var.postgres_password_secret_ref]
}

# The reserved-name guard is scoped to the write-only path: on the external
# path the module never creates n8n-db-secret, so a caller-owned Secret with
# that name stays valid.
run "accepts_n8n_db_secret_name_on_external_database_path" {
  command = plan

  variables {
    create_database              = false
    postgres_external_host       = "external-pg.example.com"
    postgres_external_username   = "n8n"
    postgres_password_secret_ref = { name = "n8n-db-secret", key = "password" }
  }

  assert {
    condition     = local.postgres_password_secret_name == "n8n-db-secret" && length(kubernetes_secret.n8n_db) == 0
    error_message = "A caller-owned Secret named n8n-db-secret must stay accepted on the external database path, with no module-managed Secret created."
  }
}

run "accepts_postgres_admin_password_wo_at_the_8_character_minimum" {
  command = plan

  variables {
    postgres_password_write_only = true
    postgres_admin_password_wo   = "Abcdef1!"
    postgres_password_secret_ref = { name = "platform-n8n-db-password", key = "password" }
  }

  assert {
    condition     = length(random_password.postgres_admin) == 0
    error_message = "An 8-character password from four categories must be accepted."
  }
}

run "accepts_postgres_admin_password_wo_at_the_128_character_limit" {
  command = plan

  variables {
    postgres_password_write_only = true
    postgres_admin_password_wo   = "Aa1${join("", [for i in range(125) : "b"])}"
    postgres_password_secret_ref = { name = "platform-n8n-db-password", key = "password" }
  }

  assert {
    condition     = length(random_password.postgres_admin) == 0
    error_message = "A 128-character password from three categories must be accepted."
  }
}

run "accepts_postgres_admin_password_wo_with_three_categories" {
  command = plan

  variables {
    postgres_password_write_only = true
    postgres_admin_password_wo   = "abcdefgh12!!"
    postgres_password_secret_ref = { name = "platform-n8n-db-password", key = "password" }
  }

  assert {
    condition     = length(random_password.postgres_admin) == 0
    error_message = "A password from lowercase, digit, and non-alphanumeric categories (no uppercase) must be accepted."
  }
}

run "rejects_empty_postgres_admin_password_wo" {
  command = plan

  variables {
    postgres_password_write_only = true
    postgres_admin_password_wo   = ""
    postgres_password_secret_ref = { name = "platform-n8n-db-password", key = "password" }
  }

  expect_failures = [var.postgres_admin_password_wo]
}

run "rejects_short_postgres_admin_password_wo" {
  command = plan

  variables {
    postgres_password_write_only = true
    postgres_admin_password_wo   = "Abcde1!"
    postgres_password_secret_ref = { name = "platform-n8n-db-password", key = "password" }
  }

  expect_failures = [var.postgres_admin_password_wo]
}

run "rejects_overlong_postgres_admin_password_wo" {
  command = plan

  variables {
    postgres_password_write_only = true
    postgres_admin_password_wo   = "Aa1${join("", [for i in range(126) : "b"])}"
    postgres_password_secret_ref = { name = "platform-n8n-db-password", key = "password" }
  }

  expect_failures = [var.postgres_admin_password_wo]
}

run "rejects_postgres_admin_password_wo_with_two_categories" {
  command = plan

  variables {
    postgres_password_write_only = true
    postgres_admin_password_wo   = "abcdefgh12345"
    postgres_password_secret_ref = { name = "platform-n8n-db-password", key = "password" }
  }

  expect_failures = [var.postgres_admin_password_wo]
}

run "rejects_postgres_external_neither_password_nor_secret_ref" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "external-pg.example.com"
    postgres_external_username = "n8n"
    postgres_external_password = null
  }

  expect_failures = [var.postgres_external_password]
}

run "rejects_postgres_external_both_password_and_secret_ref" {
  command = plan

  variables {
    create_database              = false
    postgres_external_host       = "external-pg.example.com"
    postgres_external_username   = "n8n"
    postgres_external_password   = "external-password-value"
    postgres_password_secret_ref = { name = "postgres-password", key = "password" }
  }

  expect_failures = [var.postgres_external_password]
}

run "accepts_postgres_external_secret_ref_alone" {
  command = plan

  variables {
    create_database              = false
    postgres_external_host       = "external-pg.example.com"
    postgres_external_username   = "n8n"
    postgres_external_password   = null
    postgres_password_secret_ref = { name = "postgres-password", key = "password" }
  }

  assert {
    condition     = local.postgres_password_uses_secret_ref == true
    error_message = "local.postgres_password_uses_secret_ref must be true when postgres_password_secret_ref is set on the external database path."
  }
}

# ── PostgreSQL connection/health-check runtime tuning (section 3) ────────────

run "omits_postgres_runtime_timing_by_default" {
  command = plan

  assert {
    condition     = length(local.n8n_postgres_runtime_env) == 0
    error_message = "local.n8n_postgres_runtime_env must be empty when all four timing inputs are null."
  }
}

run "accepts_postgres_runtime_timing_on_managed_database" {
  command = plan

  variables {
    postgres_connection_timeout_ms             = 45000
    postgres_ping_timeout_ms                   = 15000
    postgres_ping_interval_seconds             = 5
    postgres_ping_max_failures_before_recovery = 6
  }

  assert {
    condition = (
      one([for env in local.n8n_postgres_runtime_env : env.value if env.name == "DB_POSTGRESDB_CONNECTION_TIMEOUT"]) == "45000" &&
      one([for env in local.n8n_postgres_runtime_env : env.value if env.name == "DB_PING_TIMEOUT_MS"]) == "15000" &&
      one([for env in local.n8n_postgres_runtime_env : env.value if env.name == "DB_PING_INTERVAL_SECONDS"]) == "5" &&
      one([for env in local.n8n_postgres_runtime_env : env.value if env.name == "DB_PING_MAX_FAILURES_BEFORE_RECOVERY"]) == "6"
    )
    error_message = "All four PostgreSQL timing overrides must render onto the shared application environment local on the managed database path."
  }
}

run "accepts_postgres_runtime_timing_on_external_database" {
  command = plan

  variables {
    create_database                            = false
    postgres_external_host                     = "external-pg.example.com"
    postgres_external_username                 = "n8n"
    postgres_external_password                 = "external-password-value"
    create_redis                               = false
    redis_external_host                        = "redis.external.example.com"
    postgres_connection_timeout_ms             = 45000
    postgres_ping_timeout_ms                   = 15000
    postgres_ping_interval_seconds             = 5
    postgres_ping_max_failures_before_recovery = 6
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).env.shared["DB_POSTGRESDB_CONNECTION_TIMEOUT"] == "45000" &&
      yamldecode(helm_release.n8n[0].values[0]).env.shared["DB_PING_TIMEOUT_MS"] == "15000" &&
      yamldecode(helm_release.n8n[0].values[0]).env.shared["DB_PING_INTERVAL_SECONDS"] == "5" &&
      yamldecode(helm_release.n8n[0].values[0]).env.shared["DB_PING_MAX_FAILURES_BEFORE_RECOVERY"] == "6" &&
      length(azurerm_postgresql_flexible_server.n8n) == 0
    )
    error_message = "All four PostgreSQL timing overrides must render on the external database path without creating a managed Flexible Server."
  }
}

run "accepts_postgres_connection_timeout_zero" {
  command = plan

  variables {
    create_database                = false
    postgres_external_host         = "external-pg.example.com"
    postgres_external_username     = "n8n"
    postgres_external_password     = "external-password-value"
    create_redis                   = false
    redis_external_host            = "redis.external.example.com"
    postgres_connection_timeout_ms = 0
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).env.shared["DB_POSTGRESDB_CONNECTION_TIMEOUT"] == "0" &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.shared), "DB_PING_TIMEOUT_MS")
    )
    error_message = "An explicit zero connection timeout must render as DB_POSTGRESDB_CONNECTION_TIMEOUT=0 without implying the independently configured ping timeout."
  }
}

run "rejects_invalid_postgres_runtime_timing_boundaries" {
  command = plan

  variables {
    postgres_connection_timeout_ms             = -1
    postgres_ping_timeout_ms                   = 0
    postgres_ping_interval_seconds             = -2
    postgres_ping_max_failures_before_recovery = 0
  }

  expect_failures = [
    var.postgres_connection_timeout_ms,
    var.postgres_ping_timeout_ms,
    var.postgres_ping_interval_seconds,
    var.postgres_ping_max_failures_before_recovery,
  ]
}

run "rejects_fractional_postgres_acquisition_and_recovery_values" {
  command = plan

  variables {
    postgres_connection_timeout_ms             = 100.5
    postgres_ping_max_failures_before_recovery = 2.5
  }

  expect_failures = [
    var.postgres_connection_timeout_ms,
    var.postgres_ping_max_failures_before_recovery,
  ]
}

run "rejects_postgres_connection_timeout_above_max" {
  command = plan

  variables {
    postgres_connection_timeout_ms = 2147483648
  }

  expect_failures = [var.postgres_connection_timeout_ms]
}

# ── Bull worker timing controls (section 4) ──────────────────────────────────

run "omits_queue_worker_settings_by_default" {
  command = plan

  assert {
    condition     = length(local.n8n_queue_worker_settings) == 0
    error_message = "local.n8n_queue_worker_settings must be empty when all four worker timing inputs are null."
  }

  assert {
    condition     = var.n8n_graceful_shutdown_timeout == null
    error_message = "n8n_graceful_shutdown_timeout must default to null so the chart keeps its own default (30s)."
  }
}

run "accepts_all_queue_worker_timing_overrides" {
  command = plan

  variables {
    n8n_queue_worker_lock_duration    = 90000
    n8n_queue_worker_lock_renew_time  = 15000
    n8n_queue_worker_stalled_interval = 45000
  }

  assert {
    condition = (
      local.n8n_queue_worker_settings.lockDuration == 90000 &&
      local.n8n_queue_worker_settings.lockRenewTime == 15000 &&
      local.n8n_queue_worker_settings.stalledInterval == 45000
    )
    error_message = "local.n8n_queue_worker_settings must retain all three overrides when set together."
  }
}

run "renders_queue_worker_settings_on_redis_worker_block" {
  command = plan

  variables {
    create_database                   = false
    postgres_external_host            = "external-pg.example.com"
    postgres_external_username        = "n8n"
    postgres_external_password        = "external-password-value"
    create_redis                      = false
    redis_external_host               = "redis.external.example.com"
    n8n_queue_worker_lock_duration    = 90000
    n8n_queue_worker_lock_renew_time  = 15000
    n8n_queue_worker_stalled_interval = 45000
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).redis.worker.lockDuration == 90000 &&
      yamldecode(helm_release.n8n[0].values[0]).redis.worker.lockRenewTime == 15000 &&
      yamldecode(helm_release.n8n[0].values[0]).redis.worker.stalledInterval == 45000 &&
      length([
        for k in keys(yamldecode(helm_release.n8n[0].values[0]).env.shared) : k
        if startswith(k, "QUEUE_WORKER_")
      ]) == 0
    )
    error_message = "All three worker timing overrides must render on the chart-native redis.worker block, and no QUEUE_WORKER_* name may be duplicated in env.shared."
  }
}

run "omits_redis_worker_block_when_unset" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "external-pg.example.com"
    postgres_external_username = "n8n"
    postgres_external_password = "external-password-value"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = !contains(keys(yamldecode(helm_release.n8n[0].values[0]).redis), "worker")
    error_message = "redis.worker must be omitted entirely when every worker timing input is null, so the chart's own defaults apply."
  }
}

run "rejects_short_lock_duration_with_default_renewal" {
  command = plan

  variables {
    n8n_queue_worker_lock_duration = 10000
  }

  expect_failures = [var.n8n_queue_worker_lock_renew_time]
}

run "rejects_renewal_equal_to_duration" {
  command = plan

  variables {
    n8n_queue_worker_lock_duration   = 20000
    n8n_queue_worker_lock_renew_time = 20000
  }

  expect_failures = [var.n8n_queue_worker_lock_renew_time]
}

run "rejects_renewal_above_duration" {
  command = plan

  variables {
    n8n_queue_worker_lock_duration   = 20000
    n8n_queue_worker_lock_renew_time = 30000
  }

  expect_failures = [var.n8n_queue_worker_lock_renew_time]
}

run "rejects_fractional_queue_worker_timing" {
  command = plan

  variables {
    n8n_queue_worker_lock_duration = 60000.5
  }

  expect_failures = [var.n8n_queue_worker_lock_duration]
}

run "rejects_queue_worker_timing_below_minimum" {
  command = plan

  variables {
    n8n_queue_worker_lock_duration = 500
  }

  expect_failures = [var.n8n_queue_worker_lock_duration]
}

run "rejects_queue_worker_stalled_interval_zero" {
  command = plan

  variables {
    n8n_queue_worker_stalled_interval = 0
  }

  expect_failures = [var.n8n_queue_worker_stalled_interval]
}

# ── Graceful shutdown timeout (redis.worker.timeout) ─────────────────────────
# N8N_GRACEFUL_SHUTDOWN_TIMEOUT has no per-setting `{{- if }}` guard in the
# chart, unlike the three QUEUE_WORKER_* settings above, so its isolation
# test only needs to confirm the local carries the right key.
run "queue_worker_graceful_shutdown_timeout_alone_emits_only_its_key" {
  command = plan

  variables {
    n8n_graceful_shutdown_timeout = 45
  }

  assert {
    condition     = jsonencode(local.n8n_queue_worker_settings) == jsonencode({ timeout = 45 })
    error_message = "local.n8n_queue_worker_settings must carry only timeout when n8n_graceful_shutdown_timeout is the only variable set, so the chart keeps its own lockDuration, lockRenewTime and stalledInterval defaults."
  }
}

run "queue_worker_settings_assemble_all_four_values" {
  command = plan

  variables {
    n8n_queue_worker_lock_duration    = 180000
    n8n_queue_worker_lock_renew_time  = 15000
    n8n_queue_worker_stalled_interval = 45000
    n8n_graceful_shutdown_timeout     = 45
  }

  assert {
    condition = jsonencode(local.n8n_queue_worker_settings) == jsonencode({
      lockDuration    = 180000
      lockRenewTime   = 15000
      stalledInterval = 45000
      timeout         = 45
    })
    error_message = "local.n8n_queue_worker_settings must assemble all four values into the chart's redis.worker map when all four variables are set."
  }
}

run "queue_worker_graceful_shutdown_timeout_rejects_below_1" {
  command = plan

  variables {
    n8n_graceful_shutdown_timeout = 0
  }

  expect_failures = [var.n8n_graceful_shutdown_timeout]
}

run "queue_worker_graceful_shutdown_timeout_rejects_fractional_value" {
  command = plan

  variables {
    n8n_graceful_shutdown_timeout = 45.5
  }

  expect_failures = [var.n8n_graceful_shutdown_timeout]
}

# The pod-level ceiling: an explicit n8n_graceful_shutdown_timeout plus
# n8n_prestop_sleep must stay strictly below n8n_termination_grace_period, or
# Kubernetes SIGKILLs the pod before n8n's own shutdown window ends. These
# failures are reported against n8n_graceful_shutdown_timeout.
run "graceful_shutdown_timeout_rejects_when_it_plus_prestop_sleep_exceeds_grace_period" {
  command = plan

  variables {
    # Defaults: n8n_prestop_sleep = 10, n8n_termination_grace_period = 60.
    # 55 + 10 = 65, over the 60s ceiling.
    n8n_graceful_shutdown_timeout = 55
  }

  expect_failures = [var.n8n_graceful_shutdown_timeout]
}

run "graceful_shutdown_timeout_rejects_when_it_plus_prestop_sleep_equals_grace_period" {
  command = plan

  variables {
    # 50 + the default 10s prestop sleep exactly equals the default 60s
    # grace period. The check requires a strict gap (<), not just meeting
    # the ceiling: Kubernetes starts the terminationGracePeriodSeconds
    # countdown when it invokes preStop, not after preStop finishes, so a
    # sum equal to the ceiling leaves n8n's own shutdown handler no margin
    # between preStop finishing and SIGKILL.
    n8n_graceful_shutdown_timeout = 50
  }

  expect_failures = [var.n8n_graceful_shutdown_timeout]
}

run "graceful_shutdown_timeout_accepts_when_it_plus_prestop_sleep_is_strictly_below_grace_period" {
  command = plan

  variables {
    # 49 + the default 10s prestop sleep leaves a 1s margin under the
    # default 60s grace period.
    n8n_graceful_shutdown_timeout = 49
  }

  assert {
    condition     = jsonencode(local.n8n_queue_worker_settings) == jsonencode({ timeout = 49 })
    error_message = "n8n_graceful_shutdown_timeout should accept, and local.n8n_queue_worker_settings should carry, a value whose sum with n8n_prestop_sleep is strictly below n8n_termination_grace_period."
  }
}

# With the input left null, the same rule is only a warning
# (check.graceful_shutdown_fits_grace_period), so configurations that planned
# before this input existed still plan.
run "graceful_shutdown_timeout_null_default_warns_when_it_does_not_fit" {
  command = plan

  variables {
    # The check falls back to the chart's 30s default: 30 + 31 = 61, over the
    # default 60s grace period. Proves the check accounts for the chart's real
    # default rather than treating null as "no timeout", and that it reports
    # through the check (a warning) rather than the variable's validation.
    n8n_prestop_sleep = 31
  }

  expect_failures = [check.graceful_shutdown_fits_grace_period]
}

run "graceful_shutdown_timeout_null_default_warns_at_the_exact_ceiling" {
  command = plan

  variables {
    # 30 + 30 = 60 equals the default grace period. This planned cleanly before
    # n8n_graceful_shutdown_timeout existed, so it must stay a warning.
    n8n_prestop_sleep = 30
  }

  expect_failures = [check.graceful_shutdown_fits_grace_period]
}

run "graceful_shutdown_check_skips_for_a_custom_chart_repository" {
  command = plan

  variables {
    n8n_image_tag = "3.4.1"
    # Same 30 + 31 = 61 over the default 60s grace period that
    # graceful_shutdown_timeout_null_default_warns_when_it_does_not_fit warns
    # on against the upstream chart. A custom n8n_chart_repository's
    # values.yaml default cannot be verified, so the check must stay silent
    # here instead of assuming the upstream chart's 30s default still holds.
    n8n_prestop_sleep    = 31
    n8n_chart_repository = "oci://mirror.example.com/n8n-helm-chart"
  }

  assert {
    condition     = local.n8n_graceful_shutdown_default_applies == false
    error_message = "local.n8n_graceful_shutdown_default_applies must be false whenever n8n_chart_repository is not the upstream default."
  }
}

run "graceful_shutdown_timeout_null_default_is_silent_when_it_fits" {
  command = plan

  # Module defaults: 30 + 10 < 60. No expect_failures, so the run fails if
  # either the check or the validation fires.
  assert {
    condition     = var.n8n_graceful_shutdown_timeout == null && local.n8n_chart_default_graceful_shutdown_timeout == 30
    error_message = "With module defaults, n8n_graceful_shutdown_timeout must stay null and the check must compare against the chart's 30s default."
  }
}

run "graceful_shutdown_timeout_follows_a_raised_grace_period" {
  command = plan

  variables {
    # 100 + 10 = 110 < 120. Would fail against the default 60s ceiling, so
    # this catches a ceiling hardcoded instead of read from
    # n8n_termination_grace_period.
    n8n_termination_grace_period  = 120
    n8n_graceful_shutdown_timeout = 100
  }

  assert {
    condition     = jsonencode(local.n8n_queue_worker_settings) == jsonencode({ timeout = 100 })
    error_message = "An n8n_graceful_shutdown_timeout that fits under a raised n8n_termination_grace_period must plan cleanly and reach local.n8n_queue_worker_settings."
  }
}

run "graceful_shutdown_timeout_null_default_follows_a_raised_grace_period" {
  command = plan

  variables {
    # 30 + 60 = 90 < 120. Would warn against the default 60s ceiling, so no
    # expect_failures here proves the check reads the raised grace period.
    n8n_termination_grace_period = 120
    n8n_prestop_sleep            = 60
  }

  assert {
    condition     = var.n8n_graceful_shutdown_timeout == null
    error_message = "With n8n_graceful_shutdown_timeout unset and a raised grace period that fits the chart default, the plan must not warn."
  }
}

run "graceful_shutdown_timeout_explicit_value_does_not_trigger_the_null_default_check" {
  command = plan

  variables {
    # A 31s prestop would make the chart default warn, but an explicit 20 fits
    # (20 + 31 = 51 < 60), so neither the validation nor the check fires.
    n8n_prestop_sleep             = 31
    n8n_graceful_shutdown_timeout = 20
  }

  assert {
    condition     = jsonencode(local.n8n_queue_worker_settings) == jsonencode({ timeout = 20 })
    error_message = "An explicit n8n_graceful_shutdown_timeout that fits must plan cleanly and reach local.n8n_queue_worker_settings, even when the chart default would not fit."
  }
}

# ── Optional application heap ceiling (section 6) ───────────────────────────

run "omits_node_heap_ceiling_by_default" {
  command = plan

  assert {
    condition     = length(local.n8n_node_heap_env) == 0
    error_message = "local.n8n_node_heap_env must be empty when n8n_node_max_old_space_size_mb is null."
  }
}

run "accepts_node_heap_ceiling" {
  command = plan

  variables {
    n8n_node_max_old_space_size_mb = 768
  }

  assert {
    condition     = one([for env in local.n8n_node_heap_env : env.value if env.name == "NODE_OPTIONS"]) == "--max-old-space-size=768"
    error_message = "local.n8n_node_heap_env must render NODE_OPTIONS=--max-old-space-size=<value> when n8n_node_max_old_space_size_mb is set."
  }
}

run "renders_node_heap_ceiling_on_helm_values" {
  command = plan

  variables {
    create_database                = false
    postgres_external_host         = "external-pg.example.com"
    postgres_external_username     = "n8n"
    postgres_external_password     = "external-password-value"
    create_redis                   = false
    redis_external_host            = "redis.external.example.com"
    n8n_node_max_old_space_size_mb = 768
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).env.shared["NODE_OPTIONS"] == "--max-old-space-size=768"
    error_message = "env.shared must render NODE_OPTIONS=--max-old-space-size=768 when n8n_node_max_old_space_size_mb is set."
  }
}

run "preserves_unrelated_caller_node_options_when_heap_ceiling_is_null" {
  command = plan

  variables {
    n8n_extra_env = [
      { name = "NODE_OPTIONS", value = "--enable-source-maps" },
    ]
  }

  assert {
    condition     = one([for env in var.n8n_extra_env : env.value if env.name == "NODE_OPTIONS"]) == "--enable-source-maps"
    error_message = "n8n_extra_env must retain a caller NODE_OPTIONS entry when n8n_node_max_old_space_size_mb is null."
  }
}

run "rejects_fractional_node_heap_ceiling" {
  command = plan

  variables {
    n8n_node_max_old_space_size_mb = 512.5
  }

  expect_failures = [var.n8n_node_max_old_space_size_mb]
}

run "rejects_node_heap_ceiling_below_minimum" {
  command = plan

  variables {
    n8n_node_max_old_space_size_mb = 128
  }

  expect_failures = [var.n8n_node_max_old_space_size_mb]
}

run "rejects_node_heap_ceiling_with_conflicting_extra_env" {
  command = plan

  variables {
    n8n_node_max_old_space_size_mb = 768
    n8n_extra_env = [
      { name = "NODE_OPTIONS", value = "--enable-source-maps" },
    ]
  }

  expect_failures = [var.n8n_node_max_old_space_size_mb]
}

# ── Caller-managed task-runner launcher configuration (section 7) ──────────

run "omits_task_runner_custom_config_by_default" {
  command = plan

  assert {
    condition     = local.n8n_task_runner_custom_config_values.enabled == false
    error_message = "local.n8n_task_runner_custom_config_values.enabled must be false when n8n_task_runner_custom_config is null."
  }
}

run "accepts_task_runner_custom_config_default_key" {
  command = plan

  variables {
    n8n_task_runner_custom_config = {
      config_map_name = "n8n-task-runner-launcher"
    }
  }

  assert {
    condition     = var.n8n_task_runner_custom_config.config_map_key == "n8n-task-runners.json"
    error_message = "n8n_task_runner_custom_config.config_map_key must default to n8n-task-runners.json when omitted."
  }

  assert {
    condition = (
      local.n8n_task_runner_custom_config_values.enabled == true &&
      local.n8n_task_runner_custom_config_values.configMapName == "n8n-task-runner-launcher" &&
      local.n8n_task_runner_custom_config_values.configMapKey == "n8n-task-runners.json"
    )
    error_message = "local.n8n_task_runner_custom_config_values must render the caller's ConfigMap name with the default key."
  }
}

run "accepts_task_runner_custom_config_custom_key" {
  command = plan

  variables {
    n8n_task_runner_custom_config = {
      config_map_name = "n8n-task-runner-launcher"
      config_map_key  = "allowlist.json"
    }
  }

  assert {
    condition     = local.n8n_task_runner_custom_config_values.configMapKey == "allowlist.json"
    error_message = "local.n8n_task_runner_custom_config_values.configMapKey must use the caller-supplied key."
  }
}

run "renders_task_runner_custom_config_on_helm_values" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "external-pg.example.com"
    postgres_external_username = "n8n"
    postgres_external_password = "external-password-value"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    n8n_task_runner_custom_config = {
      config_map_name = "n8n-task-runner-launcher"
    }
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.customConfig.enabled == true &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.customConfig.configMapName == "n8n-task-runner-launcher" &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.customConfig.configMapKey == "n8n-task-runners.json"
    )
    error_message = "taskRunners.customConfig must render the caller's ConfigMap reference on the chart values."
  }
}

run "rejects_task_runner_custom_config_invalid_configmap_name" {
  command = plan

  variables {
    n8n_task_runner_custom_config = {
      config_map_name = "Invalid_Name!"
    }
  }

  expect_failures = [var.n8n_task_runner_custom_config]
}

run "rejects_task_runner_custom_config_path_traversal_key" {
  command = plan

  variables {
    n8n_task_runner_custom_config = {
      config_map_name = "n8n-task-runner-launcher"
      config_map_key  = "../secrets.json"
    }
  }

  expect_failures = [var.n8n_task_runner_custom_config]
}

run "rejects_task_runner_custom_config_when_task_runners_disabled" {
  command = plan

  variables {
    n8n_task_runners_enabled = false
    n8n_task_runner_custom_config = {
      config_map_name = "n8n-task-runner-launcher"
    }
  }

  expect_failures = [var.n8n_task_runner_custom_config]
}

run "rejects_extra_volume_reserved_task_runner_config_name" {
  command = plan

  variables {
    n8n_extra_volumes = [
      { name = "task-runner-config", config_map = { name = "custom-nodes" } },
    ]
  }

  expect_failures = [var.n8n_extra_volumes]
}

# ── Optional pod DNS configuration (section 8) ──────────────────────────────

run "omits_dns_config_by_default" {
  command = plan

  assert {
    condition     = local.n8n_dns_config_values == {}
    error_message = "local.n8n_dns_config_values must be an empty map when n8n_dns_config is null."
  }
}

run "omits_dns_config_when_effectively_empty" {
  command = plan

  variables {
    n8n_dns_config = {
      nameservers = null
      searches    = null
      options     = null
    }
  }

  assert {
    condition     = local.n8n_dns_config_values == {}
    error_message = "local.n8n_dns_config_values must be an empty map when every n8n_dns_config attribute is null."
  }
}

run "renders_dns_config_nameservers_and_searches" {
  command = plan

  variables {
    n8n_dns_config = {
      nameservers = ["10.0.0.10", "2001:db8::1"]
      searches    = ["svc.cluster.local", "n8n.svc.cluster.local"]
    }
  }

  assert {
    condition = (
      jsonencode(local.n8n_dns_config_values.nameservers) == jsonencode(["10.0.0.10", "2001:db8::1"]) &&
      jsonencode(local.n8n_dns_config_values.searches) == jsonencode(["svc.cluster.local", "n8n.svc.cluster.local"]) &&
      !contains(keys(local.n8n_dns_config_values), "options")
    )
    error_message = "local.n8n_dns_config_values must render supplied nameservers/searches and omit an unset options key."
  }
}

run "renders_dns_config_options_only_with_stripped_null_value" {
  command = plan

  variables {
    n8n_dns_config = {
      options = [
        { name = "ndots", value = "1" },
        { name = "edns0" },
      ]
    }
  }

  assert {
    condition = (
      !contains(keys(local.n8n_dns_config_values), "nameservers") &&
      !contains(keys(local.n8n_dns_config_values), "searches") &&
      jsonencode(local.n8n_dns_config_values.options) == jsonencode([
        { name = "ndots", value = "1" },
        { name = "edns0" },
      ])
    )
    error_message = "local.n8n_dns_config_values.options must contain no null value key for an option with no supplied value."
  }
}

run "renders_dns_config_on_helm_values" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "external-pg.example.com"
    postgres_external_username = "n8n"
    postgres_external_password = "external-password-value"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    n8n_dns_config = {
      options = [{ name = "ndots", value = "1" }]
    }
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).dnsConfig.options == [{ name = "ndots", value = "1" }]
    error_message = "dnsConfig.options must render the caller's ndots option on the chart values shared by all three pod families."
  }
}

run "renders_dns_config_with_all_three_attributes_combined" {
  command = plan

  variables {
    n8n_dns_config = {
      nameservers = ["10.0.0.10"]
      searches    = ["svc.cluster.local"]
      options     = [{ name = "ndots", value = "1" }, { name = "edns0" }]
    }
  }

  assert {
    condition = jsonencode(local.n8n_dns_config_values) == jsonencode({
      nameservers = ["10.0.0.10"]
      searches    = ["svc.cluster.local"]
      options     = [{ name = "ndots", value = "1" }, { name = "edns0" }]
    })
    error_message = "local.n8n_dns_config_values must render all three attributes together without a type-unification error."
  }
}

run "rejects_dns_config_too_many_nameservers" {
  command = plan

  variables {
    n8n_dns_config = {
      nameservers = ["10.0.0.1", "10.0.0.2", "10.0.0.3", "10.0.0.4"]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_dns_config_nameserver_with_cidr_prefix" {
  command = plan

  variables {
    n8n_dns_config = {
      nameservers = ["10.0.0.0/24"]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_dns_config_nameserver_hostname" {
  command = plan

  variables {
    n8n_dns_config = {
      nameservers = ["resolver.example.com"]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_dns_config_too_many_searches" {
  command = plan

  variables {
    n8n_dns_config = {
      searches = [for i in range(33) : "svc${i}.example.com"]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_dns_config_searches_over_length_budget" {
  command = plan

  variables {
    n8n_dns_config = {
      searches = [for i in range(32) : "${join("", [for j in range(60) : "a"])}.example${i}.com"]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_dns_config_invalid_search_name" {
  command = plan

  variables {
    n8n_dns_config = {
      searches = ["-invalid-.example.com"]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_dns_config_blank_option_name" {
  command = plan

  variables {
    n8n_dns_config = {
      options = [{ name = "  ", value = "1" }]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_dns_config_ndots_missing_value" {
  command = plan

  variables {
    n8n_dns_config = {
      options = [{ name = "ndots" }]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_dns_config_ndots_fractional_value" {
  command = plan

  variables {
    n8n_dns_config = {
      options = [{ name = "ndots", value = "1.5" }]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_dns_config_ndots_nonnumeric_value" {
  command = plan

  variables {
    n8n_dns_config = {
      options = [{ name = "ndots", value = "many" }]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_dns_config_ndots_negative_value" {
  command = plan

  variables {
    n8n_dns_config = {
      options = [{ name = "ndots", value = "-1" }]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_dns_config_ndots_above_fifteen" {
  command = plan

  variables {
    n8n_dns_config = {
      options = [{ name = "ndots", value = "16" }]
    }
  }

  expect_failures = [var.n8n_dns_config]
}

run "rejects_redis_password_secret_ref_with_managed_redis" {
  command = plan

  variables {
    redis_password_secret_ref = { name = "redis-password", key = "password" }
  }

  expect_failures = [var.redis_password_secret_ref]
}

run "rejects_redis_external_both_password_and_secret_ref" {
  command = plan

  variables {
    create_redis              = false
    redis_external_host       = "external-redis.example.com"
    redis_external_password   = "external-password-value"
    redis_password_secret_ref = { name = "redis-password", key = "password" }
  }

  expect_failures = [var.redis_external_password]
}

run "accepts_redis_external_secret_ref_alone" {
  command = plan

  variables {
    create_redis              = false
    redis_external_host       = "external-redis.example.com"
    redis_password_secret_ref = { name = "redis-password", key = "password" }
  }

  assert {
    condition     = local.redis_password_uses_secret_ref == true
    error_message = "local.redis_password_uses_secret_ref must be true when redis_password_secret_ref is set on the external Redis path."
  }
}

# ── Caller-managed workload Secret rendering (section 5) ────────────────────
# Complements the local-selection assertions above with resource-count and
# chart-rendering proof for every generated, literal, and caller-managed
# Secret branch — the module never creates a Secret it does not own, and the
# chart always points at whichever Secret currently backs each credential.

run "rejects_encryption_key_secret_ref_wrong_key" {
  command = plan

  variables {
    n8n_encryption_key_secret_ref = { name = "n8n-encryption", key = "some-other-key" }
  }

  expect_failures = [var.n8n_encryption_key_secret_ref]
}

run "rejects_empty_encryption_key_secret_ref_name" {
  command = plan

  variables {
    n8n_encryption_key_secret_ref = { name = "", key = "N8N_ENCRYPTION_KEY" }
  }

  expect_failures = [var.n8n_encryption_key_secret_ref]
}

run "license_key_secret_ref_creates_no_managed_secret" {
  command = plan

  variables {
    n8n_license_key            = null
    n8n_license_key_secret_ref = { name = "platform-n8n-license", key = "license-key" }
  }

  assert {
    condition     = length(kubernetes_secret.n8n_license) == 0
    error_message = "kubernetes_secret.n8n_license must not exist when n8n_license_key_secret_ref is set."
  }

  assert {
    condition     = local.n8n_license_secret_name == "platform-n8n-license" && local.n8n_license_secret_key == "license-key"
    error_message = "local.n8n_license_secret_name/_key must reflect n8n_license_key_secret_ref when set."
  }
}

run "license_cert_secret_ref_creates_no_managed_secret" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = "platform-n8n-license-cert", key = "cert" }
    create_database             = false
    postgres_external_host      = "postgres.external.example.com"
    postgres_external_username  = "n8n_app"
    postgres_external_password  = "synthetic-external-postgres-password"
    create_redis                = false
    redis_external_host         = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = length(kubernetes_secret.n8n_license) == 0
    error_message = "kubernetes_secret.n8n_license must not exist when n8n_license_cert_secret_ref is set."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).license.enabled == true &&
      contains(keys(yamldecode(helm_release.n8n[0].values[0]).license), "existingSecret") == false &&
      contains(keys(yamldecode(helm_release.n8n[0].values[0]).license), "activationKey") == false
    )
    error_message = "The cert path must keep license.enabled = true (multi-main setup detection depends on it) while omitting existingSecret and activationKey, which only ever map to N8N_LICENSE_ACTIVATION_KEY."
  }

  assert {
    condition = yamldecode(helm_release.n8n[0].values[0]).env.shared.N8N_LICENSE_CERT == {
      secretKeyRef = {
        name = "platform-n8n-license-cert"
        key  = "cert"
      }
    }
    error_message = "env.shared must carry exactly one N8N_LICENSE_CERT entry sourced from n8n_license_cert_secret_ref via secretKeyRef."
  }
}

run "rejects_license_key_and_cert_secret_ref_together" {
  command = plan

  variables {
    n8n_license_cert_secret_ref = { name = "platform-n8n-license-cert", key = "cert" }
  }

  expect_failures = [var.n8n_license_key]
}

run "rejects_license_key_secret_ref_and_cert_secret_ref_together" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_key_secret_ref  = { name = "platform-n8n-license", key = "license-key" }
    n8n_license_cert_secret_ref = { name = "platform-n8n-license-cert", key = "cert" }
  }

  expect_failures = [var.n8n_license_key]
}

run "rejects_empty_license_cert_secret_ref_name" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = "", key = "cert" }
  }

  expect_failures = [var.n8n_license_cert_secret_ref]
}

run "rejects_invalid_license_cert_secret_ref_name" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = "N8n_License_Cert", key = "cert" }
  }

  expect_failures = [var.n8n_license_cert_secret_ref]
}

run "rejects_overlong_license_cert_secret_ref_name" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = join(".", [for i in range(4) : join("", [for j in range(63) : "a"])]), key = "cert" }
  }

  expect_failures = [var.n8n_license_cert_secret_ref]
}

run "rejects_whitespace_license_cert_secret_ref_key" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = "platform-n8n-license-cert", key = " " }
  }

  expect_failures = [var.n8n_license_cert_secret_ref]
}

run "rejects_invalid_license_cert_secret_ref_key" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = "platform-n8n-license-cert", key = "bad/key" }
  }

  expect_failures = [var.n8n_license_cert_secret_ref]
}

run "rejects_dot_license_cert_secret_ref_key" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = "platform-n8n-license-cert", key = "." }
  }

  expect_failures = [var.n8n_license_cert_secret_ref]
}

# Kubernetes (IsConfigMapKey) rejects any Secret key starting with "..",
# including ".." itself.
run "rejects_double_dot_prefixed_license_cert_secret_ref_key" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = "platform-n8n-license-cert", key = "..cert" }
  }

  expect_failures = [var.n8n_license_cert_secret_ref]
}

run "rejects_overlong_license_cert_secret_ref_key" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = "platform-n8n-license-cert", key = join("", [for i in range(254) : "k"]) }
  }

  expect_failures = [var.n8n_license_cert_secret_ref]
}

run "accepts_boundary_license_cert_secret_ref_key" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = "platform-n8n-license-cert", key = ".${join("", [for i in range(252) : "k"])}" }
  }

  assert {
    condition     = length(local.n8n_license_cert_env.N8N_LICENSE_CERT.secretKeyRef.key) == 253
    error_message = "A 253-character key with a single leading '.' is a valid Secret key and must pass validation."
  }
}

run "accepts_dotted_license_cert_secret_ref_name_and_key" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = "platform.n8n-license-cert", key = "license.cert_v2" }
  }

  assert {
    condition     = local.n8n_license_cert_env.N8N_LICENSE_CERT.secretKeyRef.name == "platform.n8n-license-cert" && local.n8n_license_cert_env.N8N_LICENSE_CERT.secretKeyRef.key == "license.cert_v2"
    error_message = "A dotted DNS-1123 Secret name and a key using '.', '_' and '-' must pass validation and reach the N8N_LICENSE_CERT secretKeyRef unchanged."
  }
}

run "encryption_key_secret_ref_creates_no_managed_secret_or_random_password" {
  command = plan

  variables {
    n8n_encryption_key_secret_ref = { name = "platform-n8n-encryption", key = "N8N_ENCRYPTION_KEY" }
  }

  assert {
    condition     = length(kubernetes_secret.n8n_encryption_key) == 0
    error_message = "kubernetes_secret.n8n_encryption_key must not exist when n8n_encryption_key_secret_ref is set."
  }

  assert {
    condition     = length(random_password.n8n_encryption_key) == 0
    error_message = "random_password.n8n_encryption_key must not be generated when n8n_encryption_key_secret_ref is set."
  }

  assert {
    condition     = local.n8n_encryption_key == null
    error_message = "local.n8n_encryption_key must be null when n8n_encryption_key_secret_ref is set — Terraform never reads the caller-managed Secret's value."
  }

  assert {
    condition     = local.n8n_encryption_secret_name == "platform-n8n-encryption"
    error_message = "local.n8n_encryption_secret_name must reflect n8n_encryption_key_secret_ref when set."
  }
}

run "postgres_password_secret_ref_creates_no_managed_secret_and_helm_matches" {
  command = plan

  variables {
    create_database              = false
    postgres_external_host       = "external-pg.example.com"
    postgres_external_username   = "n8n"
    postgres_external_password   = null
    postgres_password_secret_ref = { name = "platform-n8n-db-password", key = "pgpass" }
  }

  assert {
    condition     = length(kubernetes_secret.n8n_db) == 0
    error_message = "kubernetes_secret.n8n_db must not exist when postgres_password_secret_ref is set."
  }

  assert {
    condition     = local.postgres_password_secret_name == "platform-n8n-db-password" && local.postgres_password_secret_key == "pgpass"
    error_message = "local.postgres_password_secret_name/_key must reflect postgres_password_secret_ref when set."
  }

  assert {
    condition     = local.postgres_connection.password == null
    error_message = "local.postgres_connection.password must be null when postgres_password_secret_ref is set — Terraform never reads the caller-managed Secret's value."
  }
}

run "redis_password_secret_ref_creates_no_managed_secret_and_helm_matches" {
  command = plan

  variables {
    create_redis              = false
    redis_external_host       = "external-redis.example.com"
    redis_password_secret_ref = { name = "platform-n8n-redis-password", key = "redispass" }
  }

  assert {
    condition     = length(kubernetes_secret.n8n_redis) == 0
    error_message = "kubernetes_secret.n8n_redis must not exist when redis_password_secret_ref is set and no username is configured."
  }

  assert {
    condition     = local.redis_password_secret_name == "platform-n8n-redis-password" && local.redis_password_secret_key == "redispass"
    error_message = "local.redis_password_secret_name/_key must reflect redis_password_secret_ref when set."
  }

  assert {
    condition     = local.redis_connection.password == null
    error_message = "local.redis_connection.password must be null when redis_password_secret_ref is set — Terraform never reads the caller-managed Secret's value."
  }

  assert {
    condition     = local.redis_password_present == true
    error_message = "local.redis_password_present must stay true when redis_password_secret_ref is set, so the TriggerAuthentication and Helm redis.passwordSecret block still render."
  }

  assert {
    condition     = strcontains(local.keda_trigger_authentication_yaml, "platform-n8n-redis-password") && strcontains(local.keda_trigger_authentication_yaml, "redispass")
    error_message = "The KEDA TriggerAuthentication manifest must reference the caller-managed Redis Secret's name and key when redis_password_secret_ref is set."
  }
}

run "redis_password_secret_ref_with_username_still_creates_secret_for_username" {
  command = plan

  variables {
    create_redis              = false
    redis_external_host       = "external-redis.example.com"
    redis_external_username   = "n8n_app"
    redis_password_secret_ref = { name = "platform-n8n-redis-password", key = "redispass" }
  }

  assert {
    condition     = length(kubernetes_secret.n8n_redis) == 1
    error_message = "kubernetes_secret.n8n_redis must still exist to carry the username when redis_password_secret_ref is set alongside redis_external_username."
  }

  assert {
    condition     = kubernetes_secret.n8n_redis[0].data.username == "n8n_app" && !contains(keys(kubernetes_secret.n8n_redis[0].data), "password")
    error_message = "kubernetes_secret.n8n_redis must carry only the username when the password comes from a caller-managed Secret reference."
  }

  assert {
    condition     = strcontains(local.keda_trigger_authentication_yaml, "platform-n8n-redis-password")
    error_message = "The KEDA TriggerAuthentication manifest's password entry must still reference the caller-managed Redis Secret even when a module-managed Secret exists for the username."
  }
}

# ── Optional Redis queue metrics exporter (port-aws-040-enhancements section 9) ──

run "redis_exporter_disabled_by_default_creates_no_resources" {
  command = plan

  assert {
    condition     = length(kubernetes_deployment_v1.redis_exporter) == 0 && length(kubernetes_service_v1.redis_exporter) == 0
    error_message = "No exporter Deployment or Service must exist when redis_exporter_enabled is left at its false default."
  }
}

run "redis_exporter_explicit_null_creates_no_resources" {
  command = plan

  variables {
    redis_exporter_enabled = null
  }

  assert {
    condition     = length(kubernetes_deployment_v1.redis_exporter) == 0 && length(kubernetes_service_v1.redis_exporter) == 0
    error_message = "redis_exporter_enabled is nullable = false, so an explicit null must fall back to its false default and create no exporter resources."
  }
}

run "redis_exporter_independent_of_n8n_metrics_enabled" {
  command = plan

  variables {
    n8n_metrics_enabled = true
  }

  assert {
    condition     = length(kubernetes_deployment_v1.redis_exporter) == 0
    error_message = "Setting n8n_metrics_enabled = true alone must not create a Redis exporter."
  }
}

run "redis_exporter_rejects_blank_image" {
  command = plan

  variables {
    redis_exporter_enabled = true
    redis_exporter_image   = "   "
  }

  expect_failures = [var.redis_exporter_image]
}

run "redis_exporter_rejects_whitespace_in_image" {
  command = plan

  variables {
    redis_exporter_enabled = true
    redis_exporter_image   = "oliver006/redis_exporter: v1.90.0"
  }

  expect_failures = [var.redis_exporter_image]
}

run "redis_exporter_observes_managed_azure_redis" {
  command = plan

  variables {
    redis_exporter_enabled = true
  }

  assert {
    condition     = length(kubernetes_deployment_v1.redis_exporter) == 1 && length(kubernetes_service_v1.redis_exporter) == 1
    error_message = "Exactly one exporter Deployment and Service must be created when redis_exporter_enabled = true."
  }

  assert {
    condition = (
      tostring(kubernetes_deployment_v1.redis_exporter[0].spec[0].replicas) == "1" &&
      kubernetes_deployment_v1.redis_exporter[0].spec[0].strategy[0].type == "Recreate"
    )
    error_message = "The exporter Deployment must run exactly one Recreate-strategy replica."
  }

  assert {
    condition = (
      kubernetes_service_v1.redis_exporter[0].spec[0].port[0].port == 9121 &&
      kubernetes_service_v1.redis_exporter[0].spec[0].port[0].target_port == "9121"
    )
    error_message = "The exporter Service must expose internal port 9121 (ClusterIP is the provider default when spec.type is unset)."
  }

  assert {
    condition = (
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].metadata[0].annotations["prometheus.io/scrape"] == "true" &&
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].metadata[0].annotations["prometheus.io/port"] == "9121" &&
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].metadata[0].annotations["prometheus.io/path"] == "/metrics"
    )
    error_message = "The exporter pod template must carry the /metrics scrape annotations."
  }

  assert {
    condition = (
      length([
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env if env.name == "REDIS_ADDR"
      ]) == 1
    )
    error_message = "REDIS_ADDR must be rendered. Its exact value is unknown at plan time for the module-managed Redis path (host/port come from the Managed Redis resource), so the scheme/host/port contract is covered by the external-Redis runs below, which use known values."
  }

  assert {
    condition = (
      [
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env.value if env.name == "REDIS_EXPORTER_CHECK_SINGLE_KEYS"
      ][0] == "db0=bull:jobs:wait,db0=bull:jobs:active"
    )
    error_message = "The exporter's observed queue keys must equal KEDA's waiting and active list names."
  }

  assert {
    condition = (
      length([
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env if env.name == "REDIS_USER"
      ]) == 0
    )
    error_message = "REDIS_USER must be omitted on the module-managed Azure Managed Redis path, which has no username concept."
  }

  assert {
    condition = (
      [
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env if env.name == "REDIS_PASSWORD"
      ][0].value_from[0].secret_key_ref[0].name == local.redis_password_secret_name &&
      [
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env if env.name == "REDIS_PASSWORD"
      ][0].value_from[0].secret_key_ref[0].key == local.redis_password_secret_key
    )
    error_message = "REDIS_PASSWORD must reference the same Secret name/key n8n's redis.passwordSecret chart value uses."
  }

  assert {
    condition = (
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].security_context[0].allow_privilege_escalation == false &&
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].security_context[0].read_only_root_filesystem == true &&
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].security_context[0].run_as_non_root == true &&
      tostring(kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].security_context[0].run_as_user) == "59000" &&
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].security_context[0].capabilities[0].drop == tolist(["ALL"])
    )
    error_message = "The exporter container must run non-root UID 59000 with a read-only root filesystem, no privilege escalation, and all capabilities dropped."
  }

  assert {
    condition = (
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].resources[0].requests["cpu"] == "10m" &&
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].resources[0].requests["memory"] == "32Mi" &&
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].resources[0].limits["memory"] == "64Mi"
    )
    error_message = "The exporter must request 10m CPU / 32Mi memory and cap memory at 64Mi."
  }

  assert {
    condition = (
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].liveness_probe[0].http_get[0].path == "/health" &&
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].liveness_probe[0].http_get[0].port == "9121" &&
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].readiness_probe[0].http_get[0].path == "/health" &&
      kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].readiness_probe[0].http_get[0].port == "9121"
    )
    error_message = "Both probes must use Redis-independent /health on port 9121 so a hanging Redis connection cannot make the exporter unready or restart it."
  }

  assert {
    condition = one([
      for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
      env.value if env.name == "REDIS_EXPORTER_CONNECTION_TIMEOUT"
    ]) == "3s"
    error_message = "Redis I/O must time out after 3s instead of the exporter's 15s default, leaving room within the default 10s Prometheus scrape timeout."
  }

  assert {
    condition     = length(helm_release.n8n) > 0
    error_message = "Enabling the exporter must not remove or block the n8n Helm release."
  }
}

run "redis_exporter_observes_external_authenticated_redis_with_acl_and_caller_secret" {
  command = plan

  variables {
    create_redis               = false
    redis_external_host        = "external-redis.example.com"
    redis_external_tls_enabled = true
    redis_external_username    = "n8n_app"
    redis_password_secret_ref  = { name = "platform-n8n-redis-password", key = "redispass" }
    redis_exporter_enabled     = true
  }

  assert {
    condition = (
      [
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env.value if env.name == "REDIS_ADDR"
      ][0] == "rediss://external-redis.example.com:6380"
    )
    error_message = "REDIS_ADDR must use the external host/port with the rediss scheme when TLS is enabled."
  }

  assert {
    condition = (
      [
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env.value if env.name == "REDIS_USER"
      ][0] == "n8n_app"
    )
    error_message = "REDIS_USER must carry the external ACL username."
  }

  assert {
    condition = (
      [
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env if env.name == "REDIS_PASSWORD"
      ][0].value_from[0].secret_key_ref[0].name == "platform-n8n-redis-password" &&
      [
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env if env.name == "REDIS_PASSWORD"
      ][0].value_from[0].secret_key_ref[0].key == "redispass"
    )
    error_message = "REDIS_PASSWORD must reference the caller-managed Secret name/key exactly, without reading its value."
  }

  assert {
    condition     = length(kubernetes_secret.n8n_redis) == 1 && length(kubernetes_secret.n8n_redis[0].data) == 1
    error_message = "No duplicate password Secret may be created for the exporter; only the username-only module-managed Secret exists."
  }
}

run "redis_exporter_observes_unauthenticated_external_redis" {
  command = plan

  variables {
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    redis_external_port        = 6379
    redis_external_tls_enabled = false
    redis_exporter_enabled     = true
  }

  assert {
    condition = (
      [
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env.value if env.name == "REDIS_ADDR"
      ][0] == "redis://redis.external.example.com:6379"
    )
    error_message = "REDIS_ADDR must use the plain redis scheme when TLS is disabled."
  }

  assert {
    condition = (
      length([
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env if env.name == "REDIS_USER"
      ]) == 0 &&
      length([
        for env in kubernetes_deployment_v1.redis_exporter[0].spec[0].template[0].spec[0].container[0].env :
        env if env.name == "REDIS_PASSWORD"
      ]) == 0
    )
    error_message = "An unauthenticated external Redis endpoint must omit both REDIS_USER and REDIS_PASSWORD."
  }
}

run "redis_exporter_targets_caller_managed_namespace_and_aks_without_duplicating_infrastructure" {
  command = plan

  variables {
    redis_exporter_enabled                       = true
    create_namespace                             = false
    n8n_namespace                                = "platform-n8n"
    create_aks                                   = false
    create_ingress                               = false
    existing_aks_cluster_name                    = "platform-aks"
    existing_aks_resource_group_name             = "platform-rg"
    existing_aks_cluster_prerequisites_confirmed = true
  }

  assert {
    condition     = length(kubernetes_namespace.n8n) == 0
    error_message = "The exporter must not cause the module to create a namespace when create_namespace = false."
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.n8n) == 0
    error_message = "The exporter must not cause the module to create an AKS cluster when create_aks = false."
  }

  assert {
    condition     = kubernetes_deployment_v1.redis_exporter[0].metadata[0].namespace == "platform-n8n"
    error_message = "The exporter must target the effective (caller-managed) namespace."
  }
}

run "redis_exporter_cpu_demand_counted_only_when_enabled" {
  command = plan

  variables {
    redis_exporter_enabled = false
  }

  assert {
    condition     = local.n8n_cpu_request_millis.redis_exporter == 0
    error_message = "A disabled exporter must contribute zero modeled CPU demand."
  }
}

run "redis_exporter_cpu_demand_increases_by_exactly_its_request" {
  command = plan

  variables {
    redis_exporter_enabled = true
  }

  assert {
    condition     = local.n8n_cpu_request_millis.redis_exporter == 10
    error_message = "Enabling the exporter must add exactly its 10m CPU request to modeled demand."
  }

  assert {
    condition = (
      local.n8n_peak_cpu_request_millis == (
        local.n8n_main_hpa_effective_max_replicas * (local.n8n_cpu_request_millis.main + local.n8n_main_task_runner_cpu_millis) +
        var.n8n_worker_keda_max_replicas * (local.n8n_cpu_request_millis.worker + local.n8n_cpu_request_millis.task_runner) +
        var.n8n_webhook_hpa_max_replicas * local.n8n_cpu_request_millis.webhook +
        10
      )
    )
    error_message = "Modeled peak CPU demand must equal the existing formula plus the exporter's flat 10m request."
  }
}

# ── Worker pools (n8n_worker_pools) ──────────────────────────────────────────
# helm_release.n8n[0].values is unknown at plan time, so these assert against
# local.n8n_worker_groups, the list the chart's queueMode.workerGroups is built
# from, the same way the rest of this file tests chart wiring it cannot reach
# directly.
#
# Every run that declares a pool also pins n8n_chart_version to a prerelease
# and n8n_image_tag to 2.39.0. The module's default chart predates
# queueMode.workerGroups and the precondition on helm_release.n8n fails the
# plan on that pairing (tested separately below), and the module's default
# n8n_image_tag (null) runs the preview chart's floating stable tag, which the
# plan cannot check against the pool floor, so it fails the n8n_image_tag
# validation on every other run in this section (also tested separately
# below). A prerelease chart is the honest pin: at the time of
# writing the only chart that renders pools is a preview build from
# n8n-io/n8n-hosting#189, and the guard takes a prerelease at the caller's
# word rather than comparing it against a release that does not exist yet.

run "worker_pools_default_to_none" {
  command = plan

  assert {
    condition     = length(local.n8n_worker_groups) == 0
    error_message = "n8n_worker_pools must default to empty so an untouched deployment renders no workerGroups and sees no diff"
  }
}

run "worker_pools_map_each_pool_to_its_own_queue" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    # Pools count against the node pool budget like any other autoscaler, so
    # the capacity check warns when their ceilings outgrow it. These runs are
    # about the mapping, not the sizing, so give them room rather than let an
    # unrelated advisory fail them.
    aks_node_count_max = 20

    n8n_worker_pools = [
      { name = "gpu" },
      { name = "sec-team" },
    ]
  }

  # poolName is what becomes N8N_WORKER_POOL_NAME, which moves the pod off the
  # default `jobs` queue and onto `jobs-<poolName>`. name is the Deployment
  # suffix. They are deliberately the same value, so a pool cannot end up with
  # a Deployment named after one queue and pods consuming another.
  assert {
    condition = (
      length(local.n8n_worker_groups) == 2 &&
      local.n8n_worker_groups[0].name == "gpu" &&
      local.n8n_worker_groups[0].poolName == "gpu" &&
      local.n8n_worker_groups[1].name == "sec-team" &&
      local.n8n_worker_groups[1].poolName == "sec-team"
    )
    error_message = "each n8n_worker_pools entry must render one worker group whose poolName matches its name"
  }
}

# Every per-pool sizing attribute is optional and falls back to the
# module-wide worker setting. A pool that overrides nothing must be sized
# exactly like the chart's own workers, or the pools quietly get different
# resources than the deployment they sit beside. With n8n_worker_concurrency
# null (default), a pool without its own concurrency renders no
# --concurrency flag, same as the default worker.
run "worker_pools_inherit_module_wide_worker_sizing" {
  command = plan

  variables {
    n8n_chart_version  = "2.0.0-preview.workerpools.1"
    n8n_image_tag      = "3.4.1"
    aks_node_count_max = 20

    n8n_worker_pools = [{ name = "gpu" }]
  }

  assert {
    condition = (
      local.n8n_worker_groups[0].concurrency == null &&
      local.n8n_worker_groups[0].resources.requests.cpu == var.n8n_worker_cpu_request &&
      local.n8n_worker_groups[0].resources.requests.memory == var.n8n_worker_memory_request &&
      local.n8n_worker_groups[0].resources.limits.cpu == var.n8n_worker_cpu_limit &&
      local.n8n_worker_groups[0].resources.limits.memory == var.n8n_worker_memory_limit
    )
    error_message = "a pool that overrides no sizing must render no --concurrency flag and inherit the module-wide n8n_worker_* resources"
  }
}

run "worker_pools_inherit_module_wide_worker_concurrency" {
  command = plan

  variables {
    n8n_chart_version               = "2.0.0-preview.workerpools.1"
    n8n_image_tag                   = "3.4.1"
    aks_node_count_max              = 20
    n8n_worker_concurrency          = 6
    n8n_execution_concurrency_limit = -1

    n8n_worker_pools = [{ name = "gpu" }, { name = "sec", concurrency = 2 }]
  }

  assert {
    condition = (
      local.n8n_worker_groups[0].concurrency == 6 &&
      local.n8n_worker_groups[1].concurrency == 2
    )
    error_message = "a pool without its own concurrency must inherit n8n_worker_concurrency; a pool override must win"
  }
}

run "worker_pools_per_pool_sizing_overrides_the_module_default" {
  command = plan

  variables {
    n8n_chart_version  = "2.0.0-preview.workerpools.1"
    n8n_image_tag      = "3.4.1"
    aks_node_count_max = 20

    n8n_worker_pools = [{
      name           = "gpu"
      concurrency    = 3
      cpu_request    = "2"
      cpu_limit      = "4"
      memory_request = "8Gi"
      memory_limit   = "16Gi"
    }]
  }

  assert {
    condition = (
      local.n8n_worker_groups[0].concurrency == 3 &&
      local.n8n_worker_groups[0].resources.requests.cpu == "2" &&
      local.n8n_worker_groups[0].resources.requests.memory == "8Gi" &&
      local.n8n_worker_groups[0].resources.limits.cpu == "4" &&
      local.n8n_worker_groups[0].resources.limits.memory == "16Gi"
    )
    error_message = "per-pool sizing must win over the module-wide n8n_worker_* defaults"
  }
}

# Each pool gets a scaler on its own backlog. The chart's default worker
# ScaledObject only watches `<prefix>:jobs:*` and cannot see a pool's queue, so
# without these bounds a pool would sit at a fixed replica count.
run "worker_pools_carry_their_own_keda_bounds" {
  command = plan

  variables {
    n8n_chart_version  = "2.0.0-preview.workerpools.1"
    n8n_image_tag      = "3.4.1"
    aks_node_count_max = 20

    n8n_worker_pools = [
      { name = "gpu", min_replicas = 2, max_replicas = 8 },
      { name = "itop" },
    ]
  }

  assert {
    condition = (
      local.n8n_worker_groups[0].keda.minReplicaCount == 2 &&
      local.n8n_worker_groups[0].keda.maxReplicaCount == 8 &&
      local.n8n_worker_groups[1].keda.minReplicaCount == 1 &&
      local.n8n_worker_groups[1].keda.maxReplicaCount == 5 &&
      local.n8n_worker_groups[1].keda.jobsPerReplica == var.n8n_worker_keda_jobs_per_replica
    )
    error_message = "each pool must carry its own KEDA bounds, defaulting to 1/5 and inheriting n8n_worker_keda_jobs_per_replica"
  }
}

# KEDA scales a ScaledObject to zero natively, so a floor of 0 is legitimate
# here for the same reason it is on n8n_worker_keda_min_replicas.
run "worker_pools_min_replicas_accepts_zero" {
  command = plan

  variables {
    n8n_chart_version  = "2.0.0-preview.workerpools.1"
    n8n_image_tag      = "3.4.1"
    aks_node_count_max = 20

    n8n_worker_pools = [{ name = "itop", min_replicas = 0, max_replicas = 3 }]
  }

  assert {
    condition     = local.n8n_worker_groups[0].keda.minReplicaCount == 0
    error_message = "n8n_worker_pools must accept min_replicas = 0: a pool parked at zero is the documented scale-to-zero shape"
  }
}

run "worker_pools_extra_env_reaches_only_that_pool" {
  command = plan

  variables {
    n8n_chart_version  = "2.0.0-preview.workerpools.1"
    n8n_image_tag      = "3.4.1"
    aks_node_count_max = 20

    n8n_worker_pools = [
      { name = "gpu", extra_env = [{ name = "CUDA_VISIBLE_DEVICES", value = "0" }] },
      { name = "itop" },
    ]
  }

  assert {
    condition = (
      length(local.n8n_worker_groups[0].extraEnv) == 1 &&
      local.n8n_worker_groups[0].extraEnv[0].name == "CUDA_VISIBLE_DEVICES" &&
      length(local.n8n_worker_groups[1].extraEnv) == 0
    )
    error_message = "per-pool extra_env must land on that pool's workers only"
  }
}

# n8n validates the same pattern at worker startup, but only logs a warning and
# then starts the worker on the default queue, so a rejected name here is the
# difference between a plan error and a Ready pod serving the wrong jobs.
run "worker_pools_reject_an_uppercase_name" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "ITop" }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_an_underscore_in_a_name" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "sec_team" }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_an_overlong_name" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "p${join("", [for i in range(63) : "a"])}" }]
  }

  expect_failures = [var.n8n_worker_pools]
}

# A pool named "default" would listen on a queue literally called
# `jobs-default`, which is not the unlabelled default `jobs` queue the chart's
# own worker deployment serves.
run "worker_pools_reject_the_name_default" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "default" }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_duplicate_names" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu" }, { name = "gpu" }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_min_replicas_above_max_replicas" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu", min_replicas = 6, max_replicas = 2 }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_a_fractional_replica_bound" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu", min_replicas = 1.5 }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_max_replicas_of_zero" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu", min_replicas = 0, max_replicas = 0 }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_concurrency_below_one" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu", concurrency = 0 }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_concurrency_with_execution_concurrency_limit" {
  command = plan

  variables {
    n8n_chart_version               = "2.0.0-preview.workerpools.1"
    n8n_image_tag                   = "3.4.1"
    n8n_execution_concurrency_limit = 50
    n8n_worker_pools                = [{ name = "gpu", concurrency = 5 }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_concurrency_plans_with_default_execution_concurrency_limit" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu", concurrency = 5 }]
  }

  assert {
    condition     = local.n8n_worker_groups[0].concurrency == 5
    error_message = "a pool's own concurrency must plan when n8n_execution_concurrency_limit keeps its -1 default"
  }
}

run "worker_pools_null_concurrency_plans_with_execution_concurrency_limit" {
  command = plan

  variables {
    n8n_chart_version               = "2.0.0-preview.workerpools.1"
    n8n_image_tag                   = "3.4.1"
    n8n_execution_concurrency_limit = 50
    n8n_worker_pools                = [{ name = "gpu" }]
  }

  assert {
    condition     = local.n8n_worker_groups[0].concurrency == null
    error_message = "a pool without its own concurrency must still plan when n8n_execution_concurrency_limit is set"
  }
}

# N8N_WORKER_POOL_NAME is set from the pool's own name. Letting extra_env
# override it would put the pod on a queue this module never built a scaler for.
run "worker_pools_reject_extra_env_overriding_the_pool_name" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools = [{
      name      = "gpu"
      extra_env = [{ name = "N8N_WORKER_POOL_NAME", value = "somewhere-else" }]
    }]
  }

  expect_failures = [var.n8n_worker_pools]
}

# N8N_AVAILABLE_BINARY_DATA_MODES is in local.n8n_deprecated_env_names, not
# local.n8n_managed_env_names; each run sets only that name, so a failure
# proves the dedicated deprecated-name validation fires.
run "extra_env_rejects_deprecated_binary_data_modes" {
  command = plan

  variables {
    n8n_extra_env = [{ name = "N8N_AVAILABLE_BINARY_DATA_MODES", value = "filesystem,s3" }]
  }

  expect_failures = [var.n8n_extra_env]
}

run "worker_extra_env_rejects_deprecated_binary_data_modes" {
  command = plan

  variables {
    n8n_worker_extra_env = [{ name = "N8N_AVAILABLE_BINARY_DATA_MODES", value = "filesystem,s3" }]
  }

  expect_failures = [var.n8n_worker_extra_env]
}

run "extra_env_rejects_chart_computed_deployment_artifact" {
  command = plan

  variables {
    n8n_extra_env = [{ name = "N8N_DEPLOYMENT_ARTIFACT", value = "custom" }]
  }

  expect_failures = [var.n8n_extra_env]
}

run "worker_extra_env_rejects_chart_computed_deployment_artifact" {
  command = plan

  variables {
    n8n_worker_extra_env = [{ name = "N8N_DEPLOYMENT_ARTIFACT", value = "custom" }]
  }

  expect_failures = [var.n8n_worker_extra_env]
}

run "worker_pools_reject_deprecated_binary_data_modes" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools = [{
      name      = "gpu"
      extra_env = [{ name = "N8N_AVAILABLE_BINARY_DATA_MODES", value = "filesystem,s3" }]
    }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_extra_env_overriding_a_module_managed_variable" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools = [{
      name      = "gpu"
      extra_env = [{ name = "N8N_ENCRYPTION_KEY", value = "nope" }]
    }]
  }

  expect_failures = [var.n8n_worker_pools]
}

# Same guard as extra_env_rejects_graceful_shutdown_timeout_name, on the
# per-pool input. The pool validation reads the same
# local.n8n_managed_env_names, so this pins that it keeps doing so.
run "worker_pools_reject_extra_env_setting_graceful_shutdown_timeout" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools = [{
      name      = "gpu"
      extra_env = [{ name = "N8N_GRACEFUL_SHUTDOWN_TIMEOUT", value = "120" }]
    }]
  }

  expect_failures = [var.n8n_worker_pools]
}

# ── Worker pools in the node-capacity model ──────────────────────────────────
# Every pool is a fourth claim on the same nodes, independent of the default
# worker deployment's own KEDA ceiling. These pin the arithmetic so
# check.autoscaling_maxima_fit_aks_capacity cannot go quiet as pools are added.

run "capacity_model_ignores_pools_when_none_are_declared" {
  command = plan

  assert {
    condition     = local.n8n_pool_peak_cpu_request_millis == 0
    error_message = "with no pools declared the pool term must be 0, leaving the model exactly as it was"
  }
}

run "capacity_model_counts_each_pool_at_its_ceiling" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"

    # Room for the pools, so this pins the arithmetic rather than tripping the
    # advisory the arithmetic feeds.
    aks_node_count_max = 20

    n8n_worker_pools = [
      # 4 x (1000m explicit + 200m task runner sidecar) = 4800m
      { name = "gpu", min_replicas = 1, max_replicas = 4, cpu_request = "1" },
      # 3 x (500m inherited + 200m) = 2100m
      { name = "secteam", min_replicas = 1, max_replicas = 3 },
      # 3 x (500m inherited + 200m) = 2100m. min_replicas 0 is irrelevant here:
      # the model is about ceilings, and a parked pool can still reach its max.
      { name = "itop", min_replicas = 0, max_replicas = 3 },
    ]
  }

  assert {
    condition     = local.n8n_pool_peak_cpu_request_millis == 9000
    error_message = "pool peak is ${local.n8n_pool_peak_cpu_request_millis}m, expected 4800 + 2100 + 2100 = 9000m"
  }

  # Pool pods render from the chart's shared worker pod template, so each one
  # carries the task runner sidecar the default worker pods carry. This run
  # pins the 1.11.0-based preview chart (pools need it), which is not on the
  # worker-only-runner list, so main keeps its 200m sidecar allowance: the
  # no-pools total is main 6 x 1200m + worker 10 x 700m + webhook 8 x 300m
  # = 16600m at this module's own defaults.
  assert {
    condition     = local.n8n_peak_cpu_request_millis == 16600 + 9000
    error_message = "total peak is ${local.n8n_peak_cpu_request_millis}m, expected the no-pools 16600m (preview chart keeps the main sidecar) plus 9000m of pools"
  }
}

# The main-sidecar allowance is version-gated the same way terraform-aws-n8n's
# n8n_chart_has_worker_only_runners is: only charts verified to place runners
# on workers alone drop it. Every other version (older, preview, future) keeps
# the conservative 200m per main replica.
run "capacity_model_drops_main_runner_on_the_default_chart" {
  command = plan

  assert {
    condition     = var.n8n_chart_version == "2.0.0" && local.n8n_chart_has_worker_only_runners && local.n8n_peak_cpu_request_millis == 15400
    error_message = "The default chart 2.0.0 must count runners only on workers: 15400m at default ceilings, got ${local.n8n_peak_cpu_request_millis}m."
  }
}

# 1.12.0-1.16.0 are no longer constructible n8n_chart_version pins (chart
# major 2 or higher is required); their historical verified-list entries in
# local.n8n_chart_has_worker_only_runners (scaling.tf) stay for the record,
# but the only way left to exercise an *unverified* chart's conservative
# fallback is the prerelease and mirror runs below.

# A numbered chart below major 2 is rejected outright (n8n_chart_version's
# own validation), so "an older chart keeps the conservative main-sidecar
# allowance" can no longer be constructed as a passing scenario; this now
# asserts the rejection itself. capacity_model_keeps_main_runner_on_a_preview_chart
# below covers the still-reachable "unverified chart" conservative-allowance case.
run "rejects_a_pre_chart_2_numbered_version" {
  command = plan

  variables {
    n8n_image_tag     = "3.4.1"
    n8n_chart_version = "1.11.0"
  }

  expect_failures = [var.n8n_chart_version]
}

# A mirror can serve a rebuilt chart under a verified version number, so the
# shortcut needs the upstream repository too. Same rule and expected total as
# terraform-aws-n8n's custom_chart_keeps_conservative_runner_accounting.
run "capacity_model_keeps_main_runner_on_a_mirrored_chart" {
  command = plan

  variables {
    n8n_image_tag        = "3.4.1"
    n8n_chart_repository = "oci://mirror.example.com/n8n-helm-chart"
  }

  assert {
    condition     = var.n8n_chart_version == "2.0.0" && !local.n8n_chart_has_worker_only_runners && local.n8n_peak_cpu_request_millis == 16600
    error_message = "A mirrored chart at a verified version must keep the main-sidecar allowance: 16600m expected, got ${local.n8n_peak_cpu_request_millis}m."
  }
}

run "capacity_model_keeps_main_runner_on_a_preview_chart" {
  command = plan

  variables {
    n8n_image_tag     = "3.4.1"
    n8n_chart_version = "2.1.0-rc.1"
  }

  assert {
    condition     = !local.n8n_chart_has_worker_only_runners
    error_message = "A prerelease chart is not on the verified list and must keep the conservative main-sidecar allowance."
  }
}

# A pool quantity the capacity model cannot read is now rejected outright, so it
# never reaches the model. That is the stronger outcome: an unreadable quantity
# drops n8n_pool_cpu_request_millis, which collapses the peak figure and lets
# check.autoscaling_maxima_fit_aks_capacity pass vacuously for main, worker and
# webhook as well, not only for the pool carrying it. Failing at plan with a
# message beats silently disabling the check for the whole release.
run "worker_pools_reject_a_cpu_quantity_the_capacity_model_cannot_read" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu", cpu_request = "1Ki" }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_a_memory_quantity_the_capacity_model_cannot_read" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu", memory_request = "2GB" }]
  }

  expect_failures = [var.n8n_worker_pools]
}

# The module-wide quantity a pool inherits when it overrides nothing is
# rejected by its own validation, before the capacity model is reached.
run "module_wide_cpu_request_rejects_an_unparseable_quantity_a_pool_would_inherit" {
  command = plan

  variables {
    n8n_chart_version      = "2.0.0-preview.workerpools.1"
    n8n_image_tag          = "3.4.1"
    n8n_worker_cpu_request = "not-a-quantity"
    n8n_worker_pools       = [{ name = "gpu" }]
  }

  expect_failures = [var.n8n_worker_cpu_request]
}

# Every pool's scaler has to carry the same Redis TLS flag and the same
# TriggerAuthentication reference the default worker's own triggers carry
# (n8n.tf). The chart builds a pool's two Redis triggers from the queue name
# itself and exposes keda.triggerMetadata and keda.authenticationRef as the
# two places to reach them. Without enableTLS a pool's ScaledObject opens a
# plaintext connection to a TLS-only endpoint: KEDA hangs, the ScaledObject
# goes READY=False, and the pool sits at min_replicas with nothing crashing
# to announce it. That failure is invisible to a plan, which is why it is
# asserted here against the worker group list worker-pools.tf builds.
run "worker_pools_reuse_the_default_worker_keda_authentication" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"

    # create_redis defaults to true, and the module-managed Azure Managed
    # Redis instance is always TLS-enabled and always has a generated access
    # key, so this exercises the TLS+AUTH path with no extra Redis variables.
    n8n_worker_pools = [
      { name = "gpu", min_replicas = 1, max_replicas = 4 },
      { name = "itop", min_replicas = 0, max_replicas = 3 },
    ]
  }

  assert {
    condition = alltrue([
      for g in local.n8n_worker_groups :
      g.keda.triggerMetadata == { enableTLS = "true" }
    ])
    error_message = "the module-managed Redis instance is always TLS-enabled, so every pool's keda.triggerMetadata must be exactly { enableTLS = \"true\" }: no passwordFromEnv or username, which belong in the TriggerAuthentication"
  }

  assert {
    condition = alltrue([
      for g in local.n8n_worker_groups :
      g.keda.authenticationRef.name == local.n8n_redis_keda_auth_name
    ])
    error_message = "every pool's keda.authenticationRef must name the module's shared TriggerAuthentication (kubectl_manifest.keda_trigger_authentication), the same CR the default worker's triggers reference in n8n.tf"
  }
}

# The no-TLS, no-auth external path: enableTLS is still rendered ("false"),
# exactly as the default worker's triggers render it, and authenticationRef
# is omitted entirely. Not "" as n8n.tf sends for the default worker: the
# chart schema puts minLength 1 on workerGroups[].keda.authenticationRef.name
# (top-level keda is unvalidated), and Helm checks the schema before the
# template's `and` guard runs, so an empty name fails the render.
run "worker_pools_render_enable_tls_false_and_no_auth_ref_without_tls" {
  command = plan

  variables {
    n8n_chart_version          = "2.0.0-preview.workerpools.1"
    n8n_image_tag              = "3.4.1"
    create_redis               = false
    redis_external_host        = "external-redis.example.com"
    redis_external_tls_enabled = false

    n8n_worker_pools = [{ name = "gpu", min_replicas = 1, max_replicas = 4 }]
  }

  assert {
    condition     = local.n8n_worker_groups[0].keda.triggerMetadata == { enableTLS = "false" }
    error_message = "without TLS a pool's triggerMetadata must still carry enableTLS = \"false\", matching the default worker's trigger, not an empty map"
  }

  assert {
    condition     = !contains(keys(local.n8n_worker_groups[0].keda), "authenticationRef")
    error_message = "without a Redis password or username a pool's keda block must omit authenticationRef entirely; an empty name fails the chart schema's minLength 1"
  }
}

# External Redis with a username and password: the TriggerAuthentication
# carries both, and the pool references it by name instead of leaking the
# username into ScaledObject metadata.
run "worker_pools_keep_redis_username_out_of_scaler_metadata" {
  command = plan

  variables {
    n8n_chart_version          = "2.0.0-preview.workerpools.1"
    n8n_image_tag              = "3.4.1"
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "external-redis.example.com"
    redis_external_tls_enabled = true
    redis_external_username    = "n8n-queue"
    redis_external_password    = "not-a-real-password"

    n8n_worker_pools = [{ name = "gpu", min_replicas = 1, max_replicas = 4 }]
  }

  # Makes helm_release.n8n[0].values plan-known so the rendered-values
  # cross-check below can decode it.
  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition     = local.n8n_worker_groups[0].keda.triggerMetadata == { enableTLS = "true" }
    error_message = "a pool's triggerMetadata must never carry username or passwordFromEnv; credentials flow through the TriggerAuthentication only"
  }

  assert {
    condition     = local.n8n_worker_groups[0].keda.authenticationRef.name == local.n8n_redis_keda_auth_name
    error_message = "with an authenticated external Redis a pool must reference the shared TriggerAuthentication"
  }

  # Cross-check against the default worker's hand-built triggers in the
  # rendered Helm values (fully plan-known on the external-Redis path) so the
  # two scalers cannot drift apart in n8n.tf and worker-pools.tf without one
  # of them noticing.
  assert {
    condition = alltrue([
      for trigger in yamldecode(helm_release.n8n[0].values[0]).keda.worker.triggers :
      trigger.metadata.enableTLS == yamldecode(helm_release.n8n[0].values[0]).queueMode.workerGroups[0].keda.triggerMetadata.enableTLS &&
      trigger.authenticationRef.name == yamldecode(helm_release.n8n[0].values[0]).queueMode.workerGroups[0].keda.authenticationRef.name
    ])
    error_message = "a pool's enableTLS and authenticationRef.name must match the default worker's triggers exactly in the rendered Helm values"
  }
}

# The module's pool-name rule has to be at least as strict as the chart schema
# it feeds, or a name plans clean here and dies in Helm's schema validation at
# apply. KEDA names a pool's ScaledObject n8n-worker-<name> (the module fixes
# the release name to n8n) and caps that at 54 characters, which leaves 43 for
# the name. worker-pools.tf assigns the same string to both name and poolName.
run "worker_pools_reject_a_trailing_hyphen_in_a_name" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu-" }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_a_name_longer_than_the_chart_allows" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    # 44 characters: n8n-worker-<name> would be 55, one over KEDA's ScaledObject
    # cap, so the chart would fail the render at apply.
    n8n_worker_pools = [{ name = "aaaaaaaaaabbbbbbbbbbccccccccccddddddddddeeee" }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_accept_a_name_at_the_chart_ceiling" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    # Exactly 43 characters, both ends alphanumeric: n8n-worker-<name> lands
    # on KEDA's 54-character cap exactly.
    n8n_worker_pools = [{ name = "aaaaaaaaaabbbbbbbbbbccccccccccddddddddddeee" }]
  }

  assert {
    condition     = length(local.n8n_worker_groups) == 1
    error_message = "a 43-character pool name renders a 54-character ScaledObject name, which KEDA accepts, so it must be accepted here"
  }
}

# extra_env consistency: the pool list gets the same checks n8n_extra_env and
# n8n_worker_extra_env already make on theirs.
run "worker_pools_reject_a_blank_extra_env_name" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu", extra_env = [{ name = "  ", value = "x" }] }]
  }

  expect_failures = [var.n8n_worker_pools]
}

# The padded case, which is the one that actually gets past the other guards: a
# padded reserved name is not an exact match for anything in
# local.n8n_managed_env_names, so without this it would clear the
# module-managed check and the duplicate check and only fail at apply.
run "worker_pools_reject_a_whitespace_padded_extra_env_name" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools = [{
      name      = "gpu"
      extra_env = [{ name = " N8N_ENCRYPTION_KEY ", value = "x" }]
    }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_reject_duplicate_extra_env_names_within_a_pool" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools = [{
      name = "gpu"
      # Deliberately not a module-managed name: with one of those this run
      # would fail on the reserved-name rule and never reach the duplicate
      # check it exists to prove.
      extra_env = [
        { name = "GPU_DEVICE_ORDER", value = "0" },
        { name = "GPU_DEVICE_ORDER", value = "1" },
      ]
    }]
  }

  expect_failures = [var.n8n_worker_pools]
}

# Kubernetes requires C_IDENTIFIER for env var names. Without this the name is
# only rejected when the API server admits the pod template, which surfaces as
# a failed Helm release rather than as a bad input.
run "worker_pools_reject_a_non_identifier_extra_env_name" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu", extra_env = [{ name = "2FA_MODE", value = "x" }] }]
  }

  expect_failures = [var.n8n_worker_pools]
}

run "worker_pools_accept_a_conventional_extra_env_name" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools = [{
      name      = "gpu"
      extra_env = [{ name = "GPU_DEVICE_ORDER", value = "0" }]
    }]
  }

  assert {
    condition     = local.n8n_worker_groups[0].extraEnv[0].name == "GPU_DEVICE_ORDER"
    error_message = "a conventional env name must survive the new grammar check and reach the worker group"
  }
}

# ── Worker pools need a chart and an n8n that ship them ──────────────────────
# The failure both checks catch is silent everywhere else. A chart without
# queueMode.workerGroups has no additionalProperties: false on queueMode, so
# Helm accepts the key, renders nothing for it, and the release applies clean
# with N8N_WORKER_POOLS_ENABLED on and no pool behind it. The mocked helm
# provider accepts any values at all, so the plan-time suite can only test that
# the guard fires; whether pools actually rendered is what
# tests/scripts/verify-worker-pools.sh counts after a live apply.

# A hard stop, not a warning: the precondition lives on helm_release.n8n, so
# that resource is what expect_failures names.
run "worker_pools_fail_the_plan_when_the_default_chart_predates_them" {
  command = plan

  variables {
    # No n8n_chart_version: the module default, which is a numbered release
    # (2.0.0 at the time of writing) and so never passes the guard, whatever
    # the number is.
    n8n_image_tag    = "3.4.1"
    n8n_worker_pools = [{ name = "gpu" }]
  }

  expect_failures = [helm_release.n8n]
}

run "worker_pools_fail_the_plan_on_any_numbered_release" {
  command = plan

  variables {
    n8n_chart_version = "2.1.0"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu" }]
  }

  expect_failures = [helm_release.n8n]
}

# n8n-hosting's own release-please cuts numbered releases from `main`
# independently of the `preview/worker-pools` branch that actually carries
# queueMode.workerGroups, so no numbered version can be trusted as a floor: a
# release cut from `main` can never prove the feature is present, regardless of
# how high the number is.
run "worker_pools_reject_the_old_placeholder_minimum_regardless" {
  command = plan

  variables {
    n8n_chart_version = "2.2.0"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu" }]
  }

  expect_failures = [helm_release.n8n]
}

run "worker_pools_reject_any_numbered_release_no_matter_how_high" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu" }]
  }

  expect_failures = [helm_release.n8n]
}

# SemVer 2 allows a "+buildmetadata" suffix with no hyphen, and worker-pools.tf
# is written to take only a hyphenated prerelease at the caller's word for
# exactly this reason: Helm ignores build metadata when resolving a chart from
# an HTTPS repository, so "1.11.0+build.5" can resolve to plain "1.11.0", the
# exact silent no-render case the guard exists to stop. n8n_chart_version's own
# regex (variables.tf) is stricter than SemVer 2 and rejects any "+" suffix
# outright, so this module catches the case one step earlier than the chart
# guard: at the variable boundary rather than at helm_release.n8n. Either way,
# build metadata without a prerelease segment must never plan clean with pools
# declared.
run "worker_pools_reject_build_metadata_without_a_prerelease_segment" {
  command = plan

  variables {
    n8n_chart_version = "1.11.0+build.5"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu" }]
  }

  expect_failures = [var.n8n_chart_version]
}

# A prerelease is taken at the caller's word: Helm never resolves one unless it
# is named exactly, so naming one is deliberate, and it is how a preview build
# of the chart is tested before a numbered release carries the feature.
run "worker_pools_accept_a_prerelease_chart_without_comparing_it" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools  = [{ name = "gpu" }]
  }

  assert {
    condition     = local.n8n_chart_renders_worker_pools
    error_message = "a prerelease chart version must pass the guard"
  }
}

# The escape hatch for a private mirror serving a numbered version: nothing
# about the version string can prove it renders queueMode.workerGroups, so
# this is taken as a caller attestation, not inferred.
run "worker_pools_accept_a_numbered_chart_the_caller_has_verified" {
  command = plan

  variables {
    n8n_chart_version               = "2.3.0"
    n8n_image_tag                   = "3.4.1"
    n8n_worker_pools_chart_verified = true
    n8n_worker_pools                = [{ name = "gpu" }]
  }

  assert {
    condition     = local.n8n_chart_renders_worker_pools
    error_message = "n8n_worker_pools_chart_verified must let a numbered release pass the guard"
  }
}

run "worker_pools_do_not_block_the_default_chart_when_no_pool_is_declared" {
  command = plan

  # Default chart, no pools, and n8n_worker_pools_chart_verified left at its
  # default (false): the guard is inert, so an untouched deployment sees no
  # new failure from this feature. The assert keeps the run honest: a
  # numbered release never passes the guard unless the caller explicitly sets
  # n8n_worker_pools_chart_verified, so with it left at the default this
  # always holds, until n8n-io/n8n-hosting#189 merges to main and this guard
  # is rewritten to accept a real floor version instead.
  assert {
    condition     = length(var.n8n_worker_pools) == 0 && !local.n8n_chart_renders_worker_pools
    error_message = "a numbered release must never pass the guard while queueMode.workerGroups is unmerged upstream"
  }
}

# The image floor is a hard validation on n8n_image_tag, like the existing
# 2.19 and 2.29 floors on the same variable, because an older image silently
# consumes the default queue from inside a pool Deployment.
run "worker_pools_reject_a_pinned_n8n_image_that_predates_them" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "2.38.1"
    n8n_worker_pools  = [{ name = "gpu" }]
  }

  expect_failures = [var.n8n_image_tag]
}

# The module's default image tag is null, which on the preview chart runs the
# floating stable tag the plan cannot check, so declaring a pool without also
# pinning n8n_image_tag must fail rather than warn. Only the variable failure
# is expected: once n8n_image_tag's validation fails, checks that read it
# (check.n8n_image_version_is_known) are not evaluated.
run "worker_pools_reject_a_null_image_tag_on_the_preview_chart" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_worker_pools  = [{ name = "gpu" }]
  }

  expect_failures = [var.n8n_image_tag]
}

run "worker_pools_accept_the_first_n8n_release_that_ships_them" {
  command = plan

  # This pins an n8n version below 3.0, which chart 2.x cannot run, so the
  # image-version precondition on helm_release.n8n fails the plan as well
  # (no prerelease exemption, matching terraform-aws-n8n). The asserts here
  # still pin the version logic itself.
  expect_failures = [helm_release.n8n]

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "2.39.0"
    n8n_worker_pools  = [{ name = "gpu" }]
  }

  assert {
    condition     = length(local.n8n_worker_groups) == 1
    error_message = "2.39.0 is the first n8n release with the pool env vars and must not trip the image floor"
  }
}

run "worker_pools_accept_a_later_major_n8n_release" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.0.0"
    n8n_worker_pools  = [{ name = "gpu" }]
  }

  assert {
    condition     = length(local.n8n_worker_groups) == 1
    error_message = "a later major n8n release must pass the 2.39 floor"
  }
}

# The floor is scoped to pools: an old image with no pools declared is fine.
run "n8n_image_floor_for_pools_is_inert_without_pools" {
  command = plan

  variables {
    n8n_image_tag = "3.4.1"
  }

  assert {
    condition     = length(local.n8n_worker_groups) == 0
    error_message = "n8n_worker_groups must stay empty while n8n_worker_pools is empty, regardless of n8n_image_tag"
  }
}

# ── n8n_image_tag null: the chart's appVersion runs ──────────────────────────
# A null tag sends no image.tag, so the chart's own default runs. Only an
# upstream numbered chart at 1.12.0 or later has a concrete appVersion
# (2.39.6 and up) that meets every floor this module checks
# (local.n8n_chart_default_image_current). Everywhere else the version is
# unknown at plan time: check.n8n_image_version_is_known warns, WEBHOOK_URL is
# still rendered, and n8n_worker_pools fails the plan.
run "null_image_tag_from_chart_2_0_0_is_known_current" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0"
  }

  assert {
    condition     = local.n8n_image_known_current && !local.n8n_needs_legacy_webhook_url_env && length(local.n8n_legacy_webhook_url_env) == 0
    error_message = "Upstream chart 2.0.0 (appVersion 3.4.1) has a concrete appVersion, so a null tag must count as known current and render no legacy WEBHOOK_URL alias (N8N_WEBHOOK_URL is chart-native via webhook.url)."
  }
}

# Chart 1.11.0 defaults to the floating stable tag. The default Azure Blob
# mode must still plan (warning, not a hard stop on the 2.29.0 floor).
run "null_image_tag_on_a_floating_chart_warns_and_keeps_legacy_webhook_url" {
  command = plan

  variables {
    # A numbered 1.11.0 is no longer a valid n8n_chart_version; the
    # worker-pools preview chart is the one remaining floating-tag, pre-1.12
    # chart this module can plan with.
    n8n_chart_version = "2.0.0-preview.workerpools.1"
  }

  expect_failures = [check.n8n_image_version_is_known]

  assert {
    condition     = local.n8n_azure_storage_enabled && !local.n8n_image_known_current && local.n8n_needs_legacy_webhook_url_env && length(local.n8n_legacy_webhook_url_env) == 1
    error_message = "Chart 1.11.0 defaults to the floating stable tag, so a null tag must not count as known current, must keep the legacy WEBHOOK_URL alias (N8N_WEBHOOK_URL is chart-native via webhook.url), and must not fail the default Azure Blob mode's 2.29.0 floor."
  }
}

run "null_image_tag_on_a_mirrored_chart_warns" {
  command = plan

  variables {
    n8n_chart_repository = "oci://n8nmirror.azurecr.io/helm"
  }

  expect_failures = [check.n8n_image_version_is_known]

  assert {
    condition     = !local.n8n_image_known_current && local.n8n_needs_legacy_webhook_url_env
    error_message = "A mirrored chart's default tag cannot be verified even at 1.16.0, so a null tag must not count as known current and must keep WEBHOOK_URL."
  }
}

# A prerelease's own appVersion is never verified, regardless of its major.
run "null_image_tag_on_a_prerelease_chart_warns" {
  command = plan

  variables {
    n8n_chart_version = "2.1.0-rc.1"
  }

  expect_failures = [check.n8n_image_version_is_known]

  assert {
    condition     = !local.n8n_image_known_current && local.n8n_needs_legacy_webhook_url_env
    error_message = "A prerelease chart cannot be verified, so a null tag must not count as known current even at 2.1.0."
  }
}

# A malformed chart version must surface as that variable's own error, not as
# a tonumber() evaluation error inside local.n8n_chart_default_image_current.
run "null_image_tag_with_malformed_chart_version_fails_cleanly" {
  command = plan

  variables {
    n8n_chart_version = "latest"
  }

  expect_failures = [var.n8n_chart_version]
}

run "explicit_image_tag_renders_on_both_images" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    n8n_image_tag              = "3.4.1"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).image.tag == "3.4.1" &&
      yamldecode(helm_release.n8n[0].values[0]).taskRunners.image.tag == "3.4.1" &&
      !local.n8n_image_known_current && !local.n8n_image_version_unknown && !local.n8n_needs_legacy_webhook_url_env
    )
    error_message = "A pinned n8n_image_tag must render as image.tag and, with no runner tag, taskRunners.image.tag, exactly as before the null default, and decide WEBHOOK_URL from the tag itself."
  }
}

run "explicit_image_tag_below_2_30_keeps_legacy_webhook_url" {
  command = plan

  # This pins an n8n version below 3.0, which chart 2.x cannot run, so the
  # image-version precondition on helm_release.n8n fails the plan as well
  # (no prerelease exemption, matching terraform-aws-n8n). The asserts here
  # still pin the version logic itself.
  expect_failures = [helm_release.n8n]

  variables {
    n8n_image_tag = "2.29.0"
  }

  assert {
    condition     = local.n8n_needs_legacy_webhook_url_env && length(local.n8n_legacy_webhook_url_env) == 1
    error_message = "An explicit tag below 2.30.0 must keep the legacy WEBHOOK_URL alias (N8N_WEBHOOK_URL is chart-native via webhook.url)."
  }
}

run "worker_pools_accept_a_null_image_tag_on_a_known_current_chart" {
  command = plan

  variables {
    n8n_worker_pools                = [{ name = "gpu" }]
    n8n_worker_pools_chart_verified = true
  }

  assert {
    condition     = length(local.n8n_worker_groups) == 1
    error_message = "On the default upstream chart (appVersion 2.43.5) a null tag meets the 2.39.0 pool floor and must not fail n8n_image_tag."
  }
}

run "worker_pools_reject_a_null_image_tag_on_a_mirrored_chart" {
  command = plan

  variables {
    n8n_chart_repository            = "oci://n8nmirror.azurecr.io/helm"
    n8n_worker_pools                = [{ name = "gpu" }]
    n8n_worker_pools_chart_verified = true
  }

  expect_failures = [var.n8n_image_tag]
}

# Exactly one warning: custom_image_tag_needs_a_task_runner_tag stays quiet
# while the tag is null, since the runner inherits the chart's appVersion.
run "custom_image_repository_with_null_tag_warns_once" {
  command = plan

  variables {
    n8n_image_repository = "registry.example.com/n8n"
  }

  expect_failures = [check.custom_image_repository_needs_an_explicit_tag]
}

run "runner_tag_with_null_image_tag_warns" {
  command = plan

  variables {
    n8n_task_runner_image_tag = "2.42.4"
  }

  expect_failures = [check.task_runner_image_tag_matches_application_version]
}

# ── n8n_extra_ca_pem ──────────────────────────────────────────────────────────

run "extra_ca_default_omits_bundle" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      length(kubernetes_secret_v1.n8n_ca_bundle) == 0 &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.shared), "NODE_EXTRA_CA_CERTS") &&
      length([for v in yamldecode(helm_release.n8n[0].values[0]).extraVolumes : v if v.name == "ca-bundle"]) == 0 &&
      !contains(keys(yamldecode(helm_release.n8n[0].values[0])), "podAnnotations")
    )
    error_message = "Without n8n_extra_ca_pem no Secret, env var, volume, or podAnnotations key may render."
  }
}

run "extra_ca_renders_secret_volume_mount_and_env" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    n8n_extra_ca_pem           = "-----BEGIN CERTIFICATE-----\nMIIBsynthetic\n-----END CERTIFICATE-----\n"
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      length(kubernetes_secret_v1.n8n_ca_bundle) == 1 &&
      kubernetes_secret_v1.n8n_ca_bundle[0].data["ca.crt"] == "-----BEGIN CERTIFICATE-----\nMIIBsynthetic\n-----END CERTIFICATE-----"
    )
    error_message = "The PEM must be stored trimmed under ca.crt in a module-managed Secret."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).env.shared.NODE_EXTRA_CA_CERTS == "/etc/n8n-certs/ca-bundle.crt" &&
      one([for v in yamldecode(helm_release.n8n[0].values[0]).extraVolumes : v.secret.secretName if v.name == "ca-bundle"]) == "n8n-ca-bundle-secret" &&
      one([for m in yamldecode(helm_release.n8n[0].values[0]).extraVolumeMounts : m if m.name == "ca-bundle"]).mountPath == "/etc/n8n-certs/ca-bundle.crt" &&
      one([for m in yamldecode(helm_release.n8n[0].values[0]).extraVolumeMounts : m if m.name == "ca-bundle"]).readOnly == true &&
      one([for m in yamldecode(helm_release.n8n[0].values[0]).extraVolumeMounts : m if m.name == "ca-bundle"]).subPath == "ca.crt"
    )
    error_message = "The bundle must mount read-only at /etc/n8n-certs/ca-bundle.crt and NODE_EXTRA_CA_CERTS must point at it."
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).podAnnotations["checksum/extra-ca"] == sha256("-----BEGIN CERTIFICATE-----\nMIIBsynthetic\n-----END CERTIFICATE-----")
    error_message = "A set PEM must render a checksum/extra-ca pod annotation (the trimmed PEM's SHA-256) so a changed PEM rolls every pod."
  }
}

run "extra_ca_keeps_caller_volumes_alongside_bundle" {
  command = plan

  variables {
    create_database            = false
    postgres_external_host     = "postgres.external.example.com"
    postgres_external_username = "n8n_app"
    postgres_external_password = "synthetic-external-postgres-password"
    create_redis               = false
    redis_external_host        = "redis.external.example.com"
    n8n_extra_ca_pem           = "-----BEGIN CERTIFICATE-----\nMIIBsynthetic\n-----END CERTIFICATE-----\n"
    n8n_extra_volumes          = [{ name = "scratch", config_map = { name = "scratch-cm" } }]
    n8n_extra_volume_mounts    = [{ name = "scratch", mount_path = "/etc/scratch" }]
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  assert {
    condition = (
      [for v in yamldecode(helm_release.n8n[0].values[0]).extraVolumes : v.name] == ["scratch", "ca-bundle"] &&
      [for m in yamldecode(helm_release.n8n[0].values[0]).extraVolumeMounts : m.name] == ["scratch", "ca-bundle"]
    )
    error_message = "Caller volumes and mounts must keep their order with the CA bundle appended last."
  }
}

run "extra_ca_rejects_non_certificate" {
  command = plan

  variables {
    n8n_extra_ca_pem = "not a pem"
  }

  expect_failures = [var.n8n_extra_ca_pem]
}

run "extra_ca_rejects_private_key" {
  command = plan

  variables {
    n8n_extra_ca_pem = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n-----BEGIN PRIVATE KEY-----\nMIIB\n-----END PRIVATE KEY-----\n"
  }

  expect_failures = [var.n8n_extra_ca_pem]
}

run "extra_ca_rejects_node_extra_ca_certs_in_extra_env" {
  command = plan

  variables {
    n8n_extra_ca_pem = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"
    n8n_extra_env    = [{ name = "NODE_EXTRA_CA_CERTS", value = "/x.crt" }]
  }

  expect_failures = [var.n8n_extra_ca_pem]
}

run "extra_ca_rejects_node_extra_ca_certs_in_worker_extra_env" {
  command = plan

  variables {
    n8n_extra_ca_pem     = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"
    n8n_worker_extra_env = [{ name = "NODE_EXTRA_CA_CERTS", value = "/x.crt" }]
  }

  expect_failures = [var.n8n_extra_ca_pem]
}

run "extra_ca_rejects_reserved_volume_name" {
  command = plan

  variables {
    n8n_extra_ca_pem        = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"
    n8n_extra_volumes       = [{ name = "ca-bundle", config_map = { name = "x" } }]
    n8n_extra_volume_mounts = [{ name = "ca-bundle", mount_path = "/etc/other" }]
  }

  expect_failures = [var.n8n_extra_ca_pem]
}

run "extra_ca_rejects_node_extra_ca_certs_in_worker_pool_extra_env" {
  command = plan

  variables {
    n8n_extra_ca_pem                = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"
    n8n_image_tag                   = "3.4.1"
    n8n_worker_pools_chart_verified = true
    n8n_worker_pools = [{
      name      = "gpu"
      extra_env = [{ name = "NODE_EXTRA_CA_CERTS", value = "/x.crt" }]
    }]
  }

  expect_failures = [var.n8n_extra_ca_pem]
}

run "extra_ca_rejects_reserved_mount_path" {
  command = plan

  variables {
    n8n_extra_ca_pem        = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"
    n8n_extra_volumes       = [{ name = "own-ca", config_map = { name = "x" } }]
    n8n_extra_volume_mounts = [{ name = "own-ca", mount_path = "/etc/n8n-certs/ca-bundle.crt" }]
  }

  expect_failures = [var.n8n_extra_ca_pem]
}

run "extra_ca_leaves_node_extra_ca_certs_usable_when_unset" {
  command = plan

  variables {
    n8n_extra_env = [{ name = "NODE_EXTRA_CA_CERTS", value = "/mnt/own-ca.crt" }]
  }
}

run "extra_ca_rejects_empty_certificate_block" {
  command = plan

  variables {
    n8n_extra_ca_pem = "-----BEGIN CERTIFICATE-----\n-----END CERTIFICATE-----\n"
  }

  expect_failures = [var.n8n_extra_ca_pem]
}

# The chart renders a budget for main only; these two are module-owned. The
# selectors must match the labels the chart puts on the pods or the budget
# guards nothing, and mocks cannot catch a typo there, so pin them (checked
# against helm template of chart 1.16.0).
run "webhook_and_worker_pdbs_default_to_max_unavailable_one" {
  command = plan

  assert {
    condition = (
      kubernetes_pod_disruption_budget_v1.n8n_webhook[0].spec[0].max_unavailable == "1" &&
      kubernetes_pod_disruption_budget_v1.n8n_webhook[0].spec[0].selector[0].match_labels == tomap({
        "app.kubernetes.io/name"      = "n8n"
        "app.kubernetes.io/component" = "webhook-processor"
        "app.kubernetes.io/instance"  = "n8n"
      })
    )
    error_message = "The webhook-processor budget must allow one unavailable pod and select the chart's webhook-processor pod labels."
  }

  assert {
    condition = (
      kubernetes_pod_disruption_budget_v1.n8n_worker[0].spec[0].max_unavailable == "1" &&
      kubernetes_pod_disruption_budget_v1.n8n_worker[0].spec[0].selector[0].match_labels == tomap({
        "app.kubernetes.io/name"      = "n8n"
        "app.kubernetes.io/component" = "worker"
        "app.kubernetes.io/instance"  = "n8n"
      })
    )
    error_message = "The worker budget must allow one unavailable pod and select the chart's default worker pod labels."
  }

  assert {
    condition     = kubernetes_pod_disruption_budget_v1.n8n_webhook[0].metadata[0].namespace == "n8n" && kubernetes_pod_disruption_budget_v1.n8n_worker[0].metadata[0].namespace == "n8n"
    error_message = "Both budgets must live in the n8n namespace with the pods they select."
  }
}

run "webhook_and_worker_pdbs_can_be_disabled_independently" {
  command = plan

  variables {
    n8n_webhook_pdb_enabled = false
  }

  assert {
    condition     = length(kubernetes_pod_disruption_budget_v1.n8n_webhook) == 0 && length(kubernetes_pod_disruption_budget_v1.n8n_worker) == 1
    error_message = "n8n_webhook_pdb_enabled = false must drop only the webhook-processor budget."
  }
}

run "worker_pdb_can_be_disabled_independently" {
  command = plan

  variables {
    n8n_worker_pdb_enabled = false
  }

  assert {
    condition     = length(kubernetes_pod_disruption_budget_v1.n8n_worker) == 0 && length(kubernetes_pod_disruption_budget_v1.n8n_webhook) == 1
    error_message = "n8n_worker_pdb_enabled = false must drop only the worker budget."
  }
}

# ── New *_secret_ref mutual-exclusivity and reserved-name coverage ────────
# (add-infrastructure-only-mode section 3.1): the two new refs are legal in
# both modes, so these rules apply here, not only in
# tests/infrastructure-only.tftest.hcl.

run "rejects_otel_headers_literal_and_secret_ref_together" {
  command = plan

  variables {
    n8n_otel_enabled                          = true
    n8n_otel_exporter_otlp_headers            = "authorization=Bearer token"
    n8n_otel_exporter_otlp_headers_secret_ref = { name = "caller-otel-secret" }
  }

  expect_failures = [var.n8n_otel_exporter_otlp_headers_secret_ref]
}

run "rejects_malformed_otel_headers_secret_ref_name" {
  command = plan

  variables {
    n8n_otel_enabled                          = true
    n8n_otel_exporter_otlp_headers_secret_ref = { name = "Invalid_Name!" }
  }

  expect_failures = [var.n8n_otel_exporter_otlp_headers_secret_ref]
}

run "accepts_otel_headers_secret_ref_default_key" {
  command = plan

  variables {
    n8n_otel_enabled                          = true
    n8n_otel_exporter_otlp_headers_secret_ref = { name = "caller-otel-secret" }
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  override_resource {
    target          = azurerm_postgresql_flexible_server.n8n
    override_during = plan
    values = {
      id   = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.DBforPostgreSQL/flexibleServers/n8ntest-postgres"
      fqdn = "n8ntest-postgres.postgres.database.azure.com"
    }
  }

  override_resource {
    target          = azurerm_managed_redis.n8n
    override_during = plan
    values = {
      id       = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Cache/redisEnterprise/n8ntest-redis"
      hostname = "n8ntest-redis.region.redisenterprise.cache.azure.net"
      default_database = {
        port               = 10000
        primary_access_key = "synthetic-managed-redis-access-key"
      }
    }
  }

  assert {
    condition     = var.n8n_otel_exporter_otlp_headers_secret_ref.key == "headers"
    error_message = "n8n_otel_exporter_otlp_headers_secret_ref.key must default to \"headers\" when omitted."
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).env.shared.N8N_OTEL_EXPORTER_OTLP_HEADERS.secretKeyRef == { name = "caller-otel-secret", key = "headers" }
    error_message = "n8n_otel_exporter_otlp_headers_secret_ref must render as a non-optional secretKeyRef on the default path too."
  }
}

run "rejects_log_streaming_destinations_literal_and_secret_ref_together" {
  command = plan

  variables {
    n8n_log_streaming_managed_by_env = true
    n8n_log_streaming_destinations = [
      { type = "webhook", url = "https://example.com/hook" },
    ]
    n8n_log_streaming_destinations_secret_ref = { name = "caller-log-streaming-secret" }
  }

  expect_failures = [var.n8n_log_streaming_destinations]
}

run "rejects_malformed_log_streaming_destinations_secret_ref_key" {
  command = plan

  variables {
    n8n_log_streaming_managed_by_env          = true
    n8n_log_streaming_destinations_secret_ref = { name = "caller-log-streaming-secret", key = ".." }
  }

  expect_failures = [var.n8n_log_streaming_destinations_secret_ref]
}

run "accepts_log_streaming_destinations_secret_ref_default_key" {
  command = plan

  variables {
    n8n_log_streaming_managed_by_env          = true
    n8n_log_streaming_destinations_secret_ref = { name = "caller-log-streaming-secret" }
  }

  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  override_resource {
    target          = azurerm_postgresql_flexible_server.n8n
    override_during = plan
    values = {
      id   = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.DBforPostgreSQL/flexibleServers/n8ntest-postgres"
      fqdn = "n8ntest-postgres.postgres.database.azure.com"
    }
  }

  override_resource {
    target          = azurerm_managed_redis.n8n
    override_during = plan
    values = {
      id       = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Cache/redisEnterprise/n8ntest-redis"
      hostname = "n8ntest-redis.region.redisenterprise.cache.azure.net"
      default_database = {
        port               = 10000
        primary_access_key = "synthetic-managed-redis-access-key"
      }
    }
  }

  assert {
    condition     = var.n8n_log_streaming_destinations_secret_ref.key == "destinations"
    error_message = "n8n_log_streaming_destinations_secret_ref.key must default to \"destinations\" when omitted."
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).env.shared.N8N_LOG_STREAMING_DESTINATIONS.secretKeyRef == { name = "caller-log-streaming-secret", key = "destinations" }
    error_message = "n8n_log_streaming_destinations_secret_ref must render as a non-optional secretKeyRef on the default path too."
  }
}

run "rejects_azure_blob_connection_string_with_account_key" {
  command = plan

  variables {
    azure_blob_connection_string = "DefaultEndpointsProtocol=https;AccountName=x;AccountKey=y"
    azure_blob_account_key       = "z"
  }

  expect_failures = [var.azure_blob_account_key]
}
