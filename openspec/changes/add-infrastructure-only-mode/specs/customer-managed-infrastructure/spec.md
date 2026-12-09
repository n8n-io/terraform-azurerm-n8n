## ADDED Requirements

### Requirement: Infrastructure-only mode

The root module SHALL expose a non-nullable `create_kubernetes_resources`
input that defaults to `true`. When it is `false`, the root module and
`modules/controllers` SHALL create no `kubernetes_*`, `helm_release`, or
`kubectl_manifest` resource, SHALL create no generated Kubernetes credential,
and SHALL make no call to the Kubernetes API. Azure resources, including the
AKS cluster, Application Gateway, DNS records, PostgreSQL, Redis, Blob storage,
identities, and the workload federated credential, SHALL continue to follow
their own inputs. When it is `true`, behavior SHALL be unchanged.

#### Scenario: Keep the default unchanged

- **WHEN** a caller does not set `create_kubernetes_resources`
- **THEN** the plan SHALL contain the same resources as before this change,
  with no change to the n8n Helm release values

#### Scenario: Plan with no Kubernetes providers

- **WHEN** `create_kubernetes_resources = false` and the `kubernetes`, `helm`,
  and `kubectl` providers have no configuration and no kubeconfig exists
- **THEN** `terraform plan` and `terraform apply` SHALL succeed for the
  resources the mode keeps

#### Scenario: Override ownership toggles

- **WHEN** `create_kubernetes_resources = false` and `install_keda`,
  `create_namespace`, or `n8n_webhook_hpa_enabled` are left at their defaults
- **THEN** no KEDA, namespace, or HPA resource SHALL exist and no
  `existing_keda_prerequisites_confirmed` attestation SHALL be required

#### Scenario: Keep Azure ingress and DNS

- **WHEN** `create_kubernetes_resources = false` and `create_ingress = true`
- **THEN** the Application Gateway, public IP, and any selected DNS records
  SHALL still be planned and the in-cluster Ingress and AGIC rewrite resource
  SHALL NOT

### Requirement: Operator-owned application Secrets

When `create_kubernetes_resources = false`, the module SHALL generate no n8n
encryption key and no task-runner token, and SHALL reject at plan time any
literal credential it could not place: `n8n_license_key`, `n8n_encryption_key`,
`azure_blob_connection_string`, `azure_blob_account_key`,
`n8n_otel_exporter_otlp_headers`, and a non-empty
`n8n_log_streaming_destinations`. It SHALL also require
`n8n_log_streaming_destinations_secret_ref` when
`n8n_log_streaming_managed_by_env` is true. The `*_secret_ref` inputs SHALL
remain accepted and SHALL select the Secret names that appear in the exported
values. The module SHALL create no `n8n-env-secret` in this mode.

#### Scenario: Reject a literal Blob credential

- **WHEN** `create_kubernetes_resources = false` and
  `azure_blob_connection_string` or `azure_blob_account_key` is set
- **THEN** the module SHALL fail at plan time and the message SHALL point to
  workload identity

#### Scenario: Managed log streaming needs a destinations ref

- **WHEN** `create_kubernetes_resources = false`,
  `n8n_log_streaming_managed_by_env = true`, and
  `n8n_log_streaming_destinations_secret_ref` is null
- **THEN** the module SHALL fail at plan time

#### Scenario: Reject a literal license key

- **WHEN** `create_kubernetes_resources = false` and `n8n_license_key` is set
- **THEN** the module SHALL fail at plan time with a message naming the
  operator-owned Secret

#### Scenario: Generate nothing

- **WHEN** `create_kubernetes_resources = false`
- **THEN** the `n8n_encryption_key` output SHALL be null and the module SHALL
  create no `random_password` for the encryption key or task-runner token

### Requirement: Infrastructure-only state boundary

The documentation SHALL state that setting `create_kubernetes_resources =
false` on a deployment that already has in-cluster resources makes Terraform
destroy them, that the mode is for new deployments, and that no migration path
is provided.

#### Scenario: Read the toggle warning

- **WHEN** an operator reads `docs/infrastructure-only.md` or the input's
  description
- **THEN** both SHALL state the destroy behavior before describing the mode
