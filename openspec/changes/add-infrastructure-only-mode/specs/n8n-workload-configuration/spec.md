## ADDED Requirements

### Requirement: Exported Helm values and manifests

The module SHALL build the n8n Helm values once, in a local, and SHALL use
that local both as the `helm_release.n8n` values and as the sensitive output
`n8n_helm_values`. It SHALL also output `n8n_chart_repository` and
`n8n_chart_version`, the KEDA `TriggerAuthentication` manifest, and the AGIC
`AzureApplicationGatewayRewrite` manifest the module would otherwise apply.
Moving the values into the local SHALL NOT change the rendered release values
of an existing deployment.

#### Scenario: Output equals release values

- **WHEN** `create_kubernetes_resources = true`
- **THEN** `n8n_helm_values` SHALL be byte-identical to the release's single
  values document

#### Scenario: Output without a release

- **WHEN** `create_kubernetes_resources = false`
- **THEN** `n8n_helm_values` SHALL decode to the same values the release would
  have received, and the chart repository and version outputs SHALL match the
  inputs

#### Scenario: Manifests match module-applied objects

- **WHEN** the mode is on or off
- **THEN** the TriggerAuthentication manifest output SHALL equal the YAML the
  module applies on the default path, and the rewrite manifest SHALL be null
  when `create_ingress = false`

### Requirement: Release rules apply without a release

Every plan-time rule that `helm_release.n8n` enforces through a `precondition`
SHALL also be enforced on `n8n_helm_values` when `create_kubernetes_resources
= false`: the worker-pool chart-support rule and the n8n 3.x image rule for
chart 2.x. Each side SHALL reference the other in a comment.

#### Scenario: Reject an old image without a release

- **WHEN** `create_kubernetes_resources = false` and `n8n_image_tag` names an
  n8n 2.x version
- **THEN** the plan SHALL fail on the `n8n_helm_values` output

#### Scenario: Reject worker pools on an unverified chart

- **WHEN** `create_kubernetes_resources = false`, `n8n_worker_pools` is
  non-empty, and the chart is a numbered release not attested by
  `n8n_worker_pools_chart_verified`
- **THEN** the plan SHALL fail on the `n8n_helm_values` output

#### Scenario: Accept a supported image

- **WHEN** `create_kubernetes_resources = false` and `n8n_image_tag` is `3.x`
- **THEN** `yamldecode(n8n_helm_values).image.tag` SHALL equal that tag

### Requirement: Stable service outputs without a release

Outputs that do not depend on a release attribute (`n8n_helm_release_name`,
`n8n_service_name`, `n8n_webhook_service_name`, path prefixes, and URLs) SHALL
keep their plan-known values in infrastructure-only mode; outputs that read a
release attribute (`n8n_helm_release_revision`) SHALL be null.

#### Scenario: Read service names for a caller-owned Ingress

- **WHEN** `create_kubernetes_resources = false`
- **THEN** `n8n_service_name` and `n8n_webhook_service_name` SHALL equal the
  names the chart would render for release `n8n`

### Requirement: Caller-owned Secret references for sensitive env values

The module SHALL accept `n8n_otel_exporter_otlp_headers_secret_ref` and
`n8n_log_streaming_destinations_secret_ref`, each a Secret name with an
optional key (defaults `headers` and `destinations`), mutually exclusive with
the matching literal input, in both modes. Each SHALL render into
`env.shared` as a `secretKeyRef` without `optional = true`, SHALL keep the
value out of the module-owned `n8n-env-secret` and out of Terraform state, and
SHALL NOT be read by the module. Entries the module itself writes to
`n8n-env-secret` SHALL keep `optional = true`.

#### Scenario: Reference a caller-owned Secret

- **WHEN** `n8n_otel_exporter_otlp_headers_secret_ref` is set with OTLP
  enabled
- **THEN** the rendered values SHALL carry a `secretKeyRef` for
  `N8N_OTEL_EXPORTER_OTLP_HEADERS` naming that Secret and key, with no
  `optional` field, and `n8n-env-secret` SHALL NOT contain that name

#### Scenario: Reject a literal and a reference together

- **WHEN** both `n8n_log_streaming_destinations` (non-empty) and
  `n8n_log_streaming_destinations_secret_ref` are set
- **THEN** the module SHALL fail at plan time

#### Scenario: Keep the module-owned Secret optional

- **WHEN** the module writes a value into `n8n-env-secret`
- **THEN** its `secretKeyRef` SHALL keep `optional = true`
