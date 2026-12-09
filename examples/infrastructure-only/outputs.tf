# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

output "tier_configuration" {
  description = "Plan-known sizing decisions passed into the root module by this example."
  value       = local.tier
}

# ── For the operator's Helm install ───────────────────────────────────────

output "n8n_namespace" {
  description = "Kubernetes namespace the operator installs KEDA's TriggerAuthentication and the n8n Helm release into."
  value       = module.n8n.n8n_namespace
}

output "n8n_helm_values" {
  description = "Values for the n8n Helm chart, as one YAML string. Pipe it to Helm: append the chart name (`/n8n`) to an `oci://` n8n_chart_repository, or pass an `https://` one with `--repo`: `helm upgrade --install n8n <n8n_chart_repository>/n8n --version <n8n_chart_version> --namespace <n8n_namespace> --values <(terraform output -raw n8n_helm_values)`. See README.md and docs/infrastructure-only.md for the full walkthrough, including the Secrets this must create first."
  value       = module.n8n.n8n_helm_values
  sensitive   = true
}

output "n8n_chart_repository" {
  description = "Repository of the n8n Helm chart the operator installs."
  value       = module.n8n.n8n_chart_repository
}

output "n8n_chart_version" {
  description = "Version of the n8n Helm chart the operator installs."
  value       = module.n8n.n8n_chart_version
}

output "n8n_keda_trigger_authentication_manifest" {
  description = "KEDA TriggerAuthentication manifest, as one YAML string, for the operator to apply after installing KEDA and before installing n8n: `kubectl apply -f <(terraform output -raw n8n_keda_trigger_authentication_manifest)`."
  value       = module.n8n.n8n_keda_trigger_authentication_manifest
}

output "n8n_appgw_rewrite_manifest" {
  description = "AGIC AzureApplicationGatewayRewrite manifest, as one YAML string, for the operator to apply alongside their own Ingress: `kubectl apply -f <(terraform output -raw n8n_appgw_rewrite_manifest)`. Required for n8n_proxy_hops > 1 to work; see AGENTS.md delta 3."
  value       = module.n8n.n8n_appgw_rewrite_manifest
}

# ── For the operator's own Ingress ────────────────────────────────────────

output "n8n_service_name" {
  description = "Name of the chart-rendered ClusterIP Service for n8n main pods. Point the operator's Ingress catch-all and editor test-mode paths at this service."
  value       = module.n8n.n8n_service_name
}

output "n8n_webhook_service_name" {
  description = "Name of the chart-rendered ClusterIP Service for dedicated webhook-processor pods. Point the operator's Ingress production webhook paths at this service."
  value       = module.n8n.n8n_webhook_service_name
}

output "n8n_service_port" {
  description = "Port exposed by both chart-rendered n8n ClusterIP Services."
  value       = module.n8n.n8n_service_port
}

output "n8n_webhook_path_prefixes" {
  description = "Path prefixes the operator's Ingress must route to n8n_webhook_service_name before its main-service catch-all."
  value       = module.n8n.n8n_webhook_path_prefixes
}

output "n8n_test_webhook_path_prefixes" {
  description = "Editor test-mode path prefixes the operator's Ingress must route to n8n_service_name ahead of n8n_webhook_path_prefixes."
  value       = module.n8n.n8n_test_webhook_path_prefixes
}

output "n8n_url" {
  description = "Canonical HTTPS URL for n8n. The self-signed example certificate causes browser warnings."
  value       = module.n8n.n8n_url
}

# ── Application Gateway (still module-managed; design.md decision 2) ──────

output "appgw_public_ip" {
  description = "Public IPv4 address of the module-managed Application Gateway. The operator's own Ingress attaches to this same gateway through the AGIC addon."
  value       = module.n8n.appgw_public_ip_address
}

output "app_gateway_id" {
  description = "Resource ID of the module-managed Application Gateway."
  value       = module.n8n.app_gateway_id
}

# ── Cluster access and Azure foundation ────────────────────────────────────

output "aks_cluster_name" {
  description = "Name of the AKS cluster."
  value       = module.n8n.aks_cluster_name
}

output "aks_resource_group" {
  description = "Resource group containing AKS and the n8n managed services."
  value       = azurerm_resource_group.n8n.name
}

output "kubectl_config_command" {
  description = "Command that writes the AKS context into the local kubeconfig, so the operator can run the Helm install and kubectl apply commands above."
  value       = "az aks get-credentials --name ${module.n8n.aks_cluster_name} --resource-group ${azurerm_resource_group.n8n.name} --overwrite-existing"
}

output "public_dns_zone_name_servers" {
  description = "Azure DNS name servers to delegate at the registrar."
  value       = azurerm_dns_zone.public.name_servers
}

output "postgres_password" {
  description = "Generated PostgreSQL administrator password. The operator needs this to populate the n8n-db-secret Secret they create."
  value       = module.n8n.postgres_admin_password
  sensitive   = true
}

output "postgres_fqdn" {
  description = "Private FQDN n8n connects to for PostgreSQL."
  value       = module.n8n.postgres_fqdn
}

output "redis_hostname" {
  description = "Private hostname n8n and KEDA connect to for Redis."
  value       = module.n8n.redis_hostname
}

output "redis_primary_access_key" {
  description = "Generated Azure Managed Redis primary access key. The operator needs this to populate the n8n-redis-secret Secret they create."
  value       = module.n8n.redis_primary_access_key
  sensitive   = true
}

output "n8n_encryption_key" {
  description = "Null in infrastructure-only mode: the module generates no encryption key. The operator supplies their own key in the n8n-encryption-secret Secret they create (see README.md and docs/infrastructure-only.md), and must back it up immediately — losing it makes every credential n8n stores unrecoverable."
  value       = module.n8n.n8n_encryption_key
  sensitive   = true
}

output "storage_account_name" {
  description = "Name of the private StorageV2 account holding the Azure Blob container."
  value       = module.n8n.storage_account_name
}

output "azure_blob_container_name" {
  description = "Name of the private Azure Blob container used for n8n binary and execution data."
  value       = module.n8n.azure_blob_container_name
}

output "tls_certificate_secret_id" {
  description = "Versioned Key Vault Secret URI consumed by Application Gateway."
  value       = module.tls_self_signed.app_gateway_tls_cert_secret_id
  sensitive   = true
}
