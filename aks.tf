# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

# ── AKS and identity foundation ──────────────────────────────────────────
# Moved from `modules/infra/aks.tf` + `modules/infra/iam.tf` into this root
# concern file per align-azure-with-aws-capabilities section 2. Mirrors the
# AWS sibling's `eks.tf` shape (cluster + node group + identity + the
# autoscaler-owned-node-count guard) with the Azure-specific additions
# design.md decision 2 calls out: availability zones, API authorized
# ranges, explicit upgrade surge, OIDC + workload identity, and the AKS API
# warm-up gate (a proven Azure provider timing fix — see the comment on
# `time_sleep.aks_api_warmup` below).
#
# Section 11 conditionally enables the AKS-managed AGIC addon below. The addon
# receives the module-managed gateway ID only when create_ingress is true, so
# caller-owned ingress creates no controller identity or Azure integration.
#
# Identity shape:
#   - Cluster identity = SystemAssigned by default — the simplest viable
#     path; no pre-create role-assignment dance with a kubelet UAMI. Switches
#     to the `aks_cluster` UserAssigned identity below only when
#     local.aks_needs_user_assigned_identity is true: a caller-owned
#     private DNS zone (issue #28), where Azure requires that identity to
#     already hold Private DNS Zone Contributor before cluster create, which
#     a SystemAssigned identity cannot receive (it has no ID until the
#     cluster exists), or KMS etcd encryption (issue #29), which AKS rejects
#     on a SystemAssigned identity.
#   - Kubelet identity is left to Azure (auto-created at cluster create).
#     A future story that needs a stable kubelet identity (e.g. private-ACR
#     image pulls via AcrPull, or CMK Disk Encryption Set wiring) adds a
#     bound UAMI plus its subnet role assignment then — an internal pre-release
#     iteration removed the dormant `aks_kubelet` UAMI so no unbound identity holds Network
#     Contributor on the caller's subnet in the meantime.
#   - `n8n_workload` UAMI is federated to the n8n chart's Kubernetes service
#     account below so n8n pods can authenticate to Azure services (Blob
#     Storage in section 5) without static credentials.

resource "azurerm_kubernetes_cluster" "n8n" {
  # checkov:skip=CKV_AZURE_4:Monitoring add-ons (oms_agent/Log Analytics) are out of scope — README.md's shared-responsibility boundary states the module does not enable monitoring/alerting beyond what the caller configures; wiring a Log Analytics workspace here would be a new, caller-invisible cost and resource this module doesn't otherwise manage.
  # checkov:skip=CKV_AZURE_115:private_cluster_enabled is caller-tunable via var.aks_private_cluster_enabled (default false): a private API server needs caller-owned DNS and network reachability for kubectl, helm and this module's own Kubernetes-side providers, so it is a deliberate opt-in, not a default. Setting the variable to true satisfies the control, but this inline skip still reports the check as skipped in any scan of the module.
  # checkov:skip=CKV_AZURE_116:The Azure Policy add-on, Microsoft Defender for Containers and admission-control settings are caller-owned: this module does not enable them (README.md's cluster-security-add-on scope boundary). Microsoft Entra ID integration is separate and supported through var.aks_entra_rbac.
  # checkov:skip=CKV_AZURE_117:Known gap: disk_encryption_set_id is not set and no caller-tunable CMK input exists for AKS node OS disks. docs/customer-managed-infrastructure.md's "AWS KMS controls on Storage and PostgreSQL" note covers Storage/PostgreSQL CMK exclusion and AKS etcd KMS (aks_kms_key_vault_key_id) separately; node OS disk CMK via a Disk Encryption Set has no equivalent input yet.
  # checkov:skip=CKV_AZURE_141:local_account_disabled is caller-tunable via var.aks_local_account_disabled (default false); Azure requires aks_entra_rbac to be set first (see the variable's validation), so disabling local accounts is a deliberate opt-in, not a default.
  # checkov:skip=CKV_AZURE_168:Known gap: neither default_node_pool nor the n8n_user pool exposes a caller-tunable max_pods input; both stay at the Azure CNI default of 30. Raising it to 50 would increase per-node IP consumption against var.aks_subnet_id's CIDR, which is not something to flip without sizing guidance.
  # checkov:skip=CKV_AZURE_170:sku_tier is caller-tunable via var.aks_sku_tier (default "Free", see variables.tf): the Free tier has no financially backed API server SLA, a deliberate cost default documented on the variable; callers set "Standard" for production.
  # checkov:skip=CKV_AZURE_171:automatic_upgrade_channel is caller-tunable via var.aks_automatic_upgrade_channel (default null, see variables.tf): null keeps today's behavior (no auto-upgrade channel), so this still reports skipped in any scan of the module defaults. See also var.aks_node_os_upgrade_channel and the two var.aks_maintenance_window_* inputs for the related node-OS channel and scheduling controls.
  # checkov:skip=CKV_AZURE_226:Known gap: default_node_pool.os_disk_type is not set (Azure default "Managed", not "Ephemeral"). Ephemeral requires the chosen VM SKU to have enough temp-disk cache for the OS disk size and forces node pool recreation; neither is guaranteed for var.aks_node_vm_size / local.aks_system_node_vm_size_effective, so there is no caller-tunable input for it yet.
  # checkov:skip=CKV_AZURE_227:Known gap: neither default_node_pool nor the n8n_user pool sets host_encryption_enabled; Azure requires the EncryptionAtHost feature registered on the subscription, which this module cannot guarantee, so there is no caller-tunable input for it yet.
  # checkov:skip=CKV_AZURE_232:only_critical_addons_enabled is caller-tunable via var.aks_system_pool_critical_addons_only (default false, see variables.tf): disabled by default so n8n/KEDA/the Redis exporter can schedule on the system pool, matching today's behavior; callers opt in to isolate system pods.

  count = var.create_aks ? 1 : 0

  name                = local.cluster_name
  resource_group_name = var.resource_group_name
  location            = var.location
  dns_prefix          = local.cluster_name
  kubernetes_version  = var.aks_kubernetes_version
  sku_tier            = var.aks_sku_tier

  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  # Required since azurerm 5.0 (Optional+Computed in 4.x). Manual keeps the
  # two node pools below as the only capacity (no node auto-provisioning).
  # default_node_pools keeps the provider default, Auto, which AKS ignores
  # unless mode is Auto.
  node_provisioning_profile {
    mode = "Manual"
  }

  # SystemAssigned by default. A BYO private DNS zone (aks_private_dns_zone_id
  # set to a resource ID rather than "System") or KMS etcd encryption
  # switches to the aks_cluster UserAssigned identity below
  # (local.aks_needs_user_assigned_identity). The BYO zone needs the
  # identity pre-granted Private DNS Zone Contributor before cluster create,
  # which a SystemAssigned identity has no ID for yet; AKS's KMS feature
  # rejects SystemAssigned outright.
  dynamic "identity" {
    for_each = local.aks_needs_user_assigned_identity ? [] : [1]

    content {
      type = "SystemAssigned"
    }
  }

  dynamic "identity" {
    for_each = local.aks_needs_user_assigned_identity ? [1] : []

    content {
      type         = "UserAssigned"
      identity_ids = [azurerm_user_assigned_identity.aks_cluster[0].id]
    }
  }

  default_node_pool {
    name                         = "system"
    temporary_name_for_rotation  = "systemtemp"
    vm_size                      = local.aks_system_node_vm_size_effective
    vnet_subnet_id               = var.aks_subnet_id
    zones                        = var.aks_availability_zones
    os_disk_size_gb              = var.aks_node_os_disk_size_gb
    only_critical_addons_enabled = var.aks_system_pool_critical_addons_only

    # Follows aks_kubernetes_version unless aks_node_pools_follow_cluster_version
    # is false (locals.tf). On a version change the provider upgrades the
    # control plane first and then this pool through the agent pool API,
    # in one update; orchestrator_version is not a rotation property, so the
    # pool is surge-upgraded in place, not recreated.
    orchestrator_version = local.aks_node_pool_orchestrator_version

    node_count           = local.aks_system_node_count_min_effective
    auto_scaling_enabled = true
    min_count            = local.aks_system_node_count_min_effective
    max_count            = local.aks_system_node_count_max_effective

    upgrade_settings {
      max_surge = var.aks_node_upgrade_max_surge
    }

    # AKS does not copy the cluster's tags onto the default pool's VM scale
    # set, so the pool needs its own, like n8n_user. Changing them updates
    # the agent pool in place: tags are not a rotation property.
    tags = merge(local.common_tags, { Name = "${local.cluster_name}-system" })
  }

  auto_scaler_profile {
    expander                      = "least-waste"
    scale_down_unneeded           = "10m"
    scale_down_unready            = "20m"
    skip_nodes_with_local_storage = false
    skip_nodes_with_system_pods   = true
  }

  # Azure CNI. service_cidr is set to 172.16.0.0/16 so the cluster Service
  # range will not collide with the common 10.0.0.0/16 enterprise VNet
  # space (the Azure default of 10.0.0.0/16 frequently overlaps).
  # outbound_type defaults to "loadBalancer" (current behavior); switching to
  # "userDefinedRouting" (var.aks_outbound_type) requires a route table
  # already attached to var.aks_subnet_id — see the variable's description.
  # network_data_plane must be "cilium" whenever network_policy is "cilium"
  # (Azure requirement) and otherwise stays "azure", matching the provider's
  # own default so the block below is a no-op diff for existing callers.
  network_profile {
    network_plugin     = "azure"
    service_cidr       = "172.16.0.0/16"
    dns_service_ip     = "172.16.0.10"
    load_balancer_sku  = "standard"
    outbound_type      = var.aks_outbound_type
    network_policy     = var.aks_network_policy
    network_data_plane = var.aks_network_policy == "cilium" ? "cilium" : "azure"
  }

  # Private API server (issue #28). Azure rejects combining this with
  # api_server_access_profile.authorized_ip_ranges — enforced by
  # aks_private_cluster_enabled's own validation, so the two never collide
  # here.
  #
  # private_dns_zone_id is Optional+Computed in the provider, so a null
  # argument would silently keep whatever zone the cluster already has. A
  # private cluster therefore always sends an explicit value: null maps to
  # "System" (the zone Azure picks when the argument is omitted at create
  # time, so existing private clusters see no diff). Clearing a caller-owned
  # zone ID back to null then shows up as a zone change (cluster replacement)
  # in the plan instead of silently removing the aks_cluster identity and its
  # role grants below while the cluster keeps using that zone. "None" is
  # rejected by the variable's validation: Azure does not support it while
  # the public FQDN is disabled, which is this module's only configuration.
  private_cluster_enabled = var.aks_private_cluster_enabled
  private_dns_zone_id     = var.aks_private_cluster_enabled ? coalesce(var.aks_private_dns_zone_id, "System") : null

  # API authorized ranges (HVD-inspired addition — see design.md decision
  # 2 and the autoscaling-and-capacity spec's "Restrict the control plane"
  # scenario). Omit the block entirely when the list is empty so the API
  # server stays on its default (publicly reachable) access profile; Azure
  # rejects an `api_server_access_profile` block with an empty
  # `authorized_ip_ranges` list differently than omitting the block, so the
  # dynamic block (not a static block with a conditional list) is required.
  dynamic "api_server_access_profile" {
    for_each = length(var.aks_api_authorized_ip_ranges) > 0 ? [1] : []

    content {
      authorized_ip_ranges = var.aks_api_authorized_ip_ranges
    }
  }

  # Entra ID (Azure AD) integration and Azure RBAC authorization (issue #28).
  # Omitted (null block list) by default, matching current local-account-only
  # behavior. local_account_disabled is validated to require this block set.
  dynamic "azure_active_directory_role_based_access_control" {
    for_each = var.aks_entra_rbac != null ? [var.aks_entra_rbac] : []

    content {
      tenant_id              = azure_active_directory_role_based_access_control.value.tenant_id
      admin_group_object_ids = azure_active_directory_role_based_access_control.value.admin_group_object_ids
      azure_rbac_enabled     = azure_active_directory_role_based_access_control.value.azure_rbac_enabled
    }
  }

  local_account_disabled = var.aks_local_account_disabled

  dynamic "ingress_application_gateway" {
    for_each = var.create_ingress ? [1] : []

    content {
      gateway_id = azurerm_application_gateway.n8n[0].id
    }
  }

  # Key Vault Secrets Provider add-on (Secrets Store CSI driver). The addon
  # manages its own identity (exposed as key_vault_secrets_provider[0].secret_identity
  # and the aks_key_vault_secrets_provider_identity_* outputs); see
  # keyvault.tf for the optional role assignment granting that identity read
  # access to a caller-named vault.
  dynamic "key_vault_secrets_provider" {
    for_each = var.aks_key_vault_secrets_provider_enabled ? [1] : []

    content {
      secret_rotation_enabled  = var.aks_key_vault_secrets_provider_secret_rotation_enabled
      secret_rotation_interval = var.aks_key_vault_secrets_provider_secret_rotation_interval
    }
  }

  # KMS etcd encryption (legacy AKS KMS experience). The cluster's
  # aks_cluster identity must already hold Key Vault Crypto User on the
  # vault when this block is enabled. depends_on below orders the module's
  # grant and its RBAC propagation wait ahead of the cluster, but Azure does
  # not guarantee the grant is effective by then, so the documented
  # procedure still enables KMS in a second apply (see the sequencing note
  # above var.aks_kms_key_vault_key_id in variables.tf).
  #
  # key_vault_network_access is always "Public": "Private" needs API Server
  # VNet Integration and a private-link grant on the vault, neither of which
  # this module configures.
  dynamic "key_management_service" {
    for_each = var.aks_kms_key_vault_key_id != null ? [1] : []

    content {
      key_vault_key_id         = var.aks_kms_key_vault_key_id
      key_vault_network_access = "Public"
    }
  }

  # AKS platform-initiated upgrades (issue #95). automatic_upgrade_channel
  # has no provider default, so null omits it (Azure's "none").
  # node_os_upgrade_channel has a provider schema default of "NodeImage",
  # so null sends "NodeImage", the value every cluster this module created
  # earlier already holds. See the variables.tf comment above
  # aks_automatic_upgrade_channel for the ignore_changes / minor-alias
  # decision this pairs with.
  #
  # The maintenance windows take calendar dates for start_date and
  # not_allowed. The provider keeps only the date part of these RFC3339
  # values and reads them back as midnight UTC, so the module appends
  # "T00:00:00Z" itself: any other time of day would be dropped on apply and
  # show as a change on every plan.
  automatic_upgrade_channel = var.aks_automatic_upgrade_channel
  node_os_upgrade_channel   = var.aks_node_os_upgrade_channel

  dynamic "maintenance_window_auto_upgrade" {
    for_each = var.aks_maintenance_window_auto_upgrade != null ? [var.aks_maintenance_window_auto_upgrade] : []

    content {
      frequency    = maintenance_window_auto_upgrade.value.frequency
      interval     = maintenance_window_auto_upgrade.value.interval
      duration     = maintenance_window_auto_upgrade.value.duration
      day_of_week  = maintenance_window_auto_upgrade.value.day_of_week
      day_of_month = maintenance_window_auto_upgrade.value.day_of_month
      week_index   = maintenance_window_auto_upgrade.value.week_index
      start_time   = maintenance_window_auto_upgrade.value.start_time
      utc_offset   = maintenance_window_auto_upgrade.value.utc_offset
      start_date   = maintenance_window_auto_upgrade.value.start_date == null ? null : "${maintenance_window_auto_upgrade.value.start_date}T00:00:00Z"

      dynamic "not_allowed" {
        for_each = maintenance_window_auto_upgrade.value.not_allowed

        content {
          start = "${not_allowed.value.start}T00:00:00Z"
          end   = "${not_allowed.value.end}T00:00:00Z"
        }
      }
    }
  }

  dynamic "maintenance_window_node_os" {
    for_each = var.aks_maintenance_window_node_os != null ? [var.aks_maintenance_window_node_os] : []

    content {
      frequency    = maintenance_window_node_os.value.frequency
      interval     = maintenance_window_node_os.value.interval
      duration     = maintenance_window_node_os.value.duration
      day_of_week  = maintenance_window_node_os.value.day_of_week
      day_of_month = maintenance_window_node_os.value.day_of_month
      week_index   = maintenance_window_node_os.value.week_index
      start_time   = maintenance_window_node_os.value.start_time
      utc_offset   = maintenance_window_node_os.value.utc_offset
      start_date   = maintenance_window_node_os.value.start_date == null ? null : "${maintenance_window_node_os.value.start_date}T00:00:00Z"

      dynamic "not_allowed" {
        for_each = maintenance_window_node_os.value.not_allowed

        content {
          start = "${not_allowed.value.start}T00:00:00Z"
          end   = "${not_allowed.value.end}T00:00:00Z"
        }
      }
    }
  }

  tags = merge(local.common_tags, { Name = local.cluster_name })

  # The cluster autoscaler owns default_node_pool[0].node_count after
  # creation (min_count/max_count above bound its range). Without this,
  # every plan after a scale-out event proposes resetting node_count back
  # to var.aks_node_count_min, and applying that drains live nodes — see
  # the autoscaling-and-capacity spec's "Autoscaler-owned node count"
  # requirement and the AWS sibling's aws_eks_node_group.n8n equivalent in
  # eks.tf.
  #
  # depends_on every grant the aks_cluster identity needs before cluster
  # create or update: Private DNS Zone Contributor and VNet Network
  # Contributor for a BYO private DNS zone (issue #28), and subnet Network
  # Contributor plus Key Vault Crypto User (with its RBAC propagation wait,
  # keyvault.tf) for the KMS path (issue #29). Grants with count = 0 are
  # no-op dependencies. On a later apply that removes a grant, Terraform
  # updates the cluster before deleting the grant.
  depends_on = [
    azurerm_role_assignment.aks_private_dns_zone_contributor,
    azurerm_role_assignment.aks_cluster_vnet_network_contributor,
    azurerm_role_assignment.aks_cluster_subnet_network_contributor,
    azurerm_role_assignment.aks_kms_kv_crypto_user,
    time_sleep.aks_kms_kv_crypto_user_rbac_propagation,
  ]

  lifecycle {
    ignore_changes = [default_node_pool[0].node_count]
  }
}

# ── Optional user node pool ──
# Second pool for n8n workloads, mode = "User" by default. Sized from
# aks_node_vm_size/aks_node_count_min/aks_node_count_max; the system pool
# shares those values unless aks_system_node_* overrides it (locals.tf). No
# taint is applied here: KEDA, the Redis exporter, and n8n set no nodeSelector
# or toleration, so when aks_system_pool_critical_addons_only taints the
# system pool, everything this module installs lands on this pool
# automatically.
resource "azurerm_kubernetes_cluster_node_pool" "n8n_user" {
  # checkov:skip=CKV_AZURE_168:Known gap: same as azurerm_kubernetes_cluster.n8n above — no caller-tunable max_pods input; stays at the Azure CNI default of 30.
  # checkov:skip=CKV_AZURE_227:Known gap: same as azurerm_kubernetes_cluster.n8n above — host_encryption_enabled is not set and has no caller-tunable input; Azure's EncryptionAtHost feature must be registered on the subscription first.
  count = var.create_aks ? 1 : 0

  name                        = "n8nuser"
  kubernetes_cluster_id       = azurerm_kubernetes_cluster.n8n[0].id
  vm_size                     = var.aks_node_vm_size
  vnet_subnet_id              = var.aks_subnet_id
  zones                       = var.aks_availability_zones
  os_disk_size_gb             = var.aks_node_os_disk_size_gb
  temporary_name_for_rotation = "n8nusrtemp"

  # Same version as the system pool. kubernetes_cluster_id references the
  # cluster, so Terraform updates this pool only after the cluster update
  # (control plane, then system pool) has finished; AKS rejects a pool
  # version the control plane does not run yet.
  orchestrator_version = local.aks_node_pool_orchestrator_version

  node_count           = var.aks_node_count_min
  auto_scaling_enabled = true
  min_count            = var.aks_node_count_min
  max_count            = var.aks_node_count_max

  upgrade_settings {
    max_surge = var.aks_node_upgrade_max_surge
  }

  tags = merge(local.common_tags, { Name = "${local.cluster_name}-user" })

  lifecycle {
    ignore_changes = [node_count]
  }
}

# ── User-Assigned Identities ──

resource "azurerm_user_assigned_identity" "n8n_workload" {
  name                = "${var.friendly_name_prefix}-n8n-workload"
  resource_group_name = var.resource_group_name
  location            = var.location

  tags = merge(local.common_tags, { Name = "${var.friendly_name_prefix}-n8n-workload" })
}

# Module-created cluster identity that azurerm_kubernetes_cluster.n8n's
# identity block switches to instead of SystemAssigned whenever
# local.aks_needs_user_assigned_identity is true: a BYO private DNS zone
# (issue #28, granted Private DNS Zone Contributor below) or KMS etcd
# encryption (issue #29: aks_kms_role_assignment_enabled, which also grants
# Key Vault Crypto User in keyvault.tf, or aks_kms_cluster_identity_enabled
# for a caller-managed grant).
# count = 0 (no identity, no role assignment, no cost) otherwise.
resource "azurerm_user_assigned_identity" "aks_cluster" {
  count = var.create_aks && local.aks_needs_user_assigned_identity ? 1 : 0

  name                = "${var.friendly_name_prefix}-aks-cluster"
  resource_group_name = var.resource_group_name
  location            = var.location

  tags = merge(local.common_tags, { Name = "${var.friendly_name_prefix}-aks-cluster" })
}

resource "azurerm_role_assignment" "aks_private_dns_zone_contributor" {
  count = var.create_aks && local.aks_uses_custom_private_dns_zone ? 1 : 0

  scope                = var.aks_private_dns_zone_id
  role_definition_name = "Private DNS Zone Contributor"
  principal_id         = azurerm_user_assigned_identity.aks_cluster[0].principal_id
}

# BYO-zone cluster identity network access (issue #28 review follow-up):
# when the aks_cluster identity above replaces SystemAssigned, Azure requires
# it to hold Network Contributor on the cluster's VNet before cluster create.
# A subnet-scoped grant is not enough: AKS links the caller's private DNS
# zone to the cluster VNet (a VNet-level operation, even when the zone is
# already linked to a hub VNet) besides managing subnet-backed networking.
# See https://learn.microsoft.com/azure/aks/private-clusters ("Hub and spoke
# with custom DNS" and the custom zone configuration table).
resource "azurerm_role_assignment" "aks_cluster_vnet_network_contributor" {
  count = var.create_aks && local.aks_uses_custom_private_dns_zone ? 1 : 0

  scope                = var.vnet_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.aks_cluster[0].principal_id
}

# KMS cluster identity subnet access: a UserAssigned cluster identity needs
# Network Contributor on var.aks_subnet_id before cluster create, because
# the control plane manages subnet-backed networking (load balancers, NSG
# rules) with it. Gated on the KMS toggles only: on the BYO private DNS zone
# path the VNet-scoped grant above already covers the subnet.
resource "azurerm_role_assignment" "aks_cluster_subnet_network_contributor" {
  count = var.create_aks && local.aks_kms_identity_requested ? 1 : 0

  scope                = var.aks_subnet_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.aks_cluster[0].principal_id
}

# ── AKS API warm-up gate ──────────────────────────────────────────────────
# Azure reports the AKS resource as `Succeeded` before `/healthz` is
# consistently green; the kubernetes and helm providers fire 503s (`EOF`,
# `the server is currently unable to handle the request`) against the
# control plane until it finishes warming.
#
#   1. A small fixed warm-up window (`var.aks_api_warmup_seconds`, default
#      90 s, range 30..600) gated on this `time_sleep`. Long enough to
#      cover the typical AKS post-provision warm-up; short enough that a
#      transient burst of 503s after the gate is left to:
#   2. The kubernetes/helm providers' built-in retry on transient API
#      errors (configured via certificate-based provider auth in the
#      caller's providers.tf, or a kubelogin exec block once
#      var.aks_entra_rbac is set).
#
# Every downstream Kubernetes-/Helm-provider resource this module creates
# (controllers.tf, keda.tf, n8n.tf — sections 6+) must depend on this gate,
# directly or transitively. The `triggers` map re-fires the gate when the
# cluster is recreated. Also depends on `n8n_user` directly: Terraform can
# otherwise provision that pool in parallel with the warm-up window and the
# workload/controller resources it schedules onto, so a slow user-pool
# create could still leave KEDA or n8n Pending after both the warm-up
# window and those resources' own wait timeouts have elapsed.
resource "time_sleep" "aks_api_warmup" {
  count = var.create_aks && var.create_kubernetes_resources ? 1 : 0

  create_duration = "${var.aks_api_warmup_seconds}s"

  triggers = {
    cluster_id = azurerm_kubernetes_cluster.n8n[0].id
  }

  depends_on = [azurerm_kubernetes_cluster.n8n, azurerm_kubernetes_cluster_node_pool.n8n_user]
}

# ── Existing AKS lookup ────────────────────────────────────────────────────
# The only exception to the rule against inspecting customer-managed Azure
# resources (design.md decision 2): workload federation needs the existing
# cluster's OIDC issuer, and the root's stable outputs need connection
# material. This reads identity/connection coordinates, not a security audit
# of the cluster's configuration — that is what
# existing_aks_cluster_prerequisites_confirmed attests to instead.
data "azurerm_kubernetes_cluster" "existing" {
  count = var.create_aks ? 0 : 1

  name                = var.existing_aks_cluster_name
  resource_group_name = var.existing_aks_resource_group_name
}

# ── Key Vault-backed add-on guards ──────────────────────────────────────
# Every toggle below sets an argument on azurerm_kubernetes_cluster.n8n, or
# a grant on its aks_cluster identity, which only exist when this module
# manages the cluster. Like every other "ignored when create_aks = false"
# input (aks_tuning_requires_module_managed_aks in scaling.tf), these warn and
# the input is ignored; they do not fail the plan. Mirrors
# keyvault_role_assignment_requires_module_managed_ingress in keyvault.tf.
check "aks_key_vault_secrets_provider_requires_module_managed_aks" {
  assert {
    condition     = var.create_aks ? true : !var.aks_key_vault_secrets_provider_enabled
    error_message = "aks_key_vault_secrets_provider_enabled is true while create_aks is false, so it is ignored: there is no module-managed AKS cluster to attach the Key Vault Secrets Provider add-on to. Enable the add-on on the existing cluster out-of-band, or set create_aks = true."
  }
}

check "aks_kms_requires_module_managed_aks" {
  assert {
    condition     = var.create_aks ? true : var.aks_kms_key_vault_key_id == null
    error_message = "aks_kms_key_vault_key_id is set while create_aks is false, so it is ignored: there is no module-managed AKS cluster to configure KMS etcd encryption on. Configure KMS on the existing cluster out-of-band, or set create_aks = true."
  }
}

check "aks_kms_role_assignment_requires_module_managed_aks" {
  assert {
    condition     = var.create_aks ? true : !(var.aks_kms_role_assignment_enabled || var.aks_kms_cluster_identity_enabled)
    error_message = "aks_kms_role_assignment_enabled or aks_kms_cluster_identity_enabled is true while create_aks is false, so it is ignored: there is no module-managed aks_cluster identity or AKS cluster. Manage the existing cluster's identity and its Key Vault access out-of-band, or set create_aks = true."
  }
}

# ── Advisory: aks_kubernetes_version below the documented support floor ──
# issue #95, acceptance criterion 5 (optional). Terraform cannot query
# Azure's live supported-versions window at plan time, so this compares
# against local.aks_kubernetes_minimum_supported_minor, a hand-maintained
# constant (locals.tf) — advisory only, and deliberately conservative so a
# default configuration never trips it. See docs/upgrading-kubernetes.md for
# the routine to check the real window with `az aks get-versions` before
# acting on this warning.
check "aks_kubernetes_version_within_documented_support_floor" {
  assert {
    condition = !var.create_aks || (
      tonumber(split(".", var.aks_kubernetes_version)[1]) >= local.aks_kubernetes_minimum_supported_minor
    )
    error_message = "aks_kubernetes_version (${var.aks_kubernetes_version}) is below this module's documented minimum supported minor (1.${local.aks_kubernetes_minimum_supported_minor}). Azure Service Health advisory 6H03-S40 force-upgrades clusters on an unsupported minor after a 60-day grace period, starting 2027-06-01. This check is advisory only (Terraform cannot read Azure's live support window at plan time): confirm against https://learn.microsoft.com/azure/aks/supported-kubernetes-versions or `az aks get-versions --location <region>` before deciding whether to bump aks_kubernetes_version."
  }
}
