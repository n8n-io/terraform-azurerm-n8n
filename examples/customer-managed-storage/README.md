# Customer-managed storage example

Deploys n8n against a private Azure Blob storage account and container the module does not create or manage, demonstrating the `customer-managed-infrastructure` capability's Blob storage ownership boundary in isolation.

## How this differs from every other example

`azurerm_storage_account.existing` and `azurerm_storage_container.existing` in `main.tf` stand in for private Blob infrastructure a platform team already runs — private networking, a private DNS zone and link, and a private endpoint, all owned outside `module "n8n"`. The `module "n8n"` call sets `create_blob_storage = false` and supplies the account name, container name, container resource ID, and Blob endpoint. The module never inspects this account or container through a data source.

The module still creates its own n8n workload identity and grants that identity `Storage Blob Data Contributor`, scoped to the supplied container's resource ID — this is the one thing the module still owns on this path, because n8n's pods need a way to authenticate to Blob without a static credential. That role assignment requires the applying identity to hold role-assignment permission at the container's scope, which may sit in a different resource group or subscription than the module's own resource group.

AKS, PostgreSQL, Azure Managed Redis, and ingress remain module-managed here to keep this example scoped to the Blob storage ownership boundary alone. See `examples/customer-managed-cluster`, `examples/customer-managed-redis`, and `examples/customer-managed-everything` for the other boundaries.

## Apply

1. Copy `terraform.tfvars.example` to `terraform.tfvars` and replace the placeholders.
2. Run `terraform init` and `terraform apply`. The caller-owned storage account uses Azure AD data-plane authorization (`shared_access_key_enabled = false`), so this example grants its own applying identity `Storage Blob Data Contributor` and waits for RBAC propagation before creating the container, the same pattern `examples/small` uses for the module-managed path.
3. Point your own DNS at `appgw_public_ip` once you are ready to move off the self-signed certificate.

The root default writes binary data to private Azure Blob and requires the separate `feat:binaryDataAz` n8n Enterprise entitlement. Select `database` instead if that entitlement is unavailable; PostgreSQL is the durable queue-mode fallback. 0.1.0 does not support n8n's inline-memory `default` mode or a shared-filesystem mode.

## Production considerations

| Module input | Default | Purpose |
| ------------- | ------- | ------- |
| `pg_backup_retention_days` | `7` | Days Azure retains automated PostgreSQL Flexible Server backups. Azure enforces a 7-35 day range and does not allow disabling backups. |

`blob_delete_retention_days` does not apply to this example: the Blob container above is caller-owned (`create_blob_storage = false`), so its own platform team configures Blob soft delete, not this module.

See [`docs/build-time-decisions.md`](../../docs/build-time-decisions.md) for root-module settings to decide before the first `terraform apply`, and for changes that disrupt or replace resources on an existing deployment.

## Reference

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.13 |
| <a name="requirement_azurerm"></a> [azurerm](#requirement\_azurerm) | >= 5.5.0, < 6.0.0 |
| <a name="requirement_helm"></a> [helm](#requirement\_helm) | ~> 3.0 |
| <a name="requirement_kubectl"></a> [kubectl](#requirement\_kubectl) | >= 1.14 |
| <a name="requirement_kubernetes"></a> [kubernetes](#requirement\_kubernetes) | ~> 3.0 |
| <a name="requirement_random"></a> [random](#requirement\_random) | ~> 3.0 |
| <a name="requirement_time"></a> [time](#requirement\_time) | ~> 0.14 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_azurerm"></a> [azurerm](#provider\_azurerm) | >= 5.5.0, < 6.0.0 |
| <a name="provider_random"></a> [random](#provider\_random) | ~> 3.0 |
| <a name="provider_time"></a> [time](#provider\_time) | ~> 0.14 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_n8n"></a> [n8n](#module\_n8n) | ../.. | n/a |
| <a name="module_tls_self_signed"></a> [tls\_self\_signed](#module\_tls\_self\_signed) | ../../modules/tls-self-signed | n/a |

## Resources

| Name | Type |
| ---- | ---- |
| [azurerm_key_vault.tls](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/key_vault) | resource |
| [azurerm_private_dns_zone.blob](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/private_dns_zone) | resource |
| [azurerm_private_dns_zone_virtual_network_link.blob](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/private_dns_zone_virtual_network_link) | resource |
| [azurerm_private_endpoint.blob](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/private_endpoint) | resource |
| [azurerm_resource_group.n8n](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/resource_group) | resource |
| [azurerm_resource_group.network](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/resource_group) | resource |
| [azurerm_role_assignment.key_vault_operator](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.terraform_blob_data_contributor](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_storage_account.existing](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/storage_account) | resource |
| [azurerm_storage_container.existing](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/storage_container) | resource |
| [azurerm_subnet.aks](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/subnet) | resource |
| [azurerm_subnet.appgw](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/subnet) | resource |
| [azurerm_subnet.postgres](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/subnet) | resource |
| [azurerm_subnet.private_endpoints](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/subnet) | resource |
| [azurerm_subnet.redis](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/subnet) | resource |
| [azurerm_virtual_network.n8n](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/virtual_network) | resource |
| [random_string.key_vault_suffix](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/string) | resource |
| [random_string.storage_suffix](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/string) | resource |
| [time_sleep.key_vault_rbac](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.storage_rbac](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [azurerm_client_config.current](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/data-sources/client_config) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_aks_api_authorized_ip_ranges"></a> [aks\_api\_authorized\_ip\_ranges](#input\_aks\_api\_authorized\_ip\_ranges) | Operator and CI IPv4 CIDRs allowed to reach the public AKS API. Empty leaves it unrestricted and is not recommended for production. | `list(string)` | `[]` | no |
| <a name="input_aks_automatic_upgrade_channel"></a> [aks\_automatic\_upgrade\_channel](#input\_aks\_automatic\_upgrade\_channel) | Passed through to the root module's aks\_automatic\_upgrade\_channel. Null (the default) keeps today's behavior (no AKS auto-upgrade channel). "patch", "stable", and "rapid" require aks\_kubernetes\_version to be a minor alias such as "1.36", never an exact patch such as "1.36.5"; the root module's default, "1.36", already is one. This example does not expose aks\_kubernetes\_version as its own input, so to pin or raise it (for example after "stable" or "rapid" moves the cluster to a newer minor) set `aks_kubernetes_version = "1.37"`, using the cluster's running minor, in the module "n8n" block of main.tf. See the root variable's description and docs/troubleshooting.md in the repository root before setting "stable" or "rapid". | `string` | `null` | no |
| <a name="input_aks_availability_zones"></a> [aks\_availability\_zones](#input\_aks\_availability\_zones) | Availability zones used by both AKS node pools. Set to an empty list when the selected region or SKU does not support zones. | `list(string)` | <pre>[<br/>  "1",<br/>  "2",<br/>  "3"<br/>]</pre> | no |
| <a name="input_aks_maintenance_window_auto_upgrade"></a> [aks\_maintenance\_window\_auto\_upgrade](#input\_aks\_maintenance\_window\_auto\_upgrade) | Passed through to the root module's aks\_maintenance\_window\_auto\_upgrade. Null (the default) lets Azure pick any time for aks\_automatic\_upgrade\_channel upgrades. | <pre>object({<br/>    frequency    = string<br/>    interval     = number<br/>    duration     = number<br/>    start_time   = string<br/>    utc_offset   = optional(string, "+00:00")<br/>    day_of_week  = optional(string)<br/>    day_of_month = optional(number)<br/>    week_index   = optional(string)<br/>    start_date   = optional(string)<br/>    not_allowed = optional(list(object({<br/>      start = string<br/>      end   = string<br/>    })), [])<br/>  })</pre> | `null` | no |
| <a name="input_aks_maintenance_window_node_os"></a> [aks\_maintenance\_window\_node\_os](#input\_aks\_maintenance\_window\_node\_os) | Passed through to the root module's aks\_maintenance\_window\_node\_os. Null (the default) lets Azure pick any time for aks\_node\_os\_upgrade\_channel upgrades. | <pre>object({<br/>    frequency    = string<br/>    interval     = number<br/>    duration     = number<br/>    start_time   = string<br/>    utc_offset   = optional(string, "+00:00")<br/>    day_of_week  = optional(string)<br/>    day_of_month = optional(number)<br/>    week_index   = optional(string)<br/>    start_date   = optional(string)<br/>    not_allowed = optional(list(object({<br/>      start = string<br/>      end   = string<br/>    })), [])<br/>  })</pre> | `null` | no |
| <a name="input_aks_node_os_upgrade_channel"></a> [aks\_node\_os\_upgrade\_channel](#input\_aks\_node\_os\_upgrade\_channel) | Passed through to the root module's aks\_node\_os\_upgrade\_channel. Null (the default) uses the azurerm provider default, "NodeImage", which existing clusters already run. See the root variable's description for what each channel does to nodes. | `string` | `null` | no |
| <a name="input_aks_node_vm_size"></a> [aks\_node\_vm\_size](#input\_aks\_node\_vm\_size) | Azure VM SKU for both AKS node pools. Confirm that the selected SKU supports the requested availability zones in the target region. | `string` | `"Standard_D4s_v4"` | no |
| <a name="input_common_tags"></a> [common\_tags](#input\_common\_tags) | Additional Azure tags applied to example and module resources. | `map(string)` | `{}` | no |
| <a name="input_friendly_name_prefix"></a> [friendly\_name\_prefix](#input\_friendly\_name\_prefix) | Lowercase alphanumeric prefix used for Azure resource names. Change it to avoid globally unique name collisions. | `string` | `"n8ncms"` | no |
| <a name="input_location"></a> [location](#input\_location) | Azure region for the example. Confirm that the selected AKS, PostgreSQL, Redis, zone, and storage SKUs are available there. | `string` | `"eastus"` | no |
| <a name="input_n8n_domain"></a> [n8n\_domain](#input\_n8n\_domain) | Fully-qualified domain name for n8n. This example issues its own lab-grade self-signed certificate for it (main.tf); replace that with a real certificate before production use. | `string` | n/a | yes |
| <a name="input_n8n_extra_ca_pem"></a> [n8n\_extra\_ca\_pem](#input\_n8n\_extra\_ca\_pem) | PEM-encoded CA certificate(s) n8n should trust for outbound TLS (TLS-inspecting proxy or private CA). Certificates only. Passed to the module; see https://github.com/n8n-io/terraform-azurerm-n8n/blob/main/docs/tls-proxy.md. Changing it rolls the n8n pods. | `string` | `null` | no |
| <a name="input_n8n_extra_env"></a> [n8n\_extra\_env](#input\_n8n\_extra\_env) | Additional non-secret environment variables for the main, worker, and webhook-processor application containers (not the task-runner sidecars), for example HTTP\_PROXY, HTTPS\_PROXY, and NO\_PROXY for an egress proxy. Passed to the module; see https://github.com/n8n-io/terraform-azurerm-n8n/blob/main/docs/tls-proxy.md. | <pre>list(object({<br/>    name  = string<br/>    value = string<br/>  }))</pre> | `[]` | no |
| <a name="input_n8n_license_key"></a> [n8n\_license\_key](#input\_n8n\_license\_key) | n8n Enterprise license activation key. | `string` | n/a | yes |
| <a name="input_n8n_main_hpa_min_replicas"></a> [n8n\_main\_hpa\_min\_replicas](#input\_n8n\_main\_hpa\_min\_replicas) | Minimum main replicas passed through to the root module's n8n\_main\_hpa\_min\_replicas, the sole topology selector. The default of 2 keeps this example on multi-main. Set to 1 to select single-main queue mode for a license without feat:multipleMainInstances (including Business licenses); other selected features, such as Azure Blob binary/execution-data entitlements, still require their own license grants and are not affected by this setting. | `number` | `2` | no |
| <a name="input_partner_id"></a> [partner\_id](#input\_partner\_id) | Azure Customer Usage Attribution (CUA) tracking ID for the azurerm provider's partner\_id, which Microsoft documents as the Terraform route. Defaults to n8n's Microsoft-issued tracking GUID; set to null to opt out, which sends no partner\_id and falls back to the ARM\_PARTNER\_ID environment variable. Accepts `<guid>`, `pid-<guid>`, or `pid-<guid>-partnercenter`. | `string` | `"f1198e81-0323-4ce9-9753-ed1a8c596b19"` | no |
| <a name="input_pg_backup_retention_days"></a> [pg\_backup\_retention\_days](#input\_pg\_backup\_retention\_days) | Number of days to retain automated PostgreSQL Flexible Server backups, passed through to the root module's pg\_backup\_retention\_days. Azure enforces a range of 7–35 days for Flexible Server. | `number` | `7` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_aks_cluster_name"></a> [aks\_cluster\_name](#output\_aks\_cluster\_name) | Name of the AKS cluster. |
| <a name="output_appgw_public_ip"></a> [appgw\_public\_ip](#output\_appgw\_public\_ip) | Public IPv4 address of the module-managed Application Gateway. |
| <a name="output_azure_blob_container_name"></a> [azure\_blob\_container\_name](#output\_azure\_blob\_container\_name) | Name of the caller-owned private Blob container used for n8n binary and execution data. |
| <a name="output_kubectl_config_command"></a> [kubectl\_config\_command](#output\_kubectl\_config\_command) | Command that writes the AKS context into the local kubeconfig. |
| <a name="output_main_hpa_min_replicas"></a> [main\_hpa\_min\_replicas](#output\_main\_hpa\_min\_replicas) | Effective main-topology floor passed to the root module's n8n\_main\_hpa\_min\_replicas. |
| <a name="output_n8n_encryption_key"></a> [n8n\_encryption\_key](#output\_n8n\_encryption\_key) | Generated n8n encryption key. Back it up to a password manager immediately after the first apply. |
| <a name="output_n8n_url"></a> [n8n\_url](#output\_n8n\_url) | Canonical HTTPS URL for n8n. The self-signed example certificate causes browser warnings. |
| <a name="output_n8n_workload_uami_client_id"></a> [n8n\_workload\_uami\_client\_id](#output\_n8n\_workload\_uami\_client\_id) | Client ID of the module-owned n8n workload identity granted Storage Blob Data Contributor on the caller-owned container above. |
| <a name="output_namespace"></a> [namespace](#output\_namespace) | Kubernetes namespace containing n8n. |
| <a name="output_pg_backup_retention_days"></a> [pg\_backup\_retention\_days](#output\_pg\_backup\_retention\_days) | Effective PostgreSQL backup retention (days) passed to the root module's pg\_backup\_retention\_days. |
| <a name="output_postgres_fqdn"></a> [postgres\_fqdn](#output\_postgres\_fqdn) | Private FQDN n8n connects to for PostgreSQL. |
| <a name="output_postgres_password"></a> [postgres\_password](#output\_postgres\_password) | Generated PostgreSQL administrator password. Back it up in a secret manager. |
| <a name="output_redis_hostname"></a> [redis\_hostname](#output\_redis\_hostname) | Private hostname n8n and KEDA connect to for Redis. |
| <a name="output_storage_account_name"></a> [storage\_account\_name](#output\_storage\_account\_name) | Name of the caller-owned StorageV2 account the module targets via create\_blob\_storage = false. |
<!-- END_TF_DOCS -->
