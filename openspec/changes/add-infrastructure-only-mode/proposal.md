## Why

[terraform-aws-n8n #217](https://github.com/n8n-io/terraform-aws-n8n/pull/217)
(merged 2026-12-04) added `create_kubernetes_resources = false`: Terraform
provisions the cloud foundation only and makes no call to the Kubernetes API,
and the cluster operator installs the controllers and n8n with their own
tooling (Helm, Argo CD, Flux). Its description records that
`terraform-azurerm-n8n` and `terraform-google-n8n` do not have it yet. A
search of this repository for `create_kubernetes_resources`,
`infrastructure-only`, and `n8n_helm_values` finds nothing, so it is not
covered.

Azure already has per-layer ownership switches (`create_aks`, `install_keda`,
`create_namespace`, caller-managed Secret references, `create_ingress`,
`n8n_webhook_hpa_enabled`). None of them removes the Kubernetes/Helm provider
dependency: the n8n Helm release, its Secrets, and the KEDA
`TriggerAuthentication` are unconditional, so a caller who wants GitOps
ownership of everything inside the cluster must still configure those
providers and give the Terraform runner network access to the AKS API. This
is the gap #217 closes on AWS. Azure's version is a feature port, not a bug
fix, and several parts differ (see design).

## What changes

- New non-nullable `create_kubernetes_resources` (default `true`). When
  `false`, every `kubernetes_*`, `helm_release`, and `kubectl_manifest`
  resource in the root and in `modules/controllers` has zero instances, so
  `plan` and `apply` never contact the Kubernetes API and need no
  `kubernetes`, `helm`, or `kubectl` provider configuration.
- The Helm values move verbatim from `helm_release.n8n` into one local shared
  by the release and by new sensitive outputs `n8n_helm_values`,
  `n8n_chart_repository`, and `n8n_chart_version`.
- The release's two plan-time rules (worker-pool chart support, n8n 3.x image
  for chart 2.x) are mirrored as preconditions on `n8n_helm_values` that apply
  only when the mode is off.
- In the new mode the operator owns every application Secret. The module
  generates no encryption key or task-runner token and rejects the literal
  `n8n_license_key`, `n8n_encryption_key`, `azure_blob_connection_string`,
  `azure_blob_account_key`, `n8n_otel_exporter_otlp_headers`, and
  `n8n_log_streaming_destinations`, which would otherwise sit in state unused.
- New `n8n_otel_exporter_otlp_headers_secret_ref` (ported from AWS) and
  `n8n_log_streaming_destinations_secret_ref`, for credentials the operator
  keeps in their own Secrets. Both are non-optional `secretKeyRef`s and work
  in the default mode too.
- Two new outputs (not sensitive — each carries only Secret names/keys, never
  a credential value) carry the KEDA `TriggerAuthentication` manifest and
  the AGIC `AzureApplicationGatewayRewrite` manifest the module would have
  applied, so the operator reproduces the exact objects.
- Explicit `moved` blocks for the resources that gain a `count`.
- `examples/infrastructure-only`, `docs/infrastructure-only.md`,
  `tests/infrastructure-only.tftest.hcl`, and a smoke-test option for modes
  with no module-installed controllers.
- Default behavior is unchanged.

## Capabilities

### New capabilities

None.

### Modified capabilities

- `customer-managed-infrastructure`: the `create_kubernetes_resources`
  switch, its override semantics, and the operator-owned-Secrets contract.
- `n8n-workload-configuration`: the values and manifest outputs, and the
  mirrored preconditions.
- `deployment-examples`: the new `infrastructure-only` example.
- `module-verification`: the dedicated test suite, unconfigured-provider
  proof, and example/CI matrix entries.

## Impact

Touches `variables.tf`, `locals.tf`, `outputs.tf`, `n8n.tf`, `keda.tf`,
`controllers.tf`, `scaling.tf`, `observability.tf`, `ingress.tf`, `aks.tf`
(warm-up gate), a new `refactoring.tf`, `modules/controllers` (no new input
if the root passes `install_keda && create_kubernetes_resources`), the 12
example test suites if their mocks need `random`/`time`, a new example with
its own lock file, `scripts/check-example-parity.sh`, the CI matrices,
`openspec/init.sh`, `tests/scripts/smoke-test.sh`, README, `docs/`,
`AGENTS.md`, and `CHANGELOG.md`.

Minor-only per the repo's stability classification: six resource
addresses gain a `count`, covered by `moved` blocks; no existing default,
input, or output changes. Turning the toggle off on a running deployment makes
Terraform uninstall n8n and delete the namespace and Secrets it created; there
is no migration path and the docs say so. Verification is mocked plan-time;
a live AKS run is a separate task and is not required to complete the code.
