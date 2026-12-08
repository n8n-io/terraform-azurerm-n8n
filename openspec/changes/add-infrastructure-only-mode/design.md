## Context

Source: terraform-aws-n8n #217 (merged 2026-12-04). Its shape: one boolean
gates every Kubernetes-API resource; the Helm values become a local read by
the release and by an output; the release's preconditions get twins on the
output; the operator owns the Secrets; four `moved` blocks cover the new
`count`s; the AWS PR verified the result with a mocked suite, an
unconfigured-provider `plan`/`apply`, a live default-path upgrade, and a live
infrastructure-only deploy.

Azure state as read from this checkout (chart `2.0.0`, module `0.2.0`):

| Resource (file) | Today | Infrastructure-only |
|---|---|---|
| `module.controllers` KEDA namespace and release (`controllers.tf`) | `install_keda` | `install_keda && create_kubernetes_resources` |
| `kubectl_manifest.keda_trigger_authentication` (`keda.tf`) | always | none |
| `kubernetes_namespace.n8n` (`n8n.tf`) | `create_namespace` | none |
| `kubernetes_service_account_v1.n8n` | `n8n_image_pull_secrets` non-empty | none |
| `kubernetes_secret.n8n_db` / `n8n_redis` / `n8n_license` / `n8n_encryption_key` / `n8n_task_runners`, `kubernetes_secret_v1.n8n_env` / `n8n_ca_bundle` | per Secret-ref switches; `n8n_task_runners` and `n8n_env` always | none |
| `random_password.n8n_encryption_key`, `random_password.n8n_task_runners_token` | fallback / always | none |
| `helm_release.n8n` | always | none |
| `time_sleep.n8n_helm_settle`, `kubernetes_pod_disruption_budget_v1.n8n_webhook` / `n8n_worker`, `kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook` | per toggles | none |
| `kubernetes_deployment_v1.redis_exporter`, `kubernetes_service_v1.redis_exporter` | `redis_exporter_enabled` | none |
| `kubectl_manifest.appgw_rewrite_xff`, `kubernetes_ingress_v1.n8n` (`ingress.tf`) | `create_ingress` | none |
| `time_sleep.aks_api_warmup` (`aks.tf`) | `create_aks` | none (nothing left to wait for) |
| AKS, node pools, Application Gateway, WAF, public IP, PostgreSQL, Redis, Blob, identities, federated credential, role assignments, DNS A records | as today | as today |

The caller-owned examples under `examples/customer-managed-*` and
`examples/split-ingress` carry their own Kubernetes resources; they are
unaffected.

## Decisions

1. **One switch, `create_kubernetes_resources`, default `true`,
   `nullable = false`.** Name matches the AWS sibling so the three modules
   keep one vocabulary. It follows the existing ownership convention from
   `add-customer-managed-modularity` section 1 (plan-known, defaults to module
   ownership). It overrides `install_keda`, `create_namespace`,
   `n8n_webhook_hpa_enabled`, the two PDB toggles, `redis_exporter_enabled`,
   and the Secret-creating toggles. Terraform cannot tell a default `true`
   from an explicit one, so the override is silent, as on AWS; the docs and
   variable description say so. The existing
   `install_keda = false` rule that requires
   `existing_keda_prerequisites_confirmed` is skipped in this mode, since the
   operator owns KEDA by construction.

2. **Azure keeps the Application Gateway and its DNS records.** AWS skips
   Route 53 alias records and the ALB lookup because a controller creates the
   ALB from the Ingress. On Azure the gateway, public IP, WAF policy, and the
   `azurerm_dns_a_record` / `azurerm_private_dns_a_record` targets are Azure
   resources the module owns independently of any Kubernetes object, so they
   stay governed by `create_ingress` and the DNS toggles. Only the in-cluster
   `kubernetes_ingress_v1.n8n` and the AGIC rewrite resource go. This keeps
   the operator's Ingress addressable at a stable, module-created frontend and
   keeps DNS Terraform-managed. `create_ingress` is **not** overridden.

3. **Values in one local, released and exported unchanged.**
   `local.n8n_helm_values = yamlencode(merge({...}))` moves verbatim out of
   `helm_release.n8n.values`; the release becomes
   `count = create_kubernetes_resources ? 1 : 0` with
   `values = [local.n8n_helm_values]`. The byte-identity of the output and the
   release's stored values is a required test and a live check, as on AWS.
   The output is `sensitive = true`: it carries Redis and PostgreSQL endpoints,
   image pull Secret names, and OTLP endpoints. Exposing the chart's values
   schema as an output ties its content to `n8n_chart_version`; this is
   accepted because the alternative is a parallel hand-written values file
   that drifts from the roughly 200 module inputs.

4. **Twin preconditions on the output, applied only when there is no
   release.** Both rules in `helm_release.n8n`'s `lifecycle` (worker-pool chart
   support, n8n 3.x image) are repeated on `output "n8n_helm_values"` under
   `var.create_kubernetes_resources ? true : (...)`, reusing
   `local.n8n_worker_pools_chart_error` and `local.n8n_image_needs_n8n_3_error`.
   A comment on each side names the other. Nothing mechanical enforces the
   pairing (AWS has the same residual risk); a test per rule covers each
   side.

5. **Operator-owned Secrets; hard validation, not a warning; refs, not an
   output.** The repo's convention for ignored inputs is a non-failing
   `check`. For secrets the module cannot place anywhere, a warning is wrong:
   a literal would still be written to Terraform state while doing nothing.
   In this mode validation rejects non-null `n8n_license_key` and
   `n8n_encryption_key` (as on AWS), and also
   `azure_blob_connection_string` and `azure_blob_account_key` (workload
   identity already works in the mode; a ref can be added later on request),
   the literal `n8n_otel_exporter_otlp_headers`, and a non-empty literal
   `n8n_log_streaming_destinations`. The module generates no encryption key and
   no task-runner token, and creates no `n8n-env-secret`.

   Two new inputs carry the credentials that still need to reach n8n, shaped
   like AWS's `n8n_otel_exporter_otlp_headers_secret_ref`:
   `n8n_otel_exporter_otlp_headers_secret_ref` (ported; default key
   `headers`) and `n8n_log_streaming_destinations_secret_ref` (new; default
   key `destinations`). Each is `object({ name = string, key = optional(string) })`,
   mutually exclusive with its literal, accepted in both modes, and rendered
   into `env.shared` as a `secretKeyRef`. In the default mode it replaces the
   module-owned `n8n-env-secret` entry for that name, which keeps the value
   out of Terraform state. The module never reads the Secret.
   `n8n_log_streaming_managed_by_env = true` in the mode requires the
   destinations ref, because otherwise n8n's UI goes read-only with no
   destinations (Jan's point; the validation is this change's assumption).

   **`optional` follows ownership.** `local.n8n_secret_env_refs` sets
   `optional = true` today so a pod mid-rollout survives a key the module
   removed from its own `n8n-env-secret`. That is wrong for a Secret the
   operator owns: a forgotten key would start pods silently without the
   variable. Refs to caller-owned Secrets (the two new refs) are non-optional;
   only the module-owned `n8n-env-secret` entries stay optional.

   `n8n_extra_ca_pem` stays legal: it is a public certificate, and the
   module only hashes it into the `checksum/extra-ca` pod annotation; the
   operator creates the `n8n-ca-bundle-secret` Secret themselves. The existing
   `*_secret_ref` inputs stay legal and change which Secret name appears in
   the values. The docs list every Secret name and key the values reference
   (`n8n-db-secret`, the Redis secret, the license, encryption, task-runner,
   and CA bundle Secrets, plus any ref above) with the module output that
   supplies each value (`postgres_admin_password`, `redis_primary_access_key`).

   **Rejected alternative: a sensitive `n8n_env_secret_data` output.** In the
   mode the four literals reach no resource, so the output would be the only
   thing writing them to state (unlike `postgres_admin_password`, which the
   Azure resource already holds), it would be a public output to remove once
   refs land, and it contradicts rejecting the license and encryption key
   literals in the same mode.

6. **KEDA and rewrite manifests as outputs.** Azure has two CRD-backed
   objects the operator would otherwise have to hand-write, and the chart's
   worker `ScaledObject` references the `TriggerAuthentication` by name: the
   KEDA `TriggerAuthentication` (`local.keda_trigger_authentication_yaml`,
   already a string local) and the AGIC `AzureApplicationGatewayRewrite`
   that fixes `X-Forwarded-For` (AGENTS.md delta 3; without it
   `n8n_proxy_hops > 1` breaks and n8n's per-IP rate limiter sees `IP:port`).
   Exposing the same strings as outputs
   (`n8n_keda_trigger_authentication_manifest`,
   `n8n_appgw_rewrite_manifest`) is a smaller surface than documenting
   hand-copied YAML. `modules/controllers` needs no new input:
   the root passes `install_keda && create_kubernetes_resources`, which is
   enough because the submodule's only resources are the KEDA namespace and
   release. (AWS added an input there because its submodule owns four
   controllers and a StorageClass.)

7. **Provider independence is a requirement, proven.** With every
   Kubernetes-API resource at `count = 0`, an unconfigured `kubernetes`,
   `helm`, and `kubectl` provider must plan and apply cleanly. The AWS PR
   verified this with an isolated configuration at the locked provider
   versions; Azure repeats it. Existing output and `depends_on` references to
   `helm_release.n8n` and `kubernetes_namespace.n8n` become `try(...[0], null)`
   / `one(...)` forms, and the helm-release-derived outputs
   (`n8n_helm_release_name`, `n8n_helm_release_revision`, the two service
   names) keep a plan-known value where it is a constant (`"n8n"`) and are
   `null` where it is a release attribute (`revision`). The warm-up gate
   (`time_sleep.aks_api_warmup`) is gated off: nothing in the mode needs the
   API to be ready, and the operator waits on their own.

8. **Explicit `moved` blocks.** Terraform infers the move for a resource that
   only gains a `count` (the AWS PR notes this and adds blocks anyway for
   explicitness). Azure adds `refactoring.tf` with blocks for
   `helm_release.n8n`, `random_password.n8n_task_runners_token`,
   `kubernetes_secret.n8n_task_runners`, `kubernetes_secret_v1.n8n_env`,
   `time_sleep.n8n_helm_settle`, and `kubectl_manifest.keda_trigger_authentication`.
   AGENTS.md currently states the pre-release boundary promised no `moved`
   blocks; the module has since released `0.2.0`, so that sentence needs
   updating in the same change.

9. **`kubernetes_secret.n8n_redis` and the `redis_exporter` are the subtle
   cases.** The exporter's Redis password and the KEDA authentication both read
   the module-owned Redis Secret. In this mode neither exists, so the exporter
   is gated off (the Redis metrics sidecar becomes the operator's
   concern, listed in the docs) and the `TriggerAuthentication` manifest output
   points at the same Secret name and key the operator creates.

## Risks

- **Toggling off on a live deployment is destructive**: Terraform uninstalls
  n8n and deletes the namespace and the Secrets it created. There is no
  migration path; the docs state this and recommend the mode only for new
  deployments (or after `terraform state rm` of the in-cluster resources,
  which the docs describe as unsupported).
- **Twin preconditions can drift** (decision 4).
- **Silent override** of `install_keda`/`create_namespace` and related toggles
  (decision 1).
- **Values are a public contract by side effect.** Chart schema changes show
  up in `n8n_helm_values` output; the output description says its content
  follows `n8n_chart_version`.
- **AGIC permissions remain Terraform-owned** while the Ingress is the
  operator's: the AKS add-on and gateway still work, but the Ingress the
  operator writes must keep the module's annotations and path-ordering
  contract (`docs/ingress-options.md`). The example README derives it from
  outputs.
- Verification is mocked and plan-time. No live AKS run is assumed; task 9 is
  explicit about that.

## Applicability against the AWS PR

| AWS item | Azure |
|---|---|
| `create_kubernetes_resources` switch | Ported |
| Helm values local + `n8n_helm_values` / chart repository / version outputs | Ported |
| Twin preconditions on the output | Ported |
| Reject literal license/encryption key | Ported, plus the Blob credentials, literal OTLP headers, and literal log-streaming destinations |
| `n8n_otel_exporter_otlp_headers_secret_ref` (AWS, already on `main`) | Ported; missing on Azure today, so this is alignment |
| `n8n_log_streaming_destinations_secret_ref` | New on Azure; not on AWS yet (documented AWS gap) |
| Four `moved` blocks | Ported, six on Azure |
| `modules/controllers` `create_kubernetes_resources` input | Not needed: root passes `install_keda && create_kubernetes_resources` |
| LBC, Cluster Autoscaler, metrics-server, StorageClass gating | Not applicable: AKS provides them |
| Route 53 alias records and ALB lookup skipped | Not applicable: gateway and DNS stay (decision 2) |
| `SMOKE_SKIP_STORAGECLASS` | Replaced by a smoke-test option for no module-installed KEDA/Ingress |
| EKS access entries for an operator identity | Not applicable: Azure RBAC/AAD role assignment is the caller's; documented, not implemented |
| `examples/infrastructure-only` (Redis TLS/AUTH on by default) | Ported, with Managed Redis (always TLS, access key) |
| All 12 example suites mock `random`/`time` | Check each; add only where a suite plans a changed resource |

## Resolved with the AWS maintainer (Jan)

- `n8n_encryption_key` stays a `null` output in the mode, as on AWS.
- `n8n_appgw_rewrite_manifest` is a documented output.
- `*_secret_ref` is the direction for all three modules; the log-streaming
  literal on AWS is a known, documented gap, to be ported there and to Google
  once it is on chart 2.x. Neither port is part of this change.
