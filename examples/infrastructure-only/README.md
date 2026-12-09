# Infrastructure-only example

Provisions the Azure infrastructure for n8n and stops there. Terraform makes
no call to the Kubernetes API. A cluster operator installs KEDA and n8n with
tooling of their own, such as Helm, Argo CD, or Flux.

This is [`examples/small`](../small/) with two deliberate differences:
`create_kubernetes_resources = false`, and no `n8n_license_key` input (the
module rejects a literal license key in this mode, so this example exposes
`n8n_license_key_secret_ref` instead). The Application Gateway, WAF policy,
public IP, DNS records, AKS, PostgreSQL, Redis, and Blob storage are still
provisioned exactly as `examples/small` provisions them — only the
in-cluster objects (namespace, Secrets, Helm release, KEDA
`TriggerAuthentication`, Ingress) are left to the operator.

**`terraform apply` alone does not give you a running n8n.** That is the
point of this mode. Use it for a new deployment only: setting the toggle to
`false` on a running deployment makes Terraform uninstall n8n and the
in-cluster KEDA release and delete the Secrets and namespace it created. See
[`docs/infrastructure-only.md`](../../docs/infrastructure-only.md) before
you change this toggle on anything but a fresh deployment.

## What it creates

- Virtual network, five subnets (AKS, Application Gateway, PostgreSQL,
  Redis private endpoints, Blob private endpoints)
- AKS cluster and node pools
- PostgreSQL Flexible Server, Azure Managed Redis, a private Blob container
- The Application Gateway, WAF policy, public IP, and a public Azure DNS
  zone with an A-record for `n8n_domain`
- A self-signed TLS certificate in a lab Key Vault for the gateway listener
- Every identity and role assignment the module needs: the n8n workload
  identity and its federated credential, AGIC permissions

## What it leaves to the operator

- KEDA
- The namespace and the Kubernetes Secrets
- The n8n Helm release
- The webhook autoscaler, two PodDisruptionBudgets, the KEDA
  `TriggerAuthentication`, the AGIC rewrite custom resource, and the Ingress

[`docs/infrastructure-only.md`](../../docs/infrastructure-only.md) is the
reference for each of these: names, keys, and the values the module itself
would use.

## Prerequisites

- `kubectl` and `helm`, and an identity with access to the AKS cluster.
- This configuration has no `kubernetes`, `helm`, or `kubectl` provider
  block, and Terraform needs no cluster credentials. `terraform init` still
  downloads all three providers, because the module declares them.

## Apply

```bash
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars and set n8n_domain and public_dns_zone_name

terraform init
terraform apply
```

There is no `n8n_license_key` input. The module rejects a literal license
key in this mode, because it creates no Secret to put it in, so the key
would reach nothing.

Delegate the zone's name servers (`public_dns_zone_name_servers` output) at
your domain registrar so `n8n_domain` resolves publicly.

## After apply

These steps use `kubectl` and `helm`. Use the equivalent in your own
tooling.

1. Connect to the cluster. The `kubectl_config_command` output runs
   `az aks get-credentials --overwrite-existing`, which writes to your
   default kubeconfig (`~/.kube/config`) unless you pass `--file`. Use a
   separate file so your other cluster contexts stay untouched:

   ```bash
   export KUBECONFIG="$HOME/.kube/n8n-infrastructure-only"
   $(terraform output -raw kubectl_config_command) --file "$KUBECONFIG"
   ```

   Run the later steps in the same shell, so `kubectl` and `helm` use this
   file.

2. Install KEDA, then apply the `TriggerAuthentication` the chart's worker
   `ScaledObject` references:

   ```bash
   helm repo add kedacore https://kedacore.github.io/charts
   helm repo update
   helm upgrade --install keda kedacore/keda --namespace keda --create-namespace \
     --version 2.21.0

   NS=$(terraform output -raw n8n_namespace)
   kubectl create namespace "$NS"

   terraform output -raw n8n_keda_trigger_authentication_manifest | kubectl apply -f -
   ```

   `2.21.0` matches this module's `keda_chart_version` default
   (`variables.tf`). If your AKS cluster runs a Kubernetes version outside
   that release's tested window, pin a different KEDA version whose tested
   window covers it instead — see the `keda_chart_version` description for
   the current compatibility table.

3. Create the Secrets. Keep every secret out of process arguments, where
   other users of the machine can read them: each value goes into a file in
   a private directory first.

   ```bash
   umask 077
   SECRETS_DIR=$(mktemp -d)

   openssl rand -hex 32 | tr -d '\n' > "$SECRETS_DIR/encryption-key"
   openssl rand -hex 32 | tr -d '\n' > "$SECRETS_DIR/runner-token"
   terraform output -raw postgres_password > "$SECRETS_DIR/db-password"
   terraform output -raw redis_primary_access_key > "$SECRETS_DIR/redis-password"
   ```

   Put your n8n license key into `$SECRETS_DIR/license-key` yourself (for
   example from your password manager), with no trailing newline and
   without passing it on a command line — or skip it and pass
   `n8n_license_key_secret_ref`/`n8n_license_cert_secret_ref` instead.

   **Back up `$SECRETS_DIR/encryption-key` now**, before creating any
   Secret, to your password manager or secret store. It is the key n8n
   encrypts every stored credential with, and losing it makes them all
   unreadable. Terraform does not hold a copy: the `n8n_encryption_key`
   output is always null in this mode, so `terraform output` leaves it out
   and `terraform output -raw n8n_encryption_key` fails. Then create the
   Secrets:

   ```bash
   kubectl -n "$NS" create secret generic n8n-encryption-secret \
     --from-file=N8N_ENCRYPTION_KEY="$SECRETS_DIR/encryption-key"

   kubectl -n "$NS" create secret generic n8n-task-runners-secret \
     --from-file=N8N_RUNNERS_AUTH_TOKEN="$SECRETS_DIR/runner-token"

   kubectl -n "$NS" create secret generic n8n-db-secret \
     --from-file=password="$SECRETS_DIR/db-password"

   kubectl -n "$NS" create secret generic n8n-redis-secret \
     --from-file=password="$SECRETS_DIR/redis-password"

   kubectl -n "$NS" create secret generic n8n-license-secret \
     --from-file=license-key="$SECRETS_DIR/license-key"
   ```

   Skip the `n8n-license-secret` command above if you set
   `n8n_license_key_secret_ref` or `n8n_license_cert_secret_ref` in
   `terraform.tfvars` and create that Secret under your own name instead.

   If a command fails partway, rerun only the commands that failed, with
   the same `$SECRETS_DIR`. Do not generate the files again: a new
   encryption key no longer matches the one already stored. When every
   Secret exists, delete the directory with `rm -rf "$SECRETS_DIR"`. See
   [Secrets the operator creates](../../docs/infrastructure-only.md#secrets-the-operator-creates)
   for the full table, including the CA bundle Secret (when
   `n8n_extra_ca_pem` is set), the OTLP headers, and the log-streaming
   destinations references.

4. Install n8n. The release name `n8n` is fixed, because the workload
   identity's federated credential is bound to it and to the namespace:

   ```bash
   CHART_REPOSITORY=$(terraform output -raw n8n_chart_repository)
   CHART_VERSION=$(terraform output -raw n8n_chart_version)

   case "$CHART_REPOSITORY" in
   oci://*)
     terraform output -raw n8n_helm_values |
       helm upgrade --install n8n "$CHART_REPOSITORY/n8n" \
         --version "$CHART_VERSION" --namespace "$NS" --values -
     ;;
   *)
     terraform output -raw n8n_helm_values |
       helm upgrade --install n8n n8n --repo "$CHART_REPOSITORY" \
         --version "$CHART_VERSION" --namespace "$NS" --values -
     ;;
   esac
   ```

   The values are written for that chart version, so install exactly that
   one. The values go to Helm on standard input, so no copy is left on
   disk. If your tooling needs a file (for example for Argo CD or Flux),
   write it to a new file only you can read, and check it before you
   commit it to Git: the values can hold sensitive settings.

5. Apply the AGIC rewrite that strips the client port Application Gateway
   v2 appends to `X-Forwarded-For`:

   ```bash
   terraform output -raw n8n_appgw_rewrite_manifest | kubectl apply -f -
   ```

6. Create the webhook autoscaler, the two PodDisruptionBudgets, and your own
   Ingress attached to the module-managed Application Gateway through AGIC.
   [Objects outside the chart](../../docs/infrastructure-only.md#objects-outside-the-chart)
   has a ready-to-apply manifest for all four with this example's values.
   Replace the host with your `n8n_domain`, then apply it with
   `kubectl apply -f`. The Ingress in it already carries the annotations
   AGIC needs, including `appgw-ssl-certificate: appgw-ssl-cert` (without
   it, AGIC prunes the Ingress and no traffic reaches n8n) and the rewrite
   from step 5. If you write your own Ingress instead, see
   [`docs/ingress-options.md`](../../docs/ingress-options.md) for the
   path-prefix ordering, session affinity, and `N8N_PROXY_HOPS` contract it
   must reproduce.

7. To check the deployment with
   [`tests/scripts/smoke-test.sh`](../../tests/scripts/smoke-test.sh): step 2
   applies the module's own manifest, so the KEDA `TriggerAuthentication`
   check passes using the fixed name `n8n-redis-keda-auth` like the default
   path — do not rename it, since the chart's `ScaledObject`s reference that
   name directly and a rename breaks autoscaling. Run with
   `SMOKE_SKIP_OPERATOR_INSTALLED_CONTROLLERS=true` only if you manage KEDA
   outside this walkthrough entirely (for example, a separate Argo CD or
   Flux application the script cannot see into).

## Teardown

Remove the cluster side first, while the controllers are running: stop
Argo CD or Flux from recreating what you delete, then your Ingress, the
webhook `HorizontalPodAutoscaler`, and both `PodDisruptionBudget`s, then
n8n, then the AGIC rewrite custom resource, the `TriggerAuthentication`,
and KEDA, then every Secret you created and the namespaces from the
`n8n_namespace` output and your configured `keda_namespace` (default
`keda`) — deleting a namespace removes anything left in it. Then:

```bash
terraform destroy
```

See [Teardown](../../docs/infrastructure-only.md#teardown).

## Production considerations

This example is a reference deployment optimized for clean `apply` /
`destroy` cycles during evaluation. Review
[`examples/small`'s production considerations](../small/README.md#production-considerations)
before promoting this sizing to production; this example passes the same
inputs through.

<!-- The block below is auto-generated by terraform-docs. Run `terraform-docs markdown table --output-file README.md --output-mode inject .` to refresh it. -->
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
| [azurerm_key_vault.tls](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/key_vault) | resource |
| [azurerm_resource_group.n8n](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/resource_group) | resource |
| [azurerm_resource_group.network](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/resource_group) | resource |
| [azurerm_role_assignment.key_vault_operator](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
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
| <a name="input_aks_availability_zones"></a> [aks\_availability\_zones](#input\_aks\_availability\_zones) | Availability zones used by both AKS node pools. Restrict this list when the selected VM SKU is unavailable in one or more regional zones. | `list(string)` | <pre>[<br/>  "1",<br/>  "2",<br/>  "3"<br/>]</pre> | no |
| <a name="input_aks_maintenance_window_auto_upgrade"></a> [aks\_maintenance\_window\_auto\_upgrade](#input\_aks\_maintenance\_window\_auto\_upgrade) | Passed through to the root module's aks\_maintenance\_window\_auto\_upgrade. Null (the default) lets Azure pick any time for aks\_automatic\_upgrade\_channel upgrades. | <pre>object({<br/>    frequency    = string<br/>    interval     = number<br/>    duration     = number<br/>    start_time   = string<br/>    utc_offset   = optional(string, "+00:00")<br/>    day_of_week  = optional(string)<br/>    day_of_month = optional(number)<br/>    week_index   = optional(string)<br/>    start_date   = optional(string)<br/>    not_allowed = optional(list(object({<br/>      start = string<br/>      end   = string<br/>    })), [])<br/>  })</pre> | `null` | no |
| <a name="input_aks_maintenance_window_node_os"></a> [aks\_maintenance\_window\_node\_os](#input\_aks\_maintenance\_window\_node\_os) | Passed through to the root module's aks\_maintenance\_window\_node\_os. Null (the default) lets Azure pick any time for aks\_node\_os\_upgrade\_channel upgrades. | <pre>object({<br/>    frequency    = string<br/>    interval     = number<br/>    duration     = number<br/>    start_time   = string<br/>    utc_offset   = optional(string, "+00:00")<br/>    day_of_week  = optional(string)<br/>    day_of_month = optional(number)<br/>    week_index   = optional(string)<br/>    start_date   = optional(string)<br/>    not_allowed = optional(list(object({<br/>      start = string<br/>      end   = string<br/>    })), [])<br/>  })</pre> | `null` | no |
| <a name="input_aks_node_os_upgrade_channel"></a> [aks\_node\_os\_upgrade\_channel](#input\_aks\_node\_os\_upgrade\_channel) | Passed through to the root module's aks\_node\_os\_upgrade\_channel. Null (the default) uses the azurerm provider default, "NodeImage", which existing clusters already run. See the root variable's description for what each channel does to nodes. | `string` | `null` | no |
| <a name="input_aks_node_pools_follow_cluster_version"></a> [aks\_node\_pools\_follow\_cluster\_version](#input\_aks\_node\_pools\_follow\_cluster\_version) | Passed through to the root module's aks\_node\_pools\_follow\_cluster\_version. True (the default) makes a Kubernetes version change upgrade the control plane and then both node pools in the same apply. Set false to upgrade only the control plane from Terraform and upgrade the pools out of band with `az aks nodepool upgrade`. See docs/troubleshooting.md in the repository root. | `bool` | `true` | no |
| <a name="input_aks_node_vm_size"></a> [aks\_node\_vm\_size](#input\_aks\_node\_vm\_size) | Azure VM SKU for both AKS node pools. Confirm regional and zonal availability for the selected subscription before applying. | `string` | `"Standard_D2s_v5"` | no |
| <a name="input_blob_delete_retention_days"></a> [blob\_delete\_retention\_days](#input\_blob\_delete\_retention\_days) | Optional soft-delete retention window, in days, passed through to the root module's blob\_delete\_retention\_days. Null (the default) leaves Blob soft delete disabled, this example's current behavior. | `number` | `null` | no |
| <a name="input_common_tags"></a> [common\_tags](#input\_common\_tags) | Additional Azure tags applied to example and module resources. | `map(string)` | `{}` | no |
| <a name="input_friendly_name_prefix"></a> [friendly\_name\_prefix](#input\_friendly\_name\_prefix) | Lowercase alphanumeric prefix used for Azure resource names. Change it to avoid globally unique name collisions. | `string` | `"n8ninfra"` | no |
| <a name="input_location"></a> [location](#input\_location) | Azure region for the example. Confirm that the selected AKS, PostgreSQL, Redis, zone, and storage SKUs are available there. | `string` | `"eastus"` | no |
| <a name="input_n8n_domain"></a> [n8n\_domain](#input\_n8n\_domain) | Canonical fully-qualified domain for n8n. It must be the Azure DNS zone apex or a subdomain of public\_dns\_zone\_name. The operator's own Ingress serves this host. | `string` | n/a | yes |
| <a name="input_n8n_extra_ca_pem"></a> [n8n\_extra\_ca\_pem](#input\_n8n\_extra\_ca\_pem) | PEM-encoded CA certificate(s) n8n should trust for outbound TLS (TLS-inspecting proxy or private CA). Certificates only. Passed to the module; see https://github.com/n8n-io/terraform-azurerm-n8n/blob/main/docs/tls-proxy.md. Changing it rolls the n8n pods. | `string` | `null` | no |
| <a name="input_n8n_extra_env"></a> [n8n\_extra\_env](#input\_n8n\_extra\_env) | Additional non-secret environment variables for every n8n application container, passed through to the root module's n8n\_extra\_env. Empty (the default) adds none. For example, pin N8N\_INSTANCE\_ID here so an offline license certificate matches the deployment's instance ID. | <pre>list(object({<br/>    name  = string<br/>    value = string<br/>  }))</pre> | `[]` | no |
| <a name="input_n8n_image_tag"></a> [n8n\_image\_tag](#input\_n8n\_image\_tag) | n8n application image tag, passed straight through to the root module's n8n\_image\_tag. Null (the default) sends no tag, so the chart's own default runs. Pin a concrete version (for example "3.4.1") in production to upgrade n8n deliberately; see [docs/upgrading-n8n.md](../../docs/upgrading-n8n.md). | `string` | `null` | no |
| <a name="input_n8n_license_cert_secret_ref"></a> [n8n\_license\_cert\_secret\_ref](#input\_n8n\_license\_cert\_secret\_ref) | Caller-managed Kubernetes Secret (name and key) in the n8n namespace holding a base64-encoded offline license certificate, passed through to the root module's n8n\_license\_cert\_secret\_ref, for air-gapped or egress-restricted clusters. Mutually exclusive with n8n\_license\_key\_secret\_ref. Null (the default) keeps the online license-key path. | <pre>object({<br/>    name = string<br/>    key  = optional(string, "cert")<br/>  })</pre> | `null` | no |
| <a name="input_n8n_license_key_secret_ref"></a> [n8n\_license\_key\_secret\_ref](#input\_n8n\_license\_key\_secret\_ref) | Caller-managed Kubernetes Secret (name and key) in the n8n namespace holding the n8n Enterprise license key, passed through to the root module's n8n\_license\_key\_secret\_ref. The operator creates this Secret themselves following the README's walkthrough; Terraform never reads its value. Null (the default) leaves the fixed Secret name n8n-license-secret / key license-key from the n8n\_helm\_values output, which the operator can create directly without setting this input at all. | <pre>object({<br/>    name = string<br/>    key  = optional(string, "license-key")<br/>  })</pre> | `null` | no |
| <a name="input_n8n_main_hpa_min_replicas"></a> [n8n\_main\_hpa\_min\_replicas](#input\_n8n\_main\_hpa\_min\_replicas) | Minimum main replicas passed through to the root module's n8n\_main\_hpa\_min\_replicas, the sole topology selector. The default of 2 keeps this example on multi-main. Set to 1 to select single-main queue mode for a license without feat:multipleMainInstances (including Business licenses). | `number` | `2` | no |
| <a name="input_partner_id"></a> [partner\_id](#input\_partner\_id) | Azure Customer Usage Attribution (CUA) tracking ID for the azurerm provider's partner\_id, which Microsoft documents as the Terraform route. Defaults to n8n's Microsoft-issued tracking GUID; set to null to opt out, which sends no partner\_id and falls back to the ARM\_PARTNER\_ID environment variable. Accepts `<guid>`, `pid-<guid>`, or `pid-<guid>-partnercenter`. | `string` | `"f1198e81-0323-4ce9-9753-ed1a8c596b19"` | no |
| <a name="input_pg_backup_retention_days"></a> [pg\_backup\_retention\_days](#input\_pg\_backup\_retention\_days) | Number of days to retain automated PostgreSQL Flexible Server backups, passed through to the root module's pg\_backup\_retention\_days. The default of 7 matches this example's documented sizing (Azure enforces 7-35 days for Flexible Server; it cannot disable backups). | `number` | `7` | no |
| <a name="input_public_dns_zone_name"></a> [public\_dns\_zone\_name](#input\_public\_dns\_zone\_name) | Public Azure DNS zone created by this example. Delegate its output name servers at the domain registrar. | `string` | n/a | yes |
| <a name="input_resource_group_location"></a> [resource\_group\_location](#input\_resource\_group\_location) | Optional Azure metadata location for both resource groups. Defaults to location. Set this only when moving regional resources while retaining existing resource groups and global DNS zones. | `string` | `null` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_aks_cluster_name"></a> [aks\_cluster\_name](#output\_aks\_cluster\_name) | Name of the AKS cluster. |
| <a name="output_aks_resource_group"></a> [aks\_resource\_group](#output\_aks\_resource\_group) | Resource group containing AKS and the n8n managed services. |
| <a name="output_app_gateway_id"></a> [app\_gateway\_id](#output\_app\_gateway\_id) | Resource ID of the module-managed Application Gateway. |
| <a name="output_appgw_public_ip"></a> [appgw\_public\_ip](#output\_appgw\_public\_ip) | Public IPv4 address of the module-managed Application Gateway. The operator's own Ingress attaches to this same gateway through the AGIC addon. |
| <a name="output_azure_blob_container_name"></a> [azure\_blob\_container\_name](#output\_azure\_blob\_container\_name) | Name of the private Azure Blob container used for n8n binary and execution data. |
| <a name="output_kubectl_config_command"></a> [kubectl\_config\_command](#output\_kubectl\_config\_command) | Command that writes the AKS context into the local kubeconfig, so the operator can run the Helm install and kubectl apply commands above. |
| <a name="output_n8n_appgw_rewrite_manifest"></a> [n8n\_appgw\_rewrite\_manifest](#output\_n8n\_appgw\_rewrite\_manifest) | AGIC AzureApplicationGatewayRewrite manifest, as one YAML string, for the operator to apply alongside their own Ingress: `kubectl apply -f <(terraform output -raw n8n_appgw_rewrite_manifest)`. Required for n8n\_proxy\_hops > 1 to work; see AGENTS.md delta 3. |
| <a name="output_n8n_chart_repository"></a> [n8n\_chart\_repository](#output\_n8n\_chart\_repository) | Repository of the n8n Helm chart the operator installs. |
| <a name="output_n8n_chart_version"></a> [n8n\_chart\_version](#output\_n8n\_chart\_version) | Version of the n8n Helm chart the operator installs. |
| <a name="output_n8n_encryption_key"></a> [n8n\_encryption\_key](#output\_n8n\_encryption\_key) | Null in infrastructure-only mode: the module generates no encryption key. The operator supplies their own key in the n8n-encryption-secret Secret they create (see README.md and docs/infrastructure-only.md), and must back it up immediately — losing it makes every credential n8n stores unrecoverable. |
| <a name="output_n8n_helm_values"></a> [n8n\_helm\_values](#output\_n8n\_helm\_values) | Values for the n8n Helm chart, as one YAML string. Pipe it to Helm: append the chart name (`/n8n`) to an `oci://` n8n\_chart\_repository, or pass an `https://` one with `--repo`: `helm upgrade --install n8n <n8n_chart_repository>/n8n --version <n8n_chart_version> --namespace <n8n_namespace> --values <(terraform output -raw n8n_helm_values)`. See README.md and docs/infrastructure-only.md for the full walkthrough, including the Secrets this must create first. |
| <a name="output_n8n_keda_trigger_authentication_manifest"></a> [n8n\_keda\_trigger\_authentication\_manifest](#output\_n8n\_keda\_trigger\_authentication\_manifest) | KEDA TriggerAuthentication manifest, as one YAML string, for the operator to apply after installing KEDA and before installing n8n: `kubectl apply -f <(terraform output -raw n8n_keda_trigger_authentication_manifest)`. |
| <a name="output_n8n_namespace"></a> [n8n\_namespace](#output\_n8n\_namespace) | Kubernetes namespace the operator installs KEDA's TriggerAuthentication and the n8n Helm release into. |
| <a name="output_n8n_service_name"></a> [n8n\_service\_name](#output\_n8n\_service\_name) | Name of the chart-rendered ClusterIP Service for n8n main pods. Point the operator's Ingress catch-all and editor test-mode paths at this service. |
| <a name="output_n8n_service_port"></a> [n8n\_service\_port](#output\_n8n\_service\_port) | Port exposed by both chart-rendered n8n ClusterIP Services. |
| <a name="output_n8n_test_webhook_path_prefixes"></a> [n8n\_test\_webhook\_path\_prefixes](#output\_n8n\_test\_webhook\_path\_prefixes) | Editor test-mode path prefixes the operator's Ingress must route to n8n\_service\_name ahead of n8n\_webhook\_path\_prefixes. |
| <a name="output_n8n_url"></a> [n8n\_url](#output\_n8n\_url) | Canonical HTTPS URL for n8n. The self-signed example certificate causes browser warnings. |
| <a name="output_n8n_webhook_path_prefixes"></a> [n8n\_webhook\_path\_prefixes](#output\_n8n\_webhook\_path\_prefixes) | Path prefixes the operator's Ingress must route to n8n\_webhook\_service\_name before its main-service catch-all. |
| <a name="output_n8n_webhook_service_name"></a> [n8n\_webhook\_service\_name](#output\_n8n\_webhook\_service\_name) | Name of the chart-rendered ClusterIP Service for dedicated webhook-processor pods. Point the operator's Ingress production webhook paths at this service. |
| <a name="output_postgres_fqdn"></a> [postgres\_fqdn](#output\_postgres\_fqdn) | Private FQDN n8n connects to for PostgreSQL. |
| <a name="output_postgres_password"></a> [postgres\_password](#output\_postgres\_password) | Generated PostgreSQL administrator password. The operator needs this to populate the n8n-db-secret Secret they create. |
| <a name="output_public_dns_zone_name_servers"></a> [public\_dns\_zone\_name\_servers](#output\_public\_dns\_zone\_name\_servers) | Azure DNS name servers to delegate at the registrar. |
| <a name="output_redis_hostname"></a> [redis\_hostname](#output\_redis\_hostname) | Private hostname n8n and KEDA connect to for Redis. |
| <a name="output_redis_primary_access_key"></a> [redis\_primary\_access\_key](#output\_redis\_primary\_access\_key) | Generated Azure Managed Redis primary access key. The operator needs this to populate the n8n-redis-secret Secret they create. |
| <a name="output_storage_account_name"></a> [storage\_account\_name](#output\_storage\_account\_name) | Name of the private StorageV2 account holding the Azure Blob container. |
| <a name="output_tier_configuration"></a> [tier\_configuration](#output\_tier\_configuration) | Plan-known sizing decisions passed into the root module by this example. |
| <a name="output_tls_certificate_secret_id"></a> [tls\_certificate\_secret\_id](#output\_tls\_certificate\_secret\_id) | Versioned Key Vault Secret URI consumed by Application Gateway. |
<!-- END_TF_DOCS -->
