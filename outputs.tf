# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

# ── Outputs ───────────────────────────────────────────────────────────────
# The single-module-deployment spec requires every output to derive from a
# managed resource attribute (not a bare variable echo) so Terraform
# preserves the dependency edge — see the spec scenario "Consume a workload
# ordering output".
#
# Section 2 (AKS) is the first section with resources to derive outputs
# from; it adds the six AKS/identity outputs below. Later sections add the
# rest, following the shape `modules/infra/outputs.tf` and
# `modules/workload/outputs.tf` used:
#
#   - Section 3 (PostgreSQL):   postgres_fqdn / postgres_database_name (or
#                                the external-connection equivalents),
#                                postgres_admin_username / _password
#                                (sensitive).
#   - Section 4 (Redis):        redis_hostname, redis_port,
#                                redis_primary_access_key (sensitive), or the
#                                external-connection equivalents.
#   - Section 5 (Storage):      storage_account_name, blob_container_name.
#   - Section 6 (Controllers):  n8n namespace, Helm release, URL, and
#                                caller-owned ingress service coordinates.
#   - Section 11 (Ingress):     app_gateway_id, appgw_public_ip_address,
#                                appgw_private_ip_address, appgw_fqdn.
#
# Every secret-bearing output is marked `sensitive = true` when it lands,
# matching the single-module-deployment spec's stable-public-contract
# requirement.

# ── AKS ──────────────────────────────────────────────────────────────────

output "aks_cluster_id" {
  description = "Resource ID of the effective AKS cluster (module-created or existing). Consumed by caller wiring that scopes role assignments to the cluster (e.g. AGIC Contributor)."
  value       = local.effective_aks_cluster_id
}

output "aks_cluster_name" {
  description = "Name of the effective AKS cluster (module-created or existing). Useful for `data.azurerm_kubernetes_cluster.n8n` lookups in callers that prefer data-source-based kubeconfig refresh over the `aks_kube_config` output."
  value       = local.effective_aks_cluster_name
}

output "aks_kube_config" {
  description = "Cluster-user (clusterUser) connection block for the effective AKS cluster (module-created or existing): flattened connection fields, not a kubeconfig document, and not `kube_admin_config`. When var.create_aks = true and var.aks_entra_rbac is null (the default), the cluster has no Entra ID integration, so this is a local-account credential with a populated client certificate and cluster-admin rights: a calling root uses it to configure the kubernetes, helm, and kubectl providers directly (see examples/small/providers.tf) without a kubelogin or exec dependency. Once var.aks_entra_rbac is set, Azure returns an Entra (kubelogin exec) kubeconfig instead, whether or not local accounts stay enabled: `client_certificate` and `client_key` are empty, while `host` and `cluster_ca_certificate` remain populated. Wire each of the three providers with an `exec` block running `kubelogin get-token` against those two fields instead; see the README's Usage section. When var.create_aks = false (existing cluster), this module's aks_entra_rbac and aks_local_account_disabled settings are not applied: the output returns the existing cluster's non-admin kubeconfig as Azure reports it, so its shape follows that cluster's own authentication configuration."
  value       = local.effective_aks_kube_config
  sensitive   = true
}

output "aks_oidc_issuer_url" {
  description = "OIDC issuer URL for the effective AKS cluster (module-created or existing). Useful for callers wiring their own federated identity credentials against workload identities this module does not manage."
  value       = local.effective_aks_oidc_issuer_url
}

output "n8n_workload_uami_client_id" {
  description = "Client ID of the n8n workload user-assigned identity. Consumed by n8n pods via the `azure.workload.identity/client-id` service-account annotation the Helm release (section 6) sets, and by callers extending the identity's role assignments. Marked sensitive because the identity's client_id is an authentication-relevant value."
  value       = azurerm_user_assigned_identity.n8n_workload.client_id
  sensitive   = true
}

output "n8n_workload_uami_principal_id" {
  description = "Principal (AAD object) ID of the n8n workload user-assigned identity. Distinct from `client_id`: the principal_id is the AAD-side object Azure RBAC role assignments target (e.g. `Storage Blob Data Contributor` in section 5), while client_id is the OIDC `sub` claim consumed by federated-identity-credential subject mappings. Marked sensitive per the same conservative shape as `client_id`."
  value       = azurerm_user_assigned_identity.n8n_workload.principal_id
  sensitive   = true
}

output "aks_cluster_identity_principal_id" {
  description = "Principal (object) ID of the module-managed aks_cluster UserAssigned control-plane identity, or null when the cluster uses SystemAssigned (no BYO private DNS zone and neither KMS toggle set) or create_aks is false. Grant it Key Vault Crypto User on the KMS key vault when you manage that grant yourself (aks_kms_cluster_identity_enabled = true). Marked sensitive per the same conservative shape as `n8n_workload_uami_principal_id`."
  value       = try(azurerm_user_assigned_identity.aks_cluster[0].principal_id, null)
  sensitive   = true
}

output "aks_cluster_identity_client_id" {
  description = "Client ID of the module-managed aks_cluster UserAssigned control-plane identity, or null when it does not exist (see `aks_cluster_identity_principal_id`). Marked sensitive per the same conservative shape as `n8n_workload_uami_client_id`."
  value       = try(azurerm_user_assigned_identity.aks_cluster[0].client_id, null)
  sensitive   = true
}

output "aks_key_vault_secrets_provider_identity_client_id" {
  description = "Client ID of the identity the AKS Key Vault Secrets Provider add-on created, or null when the add-on is off or create_aks is false. Set it as `userAssignedIdentityID` in a SecretProviderClass that uses this identity. Marked sensitive per the same conservative shape as `n8n_workload_uami_client_id`."
  value       = try(azurerm_kubernetes_cluster.n8n[0].key_vault_secrets_provider[0].secret_identity[0].client_id, null)
  sensitive   = true
}

output "aks_key_vault_secrets_provider_identity_object_id" {
  description = "Object (principal) ID of the identity the AKS Key Vault Secrets Provider add-on created, or null when the add-on is off or create_aks is false. Use it to grant that identity access to a vault out-of-band. Marked sensitive per the same conservative shape as `n8n_workload_uami_principal_id`."
  value       = try(azurerm_kubernetes_cluster.n8n[0].key_vault_secrets_provider[0].secret_identity[0].object_id, null)
  sensitive   = true
}

# ── PostgreSQL ───────────────────────────────────────────────────────────
# Derived from `local.postgres_connection` (database.tf, section 3) rather
# than the `azurerm_postgresql_flexible_server.n8n[0]` resource directly, so
# the same four outputs are meaningful on both the managed and external
# database paths.

output "postgres_fqdn" {
  description = "Hostname n8n connects to for PostgreSQL — either the module-managed Flexible Server's private FQDN (`create_database = true`) or the caller-supplied `postgres_external_host` (`create_database = false`)."
  value       = local.postgres_connection.host
}

output "postgres_database_name" {
  description = "Database name n8n connects to — either the module-managed database (`create_database = true`, always `n8n`) or `postgres_external_database` (`create_database = false`)."
  value       = local.postgres_connection.database
}

output "postgres_admin_username" {
  description = "Username n8n authenticates to PostgreSQL with — either `var.pg_admin_username` (`create_database = true`) or `postgres_external_username` (`create_database = false`)."
  value       = local.postgres_connection.username
}

output "postgres_server_id" {
  description = "Resource ID of the module-managed PostgreSQL Flexible Server (`create_database = true`), for caller-owned scoping such as an `azurerm_management_lock` with `lock_level = \"CanNotDelete\"` (see docs/deletion-safety.md). Null when `create_database = false`."
  value       = var.create_database ? azurerm_postgresql_flexible_server.n8n[0].id : null
}

output "postgres_admin_password" {
  description = "Password n8n authenticates to PostgreSQL with — either the generated `random_password.postgres_admin` (`create_database = true`) or `postgres_external_password` (`create_database = false`). Explicitly null when `postgres_password_secret_ref` selects a caller-managed Kubernetes Secret instead, because Terraform never reads that Secret's value; also null when `postgres_password_write_only = true`, because the password never leaves the write-only `administrator_password_wo` argument for Terraform to expose. Marked sensitive."
  value       = local.postgres_connection.password
  sensitive   = true
}

# ── Redis ──────────────────────────────────────────────────────
# Derived from `local.redis_connection` (redis.tf, section 4) rather than
# the `azurerm_managed_redis.n8n[0]` resource directly, so the same outputs
# are meaningful on both the managed and external Redis paths.

output "redis_hostname" {
  description = "Hostname n8n and KEDA connect to for Redis — either the module-managed Azure Managed Redis instance's private hostname (`create_redis = true`) or the caller-supplied `redis_external_host` (`create_redis = false`)."
  value       = local.redis_connection.host
}

output "redis_port" {
  description = "Port n8n and KEDA connect to for Redis — either the module-managed instance's database port (`create_redis = true`) or `redis_external_port` (`create_redis = false`)."
  value       = local.redis_connection.port
}

output "redis_primary_access_key" {
  description = "Credential n8n and KEDA authenticate to Redis with — either the generated Azure Managed Redis primary access key (`create_redis = true`) or `redis_external_password` (`create_redis = false`). Explicitly null when `redis_password_secret_ref` selects a caller-managed Kubernetes Secret instead, because Terraform never reads that Secret's value. Marked sensitive."
  value       = local.redis_connection.password
  sensitive   = true
}

# ── Storage ───────────────────────────────────────────────────────────────

output "storage_account_name" {
  description = "Name of the Blob storage account n8n uses — the module-managed StorageV2 account (create_blob_storage = true, the default) or the caller-supplied existing_blob_storage_account_name (create_blob_storage = false)."
  value       = local.effective_blob_storage_account_name
}

output "storage_account_id" {
  description = "Resource ID of the module-managed Blob storage account (`create_blob_storage = true`), for caller-owned scoping such as an `azurerm_management_lock` with `lock_level = \"CanNotDelete\"` (see docs/deletion-safety.md). Null when `create_blob_storage = false`."
  value       = var.create_blob_storage ? azurerm_storage_account.n8n[0].id : null
}

output "azure_blob_container_name" {
  description = "Name of the private Azure Blob container n8n uses for binary data and optional Azure execution-data bundles — the module-managed container (create_blob_storage = true, the default) or the caller-supplied existing_blob_container_name (create_blob_storage = false)."
  value       = local.effective_blob_container_name
}

output "azure_blob_endpoint" {
  description = "Azure Blob endpoint n8n uses — the module-managed storage account endpoint (create_blob_storage = true, the default), a caller-supplied custom endpoint override, or the caller-supplied existing_blob_endpoint (create_blob_storage = false). Marked sensitive because custom endpoints may expose private topology names."
  value       = local.azure_blob_connection.endpoint
  sensitive   = true
}

output "n8n_encryption_key" {
  description = "Effective n8n encryption key that wraps every credential stored in n8n's database — the caller-supplied `var.n8n_encryption_key` when set, otherwise the module-generated key. Explicitly null when `n8n_encryption_key_secret_ref` selects a caller-managed Kubernetes Secret instead, because Terraform never reads that Secret's value. Also null when create_kubernetes_resources = false: the module generates no key in that mode and rejects var.n8n_encryption_key, so the cluster operator puts the key into the Secret the n8n_helm_values output names (n8n-encryption-secret, or the one n8n_encryption_key_secret_ref names) and backs it up from there. Back this up to a password manager immediately after the first apply — losing it makes existing credentials unrecoverable on any future deployment."
  value       = local.n8n_encryption_key
  sensitive   = true
}

# ── n8n workload and service discovery ───────────────────────────────────

output "n8n_namespace" {
  description = "Kubernetes namespace containing the n8n workload — the module-created namespace when create_namespace = true (the default) and create_kubernetes_resources = true, or the intended namespace name otherwise (the caller-supplied existing namespace when create_namespace = false, or the one the cluster operator must create in infrastructure-only mode)."
  # On the create_namespace = true path this deliberately reads the resource
  # attribute rather than the plan-time-constant local, so a caller's own
  # kubernetes_* resources referencing this output (e.g. the caller-managed
  # Secrets behind n8n_credentials_overwrite_secret_ref or
  # redis_password_secret_ref) get a dependency edge on the namespace. Without
  # it Terraform schedules them concurrently with the namespace on a cold
  # apply and they fail with `namespaces "n8n" not found`. The value is the
  # same string either way; only the graph edge differs. Mirrors the AWS
  # sibling's `namespace` output.
  value = (var.create_kubernetes_resources && var.create_namespace) ? kubernetes_namespace.n8n[0].metadata[0].name : local.n8n_namespace
}

output "n8n_helm_values" {
  description = "Values for the n8n Helm chart, as one YAML string: exactly what the module passes to its own n8n release. Meant for infrastructure-only mode (create_kubernetes_resources = false), where a cluster operator installs the chart: after terraform apply, pipe it to helm with `helm upgrade --install n8n <n8n_chart_repository output>/n8n --version <n8n_chart_version output> --namespace <n8n_namespace output> --values <(terraform output -raw n8n_helm_values)`, or write it to a file only you can read (e.g. one from `mktemp`). The release name (n8n) is fixed; the namespace comes from the n8n_namespace output (n8n_namespace, default \"n8n\"). In that mode the values name the Kubernetes Secrets the operator must create first (docs/infrastructure-only.md), rather than carrying those Secrets' contents. They can still carry credentials — the value is marked sensitive because, for example, a literal credential placed in n8n_extra_env would render into it — so do not commit the file to Git without checking it. The content follows the chart's values schema and changes with n8n_chart_version; it is not part of this module's compatibility promise beyond being valid for that chart version. Byte-identical to the stored Helm values on the default path (create_kubernetes_resources = true)."
  value       = local.n8n_helm_values
  sensitive   = true

  depends_on = [helm_release.n8n]

  # helm_release.n8n carries both rules below on the default path. With
  # create_kubernetes_resources = false the release has no instance and its
  # preconditions never run, so the output owns them there. Applied in that
  # mode only, so each path has one owner for each error. Keep this list in
  # step with the release's lifecycle block in n8n.tf.
  precondition {
    condition     = var.create_kubernetes_resources ? true : (length(var.n8n_worker_pools) > 0 ? local.n8n_chart_renders_worker_pools : true)
    error_message = local.n8n_worker_pools_chart_error
  }

  precondition {
    condition = var.create_kubernetes_resources ? true : (
      local.n8n_image_version_parts == null ? true : tonumber(local.n8n_image_version_parts[0]) >= 3
    )
    error_message = local.n8n_image_needs_n8n_3_error
  }
}

output "n8n_chart_repository" {
  description = "Repository of the n8n Helm chart: the n8n_chart_repository input, which the module's own n8n release installs from. In infrastructure-only mode (create_kubernetes_resources = false), the repository the cluster operator installs the chart from, together with n8n_chart_version and n8n_helm_values."
  value       = var.n8n_chart_repository

  depends_on = [helm_release.n8n]
}

output "n8n_chart_version" {
  description = "Version of the n8n Helm chart: the n8n_chart_version input, which the module's own n8n release installs. In infrastructure-only mode (create_kubernetes_resources = false), the version the cluster operator installs: n8n_helm_values is written for it, and the module's worker-pool and n8n-3.x checks only cover it."
  value       = var.n8n_chart_version

  depends_on = [helm_release.n8n]
}

output "n8n_keda_trigger_authentication_manifest" {
  description = "KEDA TriggerAuthentication manifest, as one YAML string, that the module applies as kubectl_manifest.keda_trigger_authentication. Meant for infrastructure-only mode (create_kubernetes_resources = false), where that resource has no instance: apply this manifest yourself (`kubectl apply -f <(terraform output -raw n8n_keda_trigger_authentication_manifest)`) after installing KEDA and before installing n8n from n8n_helm_values, since the chart-rendered worker ScaledObject references it by name. When Redis authentication is enabled, it points at the Redis Secret name and key n8n_helm_values also names — the operator creates both; for unauthenticated external Redis, the manifest carries no secretTargetRef and the ScaledObject's authenticationRef is empty. Not sensitive: it contains only a Secret name and key, never a credential value."
  value       = local.keda_trigger_authentication_yaml
}

output "n8n_appgw_rewrite_manifest" {
  description = "AGIC AzureApplicationGatewayRewrite manifest, as one YAML string, that the module applies as kubectl_manifest.appgw_rewrite_xff whenever create_kubernetes_resources = true and create_ingress = true (the defaults). Meant for infrastructure-only mode (create_kubernetes_resources = false), where that resource has no instance even though the Application Gateway and AGIC addon still exist: apply this manifest yourself (`kubectl apply -f <(terraform output -raw n8n_appgw_rewrite_manifest)`), and reference it from your own Ingress's annotations with `appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource: n8n-strip-xff-port` the same way the module's own Ingress does, or n8n_proxy_hops > 1 breaks and n8n's per-IP rate limiter sees `IP:port` instead of the client address (AGENTS.md delta 3). Null when create_ingress = false, since AGIC then has no rewrite rule set to attach it to."
  value       = var.create_ingress ? local.appgw_rewrite_xff_yaml : null
}

output "n8n_helm_release_name" {
  description = "Name of the n8n Helm release. A plan-known constant (\"n8n\") in both modes, since it is independent of whether the release exists."
  value       = "n8n"

  depends_on = [helm_release.n8n]
}

output "n8n_helm_release_revision" {
  description = "Revision number of the most recent successful n8n Helm install or upgrade. Null when create_kubernetes_resources = false: there is no module-managed release to report a revision for."
  value       = try(helm_release.n8n[0].metadata.revision, null)
}

output "n8n_image_tag" {
  description = "n8n application image tag the Helm release sends as image.tag, or null when none is sent and the chart's own default runs (its appVersion on upstream charts from 1.12.0, which moves with n8n_chart_version)."
  value       = var.n8n_image_tag

  # A bare variable has no dependency edge of its own; the depends_on keeps the
  # file's ordering contract (consumers see it only after the release exists).
  depends_on = [helm_release.n8n]
}

output "n8n_service_name" {
  description = "Name of the chart-rendered ClusterIP Service for n8n main pods. Point caller-owned editor and API ingress routes at this service. A plan-known constant (\"n8n-main\") in both modes."
  value       = "n8n-main"

  depends_on = [helm_release.n8n]
}

output "n8n_webhook_service_name" {
  description = "Name of the chart-rendered ClusterIP Service for dedicated webhook-processor pods. A plan-known constant (\"n8n-webhook-processor\") in both modes."
  value       = "n8n-webhook-processor"

  depends_on = [helm_release.n8n]
}

output "n8n_service_port" {
  description = "Port exposed by both chart-rendered n8n ClusterIP Services."
  value       = local.n8n_service_port

  depends_on = [helm_release.n8n]
}

output "n8n_webhook_path_prefixes" {
  description = "Complete path-prefix set caller-owned ingress must route to n8n_webhook_service_name before its main-service catch-all. The main pods run with production webhooks disabled and serve none of these, so a request that reaches them never runs a workflow: /webhook, /webhook-waiting, /form, /form-waiting, /mcp, and the Slack and Telegram human-in-the-loop callbacks /webhook-waiting-slack and /webhook-waiting-telegram. The two callbacks are separate paths, not sub-paths of /webhook-waiting. With whole-path-element matching, /webhook-waiting does not match either callback, so such a controller needs a rule for each."
  value       = local.n8n_webhook_path_prefixes

  depends_on = [helm_release.n8n]
}

output "n8n_test_webhook_path_prefixes" {
  description = "Editor test-mode path prefixes (test webhooks, Form Trigger test mode, MCP test mode) caller-owned ingress must route to n8n_service_name ahead of n8n_webhook_path_prefixes. Application Gateway matches string prefixes in declared order, so /webhook* would otherwise capture /webhook-test."
  value       = local.n8n_test_webhook_path_prefixes

  depends_on = [helm_release.n8n]
}

output "n8n_url" {
  description = "Canonical HTTPS URL for the n8n editor UI (N8N_EDITOR_BASE_URL). This is also the default webhook base unless n8n_webhook_url overrides it — see the n8n_webhook_url output for the effective advertised webhook base."
  value       = "https://${var.n8n_domain}"

  depends_on = [helm_release.n8n]
}

output "n8n_webhook_url" {
  description = "Effective HTTPS base URL n8n advertises as N8N_WEBHOOK_URL. Equals n8n_url unless the caller supplies var.n8n_webhook_url (port-aws-040-enhancements section 11), for example to advertise a separate public webhook host in examples/split-ingress."
  value       = local.n8n_effective_webhook_url

  depends_on = [helm_release.n8n]
}

# ── Application Gateway ingress ──────────────────────────────────────────

output "app_gateway_id" {
  description = "Resource ID of the module-managed Application Gateway. Null when create_ingress is false."
  value       = var.create_ingress ? azurerm_application_gateway.n8n[0].id : null
}

output "appgw_public_ip_address" {
  description = "Static public IPv4 address of the module-managed Application Gateway. Null for internal frontend mode or when create_ingress is false."
  value       = var.create_ingress && var.appgw_frontend_mode == "public" ? azurerm_public_ip.appgw[0].ip_address : null
}

output "appgw_private_ip_address" {
  description = "Private frontend IPv4 address of the module-managed Application Gateway. Null for public frontend mode or when create_ingress is false."
  value       = var.create_ingress && var.appgw_frontend_mode == "internal" ? azurerm_application_gateway.n8n[0].frontend_ip_configuration[0].private_ip_address : null
}

output "appgw_fqdn" {
  description = "Azure-assigned cloudapp.azure.com hostname of the public Application Gateway frontend. Null for internal frontend mode or when create_ingress is false."
  value       = var.create_ingress && var.appgw_frontend_mode == "public" ? azurerm_public_ip.appgw[0].fqdn : null
}
