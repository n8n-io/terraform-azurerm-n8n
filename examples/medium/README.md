# Medium example

A sustained-production reference tier with more warm AKS and n8n capacity than `small`, larger PostgreSQL and Redis SKUs, ZRS Blob storage, and autoscaling Application Gateway capacity.

## Sizing

| Concern | Configuration |
|---|---|
| AKS | Two pools, `Standard_D8s_v5`, 3 to 10 nodes per pool, Standard SKU tier |
| n8n main | 3 to 16 replicas, 1500m CPU and 3 Gi memory requests |
| n8n webhook | 4 to 24 replicas, 500m CPU and 1 Gi memory requests |
| n8n workers | 4 to 30 replicas, concurrency limit 300 per worker, 750m CPU and 2 Gi memory requests |
| PostgreSQL | `GP_Standard_D4s_v3`, 128 GB, 14-day backups |
| Redis | `Balanced_B5`, single replica |
| Storage | Private Azure Blob with ZRS |
| Ingress | WAF_v2 autoscaling from 2 to 10 instances |

At all workload ceilings, the configured CPU requests remain below the module's modeled supply from two 10-node D8s_v5 pools. This is not a throughput guarantee. Benchmark representative workflows and inspect memory, database connections, queue latency, and external API latency.

## Apply

Copy `terraform.tfvars.example` to `terraform.tfvars`, replace the placeholders, then run `terraform init` and `terraform apply`. Delegate `terraform output -json public_dns_zone_name_servers` at your registrar.

The included Key Vault certificate is self-signed. Replace it with the Let's Encrypt helper or a certificate from your public key infrastructure before production.

This example also enables the AKS Key Vault Secrets Provider add-on, without granting it access to any vault: the shared `azurerm_key_vault.tls` vault holds the gateway's TLS certificate, whose private key the add-on identity could read as a secret. Grant that identity `Key Vault Secrets User` on a separate vault that holds only the secrets you sync. The example also prepares KMS etcd encryption: it creates a dedicated vault with purge protection (`azurerm_key_vault.kms`) and a KMS key in it (`azurerm_key_vault_key.aks_kms`), and grants the cluster's own identity access to that vault, without turning KMS on yet. The KMS key has its own vault because the grant covers the whole vault, and in the TLS vault it would also cover the gateway certificate's key. See [Delivering secrets from Azure Key Vault](../../docs/customer-managed-infrastructure.md#delivering-secrets-from-azure-key-vault) for the `SecretProviderClass` pattern and the two-apply sequence that turns KMS on.

**Upgrading an existing deployment of this example.** The next apply changes a running deployment in three ways. Review the plan before you apply:

- The AKS cluster identity switches from `SystemAssigned` to the module-managed `aks_cluster` UserAssigned identity. This is an in-place update, not a cluster replacement. The identity also gets `Network Contributor` on the AKS subnet and `Key Vault Crypto User` on the new KMS vault.
- A new Key Vault (`azurerm_key_vault.kms`) with purge protection is created. Azure cannot turn purge protection off again, so after a `terraform destroy` this vault cannot be purged and its name stays reserved until the 7-day soft-delete retention ends.
- The Key Vault Secrets Provider add-on is installed on the cluster.

The same apply also moves `helm_release.n8n` to chart `2.0.0`, the module's
new default. With `n8n_image_tag = null` (this example's default) it also
upgrades n8n from `2.43.5` to `3.4.1` across n8n 3.0's one-way database
migration — run n8n's Migration Report and back up PostgreSQL together with
the encryption key first. A 2.x image tag is rejected with chart 2.0.0, so the
upgrade cannot be split; pin `n8n_image_tag` to an n8n 3.x version to choose it deliberately. See
[Moving from chart 1.16.0 to 2.0.0](../../docs/upgrading-n8n.md#moving-from-chart-1160-to-200).

The root default writes binary data to private Azure Blob and requires the separate `feat:binaryDataAz` n8n Enterprise entitlement. Select `database` instead if that entitlement is unavailable; PostgreSQL is the durable queue-mode fallback. 0.1.0 does not support n8n's inline-memory `default` mode or a shared-filesystem mode.

## Cost and operational caveats

The warm node floor, the AKS Standard tier, larger PostgreSQL and Redis SKUs, ZRS storage, and Application Gateway autoscaling make this materially more expensive than `small`. The Standard tier adds a per-cluster hourly charge for the financially backed API server SLA. On an existing deployment of this example that predates `aks_sku_tier`, the next apply upgrades the cluster from Free to Standard in place. The AKS API server can be unavailable for up to about a minute during that update, so apply it without other changes where possible; see [Changing `aks_sku_tier` briefly interrupts the AKS API server](../../docs/troubleshooting.md#changing-aks_sku_tier-briefly-interrupts-the-aks-api-server). Zone-redundant storage does not replace backups. PostgreSQL HA remains disabled in this tier. Use `large` when database or Redis availability, connection pressure, or substantially higher pod ceilings require those controls.

See [the tier comparison](../README.md).

## Production considerations

| Module input | Default | Purpose |
| --- | --- | --- |
| `pg_backup_retention_days` | `14` | Days Azure retains automated PostgreSQL Flexible Server backups. Azure enforces a 7-35 day range; this tier doubles the module's 7-day default for extra recovery headroom. |
| `aks_sku_tier` | `"Standard"` (fixed) | AKS SKU tier. Fixed in this tier's `local.tier` in `main.tf`, not an example variable, so it cannot be set from `terraform.tfvars`. Overrides the module's `"Free"` default so the cluster's API server has a financially backed SLA. |
| `blob_delete_retention_days` | `null` | Optional Blob soft-delete retention window, in days (1-365). `null` leaves soft delete disabled, so a deleted blob or container is immediately unrecoverable. |

`pg_backup_retention_days` and `blob_delete_retention_days` can both be changed in place after the first apply. See [`docs/build-time-decisions.md`](../../docs/build-time-decisions.md) for root-module settings to decide before the first `terraform apply`, and for changes that disrupt or replace resources on an existing deployment.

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
| [azurerm_dns_zone.public](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/dns_zone) | resource |
| [azurerm_key_vault.kms](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/key_vault) | resource |
| [azurerm_key_vault.tls](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/key_vault) | resource |
| [azurerm_key_vault_key.aks_kms](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/key_vault_key) | resource |
| [azurerm_resource_group.n8n](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/resource_group) | resource |
| [azurerm_resource_group.network](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/resource_group) | resource |
| [azurerm_role_assignment.key_vault_operator](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.kms_key_vault_operator](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.terraform_blob_data_contributor](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_subnet.aks](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/subnet) | resource |
| [azurerm_subnet.appgw](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/subnet) | resource |
| [azurerm_subnet.postgres](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/subnet) | resource |
| [azurerm_subnet.private_endpoints](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/subnet) | resource |
| [azurerm_subnet.redis](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/subnet) | resource |
| [azurerm_virtual_network.n8n](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/virtual_network) | resource |
| [random_string.key_vault_suffix](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/string) | resource |
| [time_sleep.key_vault_rbac](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.storage_rbac](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [azurerm_client_config.current](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/data-sources/client_config) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_aks_api_authorized_ip_ranges"></a> [aks\_api\_authorized\_ip\_ranges](#input\_aks\_api\_authorized\_ip\_ranges) | Operator and CI IPv4 CIDRs allowed to reach the public AKS API. Empty leaves it unrestricted and is not recommended for production. | `list(string)` | `[]` | no |
| <a name="input_aks_automatic_upgrade_channel"></a> [aks\_automatic\_upgrade\_channel](#input\_aks\_automatic\_upgrade\_channel) | Passed through to the root module's aks\_automatic\_upgrade\_channel. Null (the default) keeps today's behavior (no AKS auto-upgrade channel). "patch", "stable", and "rapid" require aks\_kubernetes\_version to be a minor alias such as "1.36", never an exact patch such as "1.36.5"; the root module's default, "1.36", already is one. This example does not expose aks\_kubernetes\_version as its own input, so to pin or raise it (for example after "stable" or "rapid" moves the cluster to a newer minor) set `aks_kubernetes_version = "1.37"`, using the cluster's running minor, in the module "n8n" block of main.tf. See the root variable's description and docs/troubleshooting.md in the repository root before setting "stable" or "rapid". | `string` | `null` | no |
| <a name="input_aks_maintenance_window_auto_upgrade"></a> [aks\_maintenance\_window\_auto\_upgrade](#input\_aks\_maintenance\_window\_auto\_upgrade) | Passed through to the root module's aks\_maintenance\_window\_auto\_upgrade. Null (the default) lets Azure pick any time for aks\_automatic\_upgrade\_channel upgrades. | <pre>object({<br/>    frequency    = string<br/>    interval     = number<br/>    duration     = number<br/>    start_time   = string<br/>    utc_offset   = optional(string, "+00:00")<br/>    day_of_week  = optional(string)<br/>    day_of_month = optional(number)<br/>    week_index   = optional(string)<br/>    start_date   = optional(string)<br/>    not_allowed = optional(list(object({<br/>      start = string<br/>      end   = string<br/>    })), [])<br/>  })</pre> | `null` | no |
| <a name="input_aks_maintenance_window_node_os"></a> [aks\_maintenance\_window\_node\_os](#input\_aks\_maintenance\_window\_node\_os) | Passed through to the root module's aks\_maintenance\_window\_node\_os. Null (the default) lets Azure pick any time for aks\_node\_os\_upgrade\_channel upgrades. | <pre>object({<br/>    frequency    = string<br/>    interval     = number<br/>    duration     = number<br/>    start_time   = string<br/>    utc_offset   = optional(string, "+00:00")<br/>    day_of_week  = optional(string)<br/>    day_of_month = optional(number)<br/>    week_index   = optional(string)<br/>    start_date   = optional(string)<br/>    not_allowed = optional(list(object({<br/>      start = string<br/>      end   = string<br/>    })), [])<br/>  })</pre> | `null` | no |
| <a name="input_aks_node_os_upgrade_channel"></a> [aks\_node\_os\_upgrade\_channel](#input\_aks\_node\_os\_upgrade\_channel) | Passed through to the root module's aks\_node\_os\_upgrade\_channel. Null (the default) uses the azurerm provider default, "NodeImage", which existing clusters already run. See the root variable's description for what each channel does to nodes. | `string` | `null` | no |
| <a name="input_blob_delete_retention_days"></a> [blob\_delete\_retention\_days](#input\_blob\_delete\_retention\_days) | Optional soft-delete retention window, in days, for the module-managed Blob storage account, passed through to the root module. Null (the default) leaves soft delete disabled. | `number` | `null` | no |
| <a name="input_common_tags"></a> [common\_tags](#input\_common\_tags) | Additional Azure tags applied to example and module resources. | `map(string)` | `{}` | no |
| <a name="input_friendly_name_prefix"></a> [friendly\_name\_prefix](#input\_friendly\_name\_prefix) | Lowercase alphanumeric prefix used for Azure resource names. Change it to avoid globally unique name collisions. | `string` | `"n8nmedium"` | no |
| <a name="input_location"></a> [location](#input\_location) | Azure region for the example. Confirm that the selected AKS, PostgreSQL, Redis, zone, and storage SKUs are available there. | `string` | `"eastus"` | no |
| <a name="input_n8n_domain"></a> [n8n\_domain](#input\_n8n\_domain) | Canonical fully-qualified domain for n8n. It must be the Azure DNS zone apex or a subdomain of public\_dns\_zone\_name. | `string` | n/a | yes |
| <a name="input_n8n_extra_ca_pem"></a> [n8n\_extra\_ca\_pem](#input\_n8n\_extra\_ca\_pem) | PEM-encoded CA certificate(s) n8n should trust for outbound TLS (TLS-inspecting proxy or private CA). Certificates only. Passed to the module; see https://github.com/n8n-io/terraform-azurerm-n8n/blob/main/docs/tls-proxy.md. Changing it rolls the n8n pods. | `string` | `null` | no |
| <a name="input_n8n_extra_env"></a> [n8n\_extra\_env](#input\_n8n\_extra\_env) | Additional non-secret environment variables for the main, worker, and webhook-processor application containers (not the task-runner sidecars), for example HTTP\_PROXY, HTTPS\_PROXY, and NO\_PROXY for an egress proxy. Passed to the module; see https://github.com/n8n-io/terraform-azurerm-n8n/blob/main/docs/tls-proxy.md. | <pre>list(object({<br/>    name  = string<br/>    value = string<br/>  }))</pre> | `[]` | no |
| <a name="input_n8n_image_tag"></a> [n8n\_image\_tag](#input\_n8n\_image\_tag) | n8n application image tag, passed straight through to the root module's n8n\_image\_tag. Null (the default) sends no tag, so the chart's own default runs: its appVersion (3.4.1 at the module's default chart 2.0.0), which moves only when the module's n8n\_chart\_version moves, so upgrading the module can also upgrade n8n across its database migrations. Pin a concrete version (for example "3.4.1") in production to upgrade n8n deliberately; see [docs/upgrading-n8n.md](../../docs/upgrading-n8n.md). | `string` | `null` | no |
| <a name="input_n8n_license_key"></a> [n8n\_license\_key](#input\_n8n\_license\_key) | n8n Enterprise license activation key. | `string` | n/a | yes |
| <a name="input_n8n_main_hpa_min_replicas"></a> [n8n\_main\_hpa\_min\_replicas](#input\_n8n\_main\_hpa\_min\_replicas) | Minimum main replicas passed through to the root module's n8n\_main\_hpa\_min\_replicas, the sole topology selector. The default of 3 keeps this example on multi-main. Set to 1 to select single-main queue mode for a license without feat:multipleMainInstances (including Business licenses); other selected features, such as Azure Blob binary/execution-data entitlements, still require their own license grants and are not affected by this setting. | `number` | `3` | no |
| <a name="input_partner_id"></a> [partner\_id](#input\_partner\_id) | Azure Customer Usage Attribution (CUA) tracking ID for the azurerm provider's partner\_id, which Microsoft documents as the Terraform route. Defaults to n8n's Microsoft-issued tracking GUID; set to null to opt out, which sends no partner\_id and falls back to the ARM\_PARTNER\_ID environment variable. Accepts `<guid>`, `pid-<guid>`, or `pid-<guid>-partnercenter`. | `string` | `"f1198e81-0323-4ce9-9753-ed1a8c596b19"` | no |
| <a name="input_pg_backup_retention_days"></a> [pg\_backup\_retention\_days](#input\_pg\_backup\_retention\_days) | Number of days to retain automated PostgreSQL Flexible Server backups, passed through to the root module. The medium tier defaults to 14. Azure enforces a range of 7-35 days for Flexible Server. | `number` | `14` | no |
| <a name="input_public_dns_zone_name"></a> [public\_dns\_zone\_name](#input\_public\_dns\_zone\_name) | Public Azure DNS zone created by this example. Delegate its output name servers at the domain registrar. | `string` | n/a | yes |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_aks_cluster_name"></a> [aks\_cluster\_name](#output\_aks\_cluster\_name) | Name of the AKS cluster. |
| <a name="output_aks_resource_group"></a> [aks\_resource\_group](#output\_aks\_resource\_group) | Resource group containing AKS and the n8n managed services. |
| <a name="output_appgw_public_ip"></a> [appgw\_public\_ip](#output\_appgw\_public\_ip) | Public IPv4 address of the module-managed Application Gateway. |
| <a name="output_azure_blob_container_name"></a> [azure\_blob\_container\_name](#output\_azure\_blob\_container\_name) | Name of the private Azure Blob container used for n8n binary and execution data. Consumed by tests/scripts/smoke-test.sh. |
| <a name="output_blob_delete_retention_days"></a> [blob\_delete\_retention\_days](#output\_blob\_delete\_retention\_days) | Value of var.blob\_delete\_retention\_days passed into the root module's blob\_delete\_retention\_days input. |
| <a name="output_kubectl_config_command"></a> [kubectl\_config\_command](#output\_kubectl\_config\_command) | Command that writes the AKS context into the local kubeconfig. |
| <a name="output_n8n_encryption_key"></a> [n8n\_encryption\_key](#output\_n8n\_encryption\_key) | Generated n8n encryption key. Back it up to a password manager immediately after the first apply. |
| <a name="output_n8n_url"></a> [n8n\_url](#output\_n8n\_url) | Canonical HTTPS URL for n8n. The self-signed example certificate causes browser warnings. |
| <a name="output_n8n_webhook_path_prefixes"></a> [n8n\_webhook\_path\_prefixes](#output\_n8n\_webhook\_path\_prefixes) | Complete path-prefix set the Ingress routes to the webhook-processor service. Consumed by tests/scripts/smoke-test.sh to verify webhook route ownership. |
| <a name="output_namespace"></a> [namespace](#output\_namespace) | Kubernetes namespace containing n8n. |
| <a name="output_postgres_fqdn"></a> [postgres\_fqdn](#output\_postgres\_fqdn) | Private FQDN n8n connects to for PostgreSQL. |
| <a name="output_postgres_password"></a> [postgres\_password](#output\_postgres\_password) | Generated PostgreSQL administrator password. Back it up in a secret manager. |
| <a name="output_public_dns_zone_name_servers"></a> [public\_dns\_zone\_name\_servers](#output\_public\_dns\_zone\_name\_servers) | Azure DNS name servers to delegate at the registrar. |
| <a name="output_redis_hostname"></a> [redis\_hostname](#output\_redis\_hostname) | Private hostname n8n and KEDA connect to for Redis. |
| <a name="output_storage_account_name"></a> [storage\_account\_name](#output\_storage\_account\_name) | Name of the private StorageV2 account holding the Azure Blob container. Consumed by tests/scripts/smoke-test.sh to verify Azure Blob access. |
| <a name="output_tier_configuration"></a> [tier\_configuration](#output\_tier\_configuration) | Plan-known sizing decisions passed into the root module by this example. |
| <a name="output_tls_certificate_secret_id"></a> [tls\_certificate\_secret\_id](#output\_tls\_certificate\_secret\_id) | Versioned Key Vault Secret URI consumed by Application Gateway. |
<!-- END_TF_DOCS -->
