# Infrastructure-only mode

By default one `terraform apply` builds the Azure infrastructure and
installs n8n into the cluster. Some teams split that work: Terraform owns
Azure, and a cluster operator owns everything behind the Kubernetes API with
tooling of their own, such as Helm, Argo CD, or Flux.

`create_kubernetes_resources = false` gives you that split. The module then
makes no call to the Kubernetes API: every `kubernetes_*`, `helm_release`,
and `kubectl_manifest` resource in the root and in `modules/controllers`
gets `count = 0`. AKS, PostgreSQL, Redis, Blob storage, the Application
Gateway, WAF policy, DNS records, and every identity stay module-managed, the
same as the default path. This page is the reference for what the module
still creates, what it skips, and what the operator must create and apply so
that n8n starts.

For a runnable configuration and a step-by-step walkthrough, see
[`examples/infrastructure-only`](../examples/infrastructure-only/).

## Before you choose this mode

- **It is for new deployments only.** Setting the toggle to `false` on a
  running deployment makes Terraform destroy every cluster object it
  manages: the n8n Helm release, its namespace (when module-managed), its
  Secrets, the KEDA `TriggerAuthentication`, and the in-cluster Ingress.
  Kubernetes then removes everything else in a deleted namespace, including
  Secrets you created yourself and named through a `*_secret_ref` input.
  Nothing is handed over. Setting the toggle back to `true` later does not
  adopt a release the operator installed. **Back up the n8n encryption key
  outside the cluster before you change this toggle**: if the only copy is
  in a Secret that gets deleted, every credential stored in n8n becomes
  unreadable.
- **The operator owns every application Secret.** The module generates no
  n8n encryption key and no task-runner token in this mode, and rejects a
  literal license key, encryption key, Blob connection string/account key,
  OTLP headers, or non-empty log-streaming destinations outright, and a
  literal `postgres_external_password` or `redis_external_password` on an
  external database or Redis, because the module creates no Secret to
  deliver them to n8n. See
  [Secrets the operator creates](#secrets-the-operator-creates).
- **Azure keeps the Application Gateway and DNS.** Unlike some other clouds'
  equivalent modes, this one does not skip the gateway, its public IP, its
  WAF policy, or the DNS A-records: they are Azure resources this module
  owns independently of any Kubernetes object, so `create_ingress` and the
  DNS toggles still control them (see
  [What the module creates and skips](#what-the-module-creates-and-skips)).
  Only the in-cluster `kubernetes_ingress_v1.n8n` and the AGIC rewrite
  custom resource go.
- **The operator owns cluster teardown.** See [Teardown](#teardown).
- **The providers are still downloaded.** `terraform init` installs the
  `kubernetes`, `helm`, and `kubectl` providers, because the module declares
  them. The calling configuration needs no `provider "kubernetes"`,
  `provider "helm"`, or `provider "kubectl"` block, and no cluster
  credentials.
- **Plan-time checks cover less.** The module cannot see what the operator
  installs. Two rules the n8n release enforces on the default path move to
  the `n8n_helm_values` output in this mode: a chart that cannot render
  worker pools, and an n8n image below 3.x, both fail the plan. Both only
  cover the `n8n_chart_version` the module was given; the module cannot
  confirm which chart version the operator actually installs.

## What the module creates and skips

The toggle skips everything the module would create through the Kubernetes
API:

- the KEDA namespace and Helm release (`module.controllers`),
- the namespace, the Secrets, and the ServiceAccount,
- the n8n Helm release,
- the webhook HorizontalPodAutoscaler, both PodDisruptionBudgets,
- the KEDA `TriggerAuthentication` and the AGIC `AzureApplicationGatewayRewrite`,
- the in-cluster Ingress,
- the optional `redis_exporter` Deployment and Service.

Every other Azure resource keeps following the input that already controls
it:

| Azure resource | Controlled by |
| --- | --- |
| AKS cluster, node pools | `create_aks` |
| Application Gateway, WAF policy, public IP, DNS A-records | `create_ingress` and the DNS toggles — **not overridden** |
| PostgreSQL Flexible Server | `create_database` |
| Azure Managed Redis | `create_redis` |
| Blob storage account and container | `create_blob_storage` |
| The n8n workload identity and its federated credential | Always created (see "The n8n workload identity stays module-owned" in [`docs/customer-managed-infrastructure.md`](./customer-managed-infrastructure.md)) |

The toggle silently overrides `install_keda`, `create_namespace`,
`n8n_webhook_hpa_enabled`, both PDB toggles, and `redis_exporter_enabled` —
Terraform cannot tell a default `true` from an explicit one, so it does this
without a warning, whatever those inputs are set to. The
`install_keda = false` requirement for
`existing_keda_prerequisites_confirmed` is skipped in this mode, since the
operator owns KEDA by construction.

## Inputs that behave differently

| Input | Behavior in this mode |
| --- | --- |
| `n8n_license_key` | Must be `null`. The plan fails otherwise. |
| `n8n_encryption_key` | Must be `null`, for the same reason. |
| `azure_blob_connection_string`, `azure_blob_account_key` | Must be `null`. Workload identity already works in this mode; a Secret-ref equivalent can be added later on request. |
| `n8n_otel_exporter_otlp_headers` | Must be `null`. Use `n8n_otel_exporter_otlp_headers_secret_ref` instead. |
| `n8n_log_streaming_destinations` | Must be empty. Use `n8n_log_streaming_destinations_secret_ref` instead; required when `n8n_log_streaming_managed_by_env = true`, since otherwise n8n's Log Streaming UI goes read-only with no destinations. |
| `postgres_external_password`, `redis_external_password` | `postgres_external_password` must be `null` when `create_database = false`, and `redis_external_password` must be `null` when `create_redis = false`; each is checked on its own. The module creates no Secret in this mode, so a literal would sit in Terraform state and reach nothing but the corresponding output. Create the Secret yourself and set `postgres_password_secret_ref` or `redis_password_secret_ref` instead. On the module-managed database and Redis the inputs are ignored, as in every mode. |
| `n8n_license_key_secret_ref`, `n8n_license_cert_secret_ref` | Optional, mutually exclusive. With neither set, the values name the fixed Secret `n8n-license-secret` / key `license-key`. |
| `n8n_otel_exporter_otlp_headers_secret_ref`, `n8n_log_streaming_destinations_secret_ref` | Accepted in both modes; render into `env.shared` as non-optional `secretKeyRef`s because the operator owns the Secret. |
| Every other `*_secret_ref` input | Still legal; changes which Secret name appears in the values. |
| Every other input | Unchanged. Inputs that configure n8n itself shape the Helm values in the `n8n_helm_values` output. Inputs that size or protect Azure resources still act on those resources only. |

## The n8n release

Re-export the values and chart coordinates next to your module call, since
`terraform output` only reads your own root's outputs:

```hcl
output "n8n_helm_values" {
  value     = module.n8n.n8n_helm_values
  sensitive = true
}

output "n8n_chart_repository" {
  value = module.n8n.n8n_chart_repository
}

output "n8n_chart_version" {
  value = module.n8n.n8n_chart_version
}

output "n8n_namespace" {
  value = module.n8n.n8n_namespace
}
```

After `terraform apply`:

```bash
CHART_REPOSITORY=$(terraform output -raw n8n_chart_repository)
CHART_VERSION=$(terraform output -raw n8n_chart_version)
NAMESPACE=$(terraform output -raw n8n_namespace)

case "$CHART_REPOSITORY" in
oci://*)
  terraform output -raw n8n_helm_values |
    helm upgrade --install n8n "$CHART_REPOSITORY/n8n" \
      --version "$CHART_VERSION" --namespace "$NAMESPACE" --values -
  ;;
*)
  terraform output -raw n8n_helm_values |
    helm upgrade --install n8n n8n --repo "$CHART_REPOSITORY" \
      --version "$CHART_VERSION" --namespace "$NAMESPACE" --values -
  ;;
esac
```

Install the chart the `n8n_chart_repository` output names, at the
`n8n_chart_version` output's version: append the chart name (`n8n`) to an
`oci://` repository, or pass it with `--repo` for an `https://` one. The
values are written for that chart version, and the module's worker-pool
and n8n-3.x checks only cover that version.

| Setting | Value | Why it is fixed |
| --- | --- | --- |
| Release name | `n8n` | Service and Deployment names in this page derive from it. |
| Namespace | The `n8n_namespace` output | The workload identity's federated credential binds this namespace. |
| ServiceAccount | Set by the values: `n8n-enterprise`, or `n8n-enterprise-pull` when `n8n_image_pull_secrets` is set | The same federated credential binds this name. With `n8n_image_pull_secrets` set you create this ServiceAccount yourself, with the workload identity annotation (see [Secrets the operator creates](#secrets-the-operator-creates)). |

The values file needs care:

- **It is marked sensitive.** `n8n_otel_exporter_otlp_headers_secret_ref` and
  `n8n_log_streaming_destinations_secret_ref` name Secrets but carry no
  literal, but any literal credential you put into `n8n_extra_env` does
  render into it. Check it before you commit it to a Git repository that
  Argo CD or Flux reads.
- **It follows the chart's values schema.** The content is valid for
  `n8n_chart_version` and changes when that version changes.
- **Read it after apply.** It embeds endpoints that are unknown at plan
  time.

## KEDA and the AGIC rewrite

Install KEDA before n8n: the values set `keda.enabled`, so the chart renders
a worker `ScaledObject` that references a `TriggerAuthentication` by name.
Apply the module's exact manifest so the name matches:

```bash
terraform output -raw n8n_keda_trigger_authentication_manifest | kubectl apply -f -
```

The chart's worker `ScaledObject` also needs KEDA to be able to read Secrets
in the n8n namespace, which is the KEDA chart's default.

Application Gateway v2 appends the client's port to each `X-Forwarded-For`
entry. With `create_ingress = true` (the default, still in effect in this
mode) the module would normally apply an AGIC `AzureApplicationGatewayRewrite`
that strips it; apply the same manifest yourself so `n8n_proxy_hops > 1`
still resolves the right client (see AGENTS.md delta 3 and
[`docs/ingress-options.md`](./ingress-options.md)):

```bash
terraform output -raw n8n_appgw_rewrite_manifest | kubectl apply -f -
```

When Redis authentication is enabled, the chart's worker `ScaledObject`
references the `TriggerAuthentication` by name, so you only apply it. With
unauthenticated external Redis the scaler references none, and applying the
manifest is harmless.

Your own Ingress references the rewrite through an annotation, the same way
the module's Ingress does:
`appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource: n8n-strip-xff-port`.

## Secrets the operator creates

Create the namespace first if you have not already (for example while
installing KEDA): `kubectl create namespace "$(terraform output -raw
n8n_namespace)"`. Then create these Secrets in it before installing n8n. The
Helm values hold only the names and keys.

| Secret | Key | Content | Needed when |
| --- | --- | --- | --- |
| `n8n-license-secret` | `license-key` | Your n8n license key | Neither license reference input is set |
| The name in `n8n_license_key_secret_ref` | Its `key` | Your n8n license key | `n8n_license_key_secret_ref` is set |
| The name in `n8n_license_cert_secret_ref` | Its `key` | Your base64-encoded offline license certificate, read as `N8N_LICENSE_CERT` | `n8n_license_cert_secret_ref` is set |
| `n8n-encryption-secret` | `N8N_ENCRYPTION_KEY` | A key you generate, 64 hexadecimal characters, for example with `openssl rand -hex 32` | `n8n_encryption_key_secret_ref` is not set |
| `n8n-task-runners-secret` | `N8N_RUNNERS_AUTH_TOKEN` | A random token you generate | Always (the module never generates one in this mode) |
| `n8n-db-secret` | `password` | The `postgres_admin_password` output (module-managed database; `null` with `postgres_password_write_only = true`, which requires `postgres_password_secret_ref`) | `postgres_password_secret_ref` is not set |
| `n8n-redis-secret` | `password` (module-managed Redis only), and `username` (when `redis_external_username` is set) | The `redis_primary_access_key` output for `password`, and `redis_external_username` for `username` | `create_redis = true`, or `redis_external_username` is set |
| `n8n-ca-bundle-secret` | `ca.crt` | The PEM you passed as `n8n_extra_ca_pem` | `n8n_extra_ca_pem` is set |
| The name in `n8n_otel_exporter_otlp_headers_secret_ref` | Its `key` | Your OTLP headers | `n8n_otel_exporter_otlp_headers_secret_ref` is set and `n8n_otel_enabled = true` |
| The name in `n8n_log_streaming_destinations_secret_ref` | Its `key` | Your log-streaming destinations | `n8n_log_streaming_destinations_secret_ref` is set and `n8n_log_streaming_managed_by_env = true` |

No `n8n-env-secret` appears in this mode's list: on the default path it
carries every other credential-bearing environment variable, but in this
mode there is nothing left for it to hold once license key, encryption key,
Blob credentials, OTLP headers, and log-streaming destinations are all
either rejected as literals or moved to a `*_secret_ref`.

Generate the encryption key only once, and **back it up before creating the
Secret**: n8n encrypts every stored credential with it, and a key generated
again on a retry no longer matches.

n8n reads the OTLP headers and log-streaming destinations Secrets as
environment variables when a pod starts. Changing either Secret's value
later does not restart the pods, so after you rotate one, restart the n8n
Deployments:

```bash
kubectl -n "$(terraform output -raw n8n_namespace)" rollout restart deployment \
  -l app.kubernetes.io/instance=n8n
```

This does not apply to the encryption key: changing it makes every stored
credential unreadable, so never rotate it by replacing the Secret.

With `n8n_image_pull_secrets` set, the values tell the chart not to create a
ServiceAccount, so the chart also does not apply the ServiceAccount
annotations in the values. Create `n8n-enterprise-pull` yourself with:

- the pull Secrets as its `imagePullSecrets`,
- the annotation `azure.workload.identity/client-id`, set to the client ID
  string at `serviceAccount.annotations["azure.workload.identity/client-id"]`
  in the `n8n_helm_values` output (also available as the module's
  `n8n_workload_uami_client_id` output, if your root re-exports it),
- `automountServiceAccountToken: true`.

Without the annotation, the pods get no workload identity, and n8n cannot
authenticate to Blob storage.

The values also set the pod label `azure.workload.identity/use: "true"`
(`podLabels`). If you edit the values before installing, keep that label:
without it, Blob access fails the same way it does without the
annotation.

## Objects outside the chart

Beside the release, the default path creates objects the chart does not
render with these values:

| Object | What the module would create | Source |
| --- | --- | --- |
| Webhook autoscaler | A `HorizontalPodAutoscaler` named `n8n-webhook-processor`, CPU-based, between `n8n_webhook_hpa_min_replicas` and `n8n_webhook_hpa_max_replicas` | [`scaling.tf`](../scaling.tf) |
| Webhook disruption budget | A `PodDisruptionBudget` with `maxUnavailable: 1` selecting the webhook-processor pods | [`n8n.tf`](../n8n.tf) |
| Worker disruption budget | The same, selecting worker pods | [`n8n.tf`](../n8n.tf) |
| Ingress | One AGIC Ingress routing the webhook path prefixes to `n8n_webhook_service_name` and everything else to `n8n_service_name`, both on `n8n_service_port` | [`ingress.tf`](../ingress.tf), [`locals.tf`](../locals.tf) |

The manifest below reproduces all four objects with the module defaults.
Replace `n8n.example.com` with your `n8n_domain`, and `n8n` in each
`namespace` with the `n8n_namespace` output if you changed it. Then apply it
with `kubectl apply -f`. Adjust these values if you changed the matching
inputs:

- `minReplicas` and `maxReplicas`: `n8n_webhook_hpa_min_replicas` (default
  2) and `n8n_webhook_hpa_max_replicas` (default 8). Keep `minReplicas`
  equal to `n8n_webhook_hpa_min_replicas`, because the values use it as the
  webhook Deployment's replica count.
- `averageUtilization`: `n8n_webhook_hpa_cpu_threshold` (default 65).
- `stabilizationWindowSeconds`: `n8n_webhook_hpa_scale_up_stabilization_window_seconds`
  (default 0).
- One `rules` entry per host: repeat the whole entry for each value in
  `n8n_additional_domains`.
- With `appgw_frontend_mode = "internal"`, add the annotation
  `appgw.ingress.kubernetes.io/use-private-ip: "true"`.

The paths and service names below are copies of the
`n8n_test_webhook_path_prefixes`, `n8n_webhook_path_prefixes`,
`n8n_service_name`, `n8n_webhook_service_name`, and `n8n_service_port`
outputs for this module version. Those outputs are the source of truth:
compare the manifest with them before you apply it, and again after every
module upgrade, since a new n8n webhook path appears there first. Keep the
order: test paths first, then webhook paths, then `/`.

```bash
terraform output -json n8n_test_webhook_path_prefixes
terraform output -json n8n_webhook_path_prefixes
```

```yaml
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: n8n-webhook-processor
  namespace: n8n
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: Deployment
    name: n8n-webhook-processor
  minReplicas: 2
  maxReplicas: 8
  metrics:
    - type: Resource
      resource:
        name: cpu
        target:
          type: Utilization
          averageUtilization: 65
  behavior:
    scaleUp:
      stabilizationWindowSeconds: 0
      selectPolicy: Max
      policies:
        - type: Percent
          value: 100
          periodSeconds: 15
        - type: Pods
          value: 4
          periodSeconds: 15
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: n8n-webhook-processor
  namespace: n8n
spec:
  maxUnavailable: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: n8n
      app.kubernetes.io/instance: n8n
      app.kubernetes.io/component: webhook-processor
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: n8n-worker
  namespace: n8n
spec:
  maxUnavailable: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: n8n
      app.kubernetes.io/instance: n8n
      app.kubernetes.io/component: worker
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: n8n-ingress
  namespace: n8n
  annotations:
    appgw.ingress.kubernetes.io/ssl-redirect: "true"
    appgw.ingress.kubernetes.io/backend-protocol: "http"
    appgw.ingress.kubernetes.io/appgw-ssl-certificate: "appgw-ssl-cert"
    appgw.ingress.kubernetes.io/request-timeout: "300"
    appgw.ingress.kubernetes.io/connection-draining: "true"
    appgw.ingress.kubernetes.io/connection-draining-timeout: "30"
    appgw.ingress.kubernetes.io/cookie-based-affinity: "true"
    appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource: "n8n-strip-xff-port"
spec:
  ingressClassName: azure-application-gateway
  rules:
    - host: n8n.example.com
      http:
        paths:
          # Test paths first, to the main pods (n8n_test_webhook_path_prefixes).
          - { path: /webhook-test, pathType: Prefix, backend: { service: { name: n8n-main, port: { number: 5678 } } } }
          - { path: /form-test, pathType: Prefix, backend: { service: { name: n8n-main, port: { number: 5678 } } } }
          - { path: /mcp-test, pathType: Prefix, backend: { service: { name: n8n-main, port: { number: 5678 } } } }
          # Then production webhook paths, to the webhook processors (n8n_webhook_path_prefixes).
          - { path: /webhook, pathType: Prefix, backend: { service: { name: n8n-webhook-processor, port: { number: 5678 } } } }
          - { path: /webhook-waiting, pathType: Prefix, backend: { service: { name: n8n-webhook-processor, port: { number: 5678 } } } }
          - { path: /form, pathType: Prefix, backend: { service: { name: n8n-webhook-processor, port: { number: 5678 } } } }
          - { path: /form-waiting, pathType: Prefix, backend: { service: { name: n8n-webhook-processor, port: { number: 5678 } } } }
          - { path: /mcp, pathType: Prefix, backend: { service: { name: n8n-webhook-processor, port: { number: 5678 } } } }
          - { path: /webhook-waiting-slack, pathType: Prefix, backend: { service: { name: n8n-webhook-processor, port: { number: 5678 } } } }
          - { path: /webhook-waiting-telegram, pathType: Prefix, backend: { service: { name: n8n-webhook-processor, port: { number: 5678 } } } }
          # Everything else, to the main pods.
          - { path: /, pathType: Prefix, backend: { service: { name: n8n-main, port: { number: 5678 } } } }
```

If you write or template your own Ingress instead, build it from
`n8n_service_name`, `n8n_webhook_service_name`, `n8n_service_port`,
`n8n_webhook_path_prefixes`, and `n8n_test_webhook_path_prefixes` so it
cannot drift from what n8n serves. See
[`docs/ingress-options.md`](./ingress-options.md) for the full routing
contract (path-prefix ordering, session affinity, `N8N_PROXY_HOPS`) that
your Ingress must reproduce, since the module cannot enforce it on an object
it does not create.

Your Ingress must also carry
`appgw.ingress.kubernetes.io/appgw-ssl-certificate: appgw-ssl-cert`, naming
the module's Application Gateway listener certificate. Its value is a fixed
constant (`locals.tf`'s `appgw_ingress_default_annotations`), not exposed as
a module output — document it instead of discovering it from source, the
same way the release name `n8n` above is documented as fixed. Without it,
AGIC prunes the Ingress outright: no backend pool is ever created, so no
traffic reaches n8n.

The Application Gateway and the DNS A-records still exist in this mode
(design decision 2): your Ingress attaches to the same gateway through the
AGIC addon, and `n8n_domain` already resolves to it.

## Teardown

Remove the cluster side first, while the controllers are running:

1. Stop Argo CD or Flux from recreating what you delete.
2. Delete your Ingress, the webhook `HorizontalPodAutoscaler`, and both
   `PodDisruptionBudget`s, then uninstall n8n.
3. Delete the AGIC `AzureApplicationGatewayRewrite` custom resource, the
   KEDA `TriggerAuthentication`, and uninstall KEDA.
4. Delete every Secret you created (see
   [Secrets the operator creates](#secrets-the-operator-creates)) and the
   namespaces from the `n8n_namespace` output and your configured
   `keda_namespace` (default `keda`) — deleting a namespace removes
   everything still in it, so this step alone also covers anything above
   you missed.
5. Run `terraform destroy`.

Terraform does not know about anything an operator-installed controller
created outside its own resources; the Application Gateway, DNS records, and
every Azure resource are destroyed normally since they stayed
module-managed throughout.

## What is and is not verified

The module's tests replace every provider with a mock. They show which
resources the module plans and what the values contain
(`tests/infrastructure-only.tftest.hcl`).

Leaving the `kubernetes`, `helm`, and `kubectl` providers unconfigured was
checked in an isolated configuration at this repository's locked provider
versions, no provider block and no kubeconfig: with every resource of those
providers at `count = 0`, `terraform plan` and `terraform apply` both
succeed (task 6 in `openspec/changes/add-infrastructure-only-mode/`).

A live deployment of `examples/infrastructure-only` against a real AKS
cluster, including the operator steps above end to end, is tracked
separately (task 9 of the same change) and is not required for the mode's
code to be complete. Repeat that verification in a test environment of your
own, with your tooling, before you rely on this mode in production.
