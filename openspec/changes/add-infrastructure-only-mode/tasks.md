Implementation starts only after explicit approval, on a non-main branch.
Each numbered section is one focused iteration. Read `AGENTS.md`, this
change's `design.md`, and the delta specs before editing. Keep changes within
this port: do not gate `create_ingress`, the Application Gateway, or DNS
records on the new switch, and do not touch the caller-owned
`examples/customer-managed-*` or `examples/split-ingress` Kubernetes
resources.

Use plan-time mocked tests by default. Refresh generated references when
adding inputs or outputs; never hand-edit generated blocks. Every new input
gets a `validation` block or a `# no validation: <reason>` comment. Unset
every `TF_VAR_*` before `terraform test`.

## 1. Input and gating

- [x] 1.1 Add `create_kubernetes_resources` (non-nullable, default `true`,
  description leading with the destroy-on-toggle warning) under the existing
  Kubernetes-ownership banner in `variables.tf`.
- [x] 1.2 Gate every Kubernetes-API resource: `kubernetes_namespace.n8n`,
  `kubernetes_service_account_v1.n8n`, the seven Secrets, both
  `random_password` resources, `helm_release.n8n`, `time_sleep.n8n_helm_settle`,
  both PDBs, the webhook HPA, `kubectl_manifest.keda_trigger_authentication`,
  `kubectl_manifest.appgw_rewrite_xff`, `kubernetes_ingress_v1.n8n`, and the
  Redis exporter Deployment and Service. Pass
  `install_keda && create_kubernetes_resources` to `module.controllers`.
- [x] 1.3 Gate `time_sleep.aks_api_warmup` and its `depends_on` edges so a
  cold create with the mode on waits for nothing.
- [x] 1.4 Skip the `existing_keda_prerequisites_confirmed` and ownership
  validations that the mode makes moot; keep them for the default path.
- [x] 1.5 Fix outputs and `depends_on` references to `helm_release.n8n` and
  `kubernetes_namespace.n8n` (`one()` / `try()`), keeping constants plan-known.

## 2. Values and manifest outputs

- [x] 2.1 Move the `yamlencode(merge({...}))` expression into
  `local.n8n_helm_values` unchanged; the release reads it.
- [x] 2.2 Add sensitive outputs `n8n_helm_values`, plus `n8n_chart_repository`,
  `n8n_chart_version`, `n8n_keda_trigger_authentication_manifest`, and
  `n8n_appgw_rewrite_manifest`.
- [x] 2.3 Mirror both release preconditions on `n8n_helm_values` under
  `create_kubernetes_resources ? true : (...)`, reusing the existing error
  locals; add the cross-reference comment on both sides.
- [x] 2.4 Prove the default path is unchanged: decode both and compare for
  `examples/small` before and after 2.1; `n8n_helm_values` must be byte-identical
  to `helm_release.n8n[0].values[0]`.

## 3. Operator-owned Secrets

- [x] 3.1 Add `n8n_otel_exporter_otlp_headers_secret_ref` (ported from AWS,
  default key `headers`) and `n8n_log_streaming_destinations_secret_ref`
  (default key `destinations`): `object({ name = string, key = optional(string) })`,
  each mutually exclusive with its literal, validated, accepted in both
  modes. Add both names to the reserved-env and `invalid_inputs_fail_fast`
  coverage as needed.
- [x] 3.2 Render each ref into `env.shared` as a `secretKeyRef` with
  `optional` omitted (non-optional) because the caller owns the Secret; drop
  that name from `local.n8n_secret_env_names` so `n8n-env-secret` never holds
  it. Keep `optional = true` only for the module-owned `n8n-env-secret`
  entries. Test both shapes against the rendered values.
- [x] 3.3 In the mode, validate null: `n8n_license_key`, `n8n_encryption_key`,
  `azure_blob_connection_string`, `azure_blob_account_key`,
  `n8n_otel_exporter_otlp_headers`, and a non-empty
  `n8n_log_streaming_destinations`; require
  `n8n_log_streaming_destinations_secret_ref` when
  `n8n_log_streaming_managed_by_env` is true. Keep existing `*_secret_ref`
  inputs legal. Error messages name the Secret the operator creates.
- [x] 3.4 Make `n8n_encryption_key` output null and generate no random
  password in the mode; reuse AWS's output description wording.
- [x] 3.5 Confirm the Secret names and keys in the exported values against
  `n8n.tf`, and list them with their source outputs for the docs. No
  `n8n-env-secret` appears in the mode's list.

## 4. Moved blocks

- [x] 4.1 Add `refactoring.tf` (copyright header) with `moved` blocks for
  `helm_release.n8n`, `random_password.n8n_task_runners_token`,
  `kubernetes_secret.n8n_task_runners`, `kubernetes_secret_v1.n8n_env`,
  `time_sleep.n8n_helm_settle`, and `kubectl_manifest.keda_trigger_authentication`.
- [x] 4.2 Verify with a plan against a default-path state that only the moves
  appear; update the AGENTS.md "pre-release state boundary" wording.

## 5. Tests

- [x] 5.1 `tests/infrastructure-only.tftest.hcl`: zero instances of every
  gated resource; Azure resources retained; each literal-credential rejection;
  both mirrored preconditions (`expect_failures = [output.n8n_helm_values]`);
  values decode with image tag `3.x`; stable service outputs.
- [x] 5.2 Add `expect_failures` cases to `invalid_inputs_fail_fast` for the
  new validations; add a default-path assert that the release count is 1.
- [x] 5.3 Mutation-check each mirrored precondition and one gating
  `count` (remove it, confirm a test fails).
- [x] 5.4 Run `tests/defaults.tftest.hcl` and every example suite; update
  mocks only where a suite now plans a changed resource.

## 6. Unconfigured-provider proof

- [x] 6.1 Reproduce the AWS isolated-configuration proof at the locked
  `kubernetes`, `helm`, `kubectl`, and `time` versions with no provider block
  and no kubeconfig; record both exit codes.

## 7. Example, docs, and tooling

- [x] 7.1 Add `examples/infrastructure-only` (small-tier sizing, caller-owned
  foundation, no Kubernetes provider, Ingress-input outputs), its lock file for
  all three platforms, tests, and generated README block.
- [x] 7.2 Write the operator walkthrough in the example README and
  `docs/infrastructure-only.md`: KEDA, Secrets, the two manifest outputs,
  Helm install from `n8n_helm_values`, Ingress with the path-ordering and
  annotation contract, teardown order, and the destroy-on-toggle warning.
- [x] 7.3 Update `docs/customer-managed-infrastructure.md`,
  `docs/ingress-options.md`, README mode table, `AGENTS.md`, and
  `CHANGELOG.md` `[Unreleased]` with an upgrade note.
- [x] 7.4 Add the example to `openspec/init.sh`, the CI matrices,
  `scripts/check-example-parity.sh`, and the provider-lock loop in AGENTS.md.
- [x] 7.5 Add a smoke-test option for modes with no module-installed
  KEDA/Ingress, with a self-test fixture.

## 8. Static checks

- [x] 8.1 `terraform fmt -recursive`, `init`, `validate`, `test` at the root,
  `modules/controllers`, and every example; `tflint`; `check-checkov.sh` (both
  passes, new opt-in tfvars if needed); `terraform-docs --output-check`;
  `check-n8n-chart.sh`; markdownlint. All clean: `terraform fmt -check
  -recursive`, root `terraform test` (772 passed), `examples/small` and
  `examples/infrastructure-only` `init`/`validate`/`test` (14 and 5 passed),
  `tflint` at the root and `examples/infrastructure-only`,
  `terraform-docs --output-check` for `.` and `examples/infrastructure-only`,
  `scripts/check-example-parity.sh`, and `check-n8n-chart.sh` (chart 2.0.0,
  full run). `markdownlint-cli@0.49.1 --config .markdownlint.yml` is now
  clean too, after fixing two generated-table breaks (MD056) caused by a
  literal `|` inside a backtick-quoted shell one-liner in four output
  descriptions (`n8n_helm_values`,
  `n8n_keda_trigger_authentication_manifest`,
  `n8n_appgw_rewrite_manifest` in both `outputs.tf` and
  `examples/infrastructure-only/outputs.tf`); rewritten to use `<(...)`
  process substitution, which needs no pipe character, then regenerated with
  `terraform-docs`. `scripts/check-variable-banners.sh` fails in this
  environment on both `outputs.tf` and `variables.tf` with "no usable UTF-8
  locale found" even after its own `C.UTF-8` fallback; reproduces identically
  against unmodified `HEAD`, so it is a pre-existing environment limitation
  (no generated UTF-8 locale in this container), not a regression from this
  change.
- [x] 8.2 `helm template` with chart 2.0.0 and the exported values (external
  PostgreSQL and Redis; custom image with pull Secrets and an extra CA) exits 0.

## 9. Live validation (separate approval; not required for 1-8)

- [x] 9.1 Default-path upgrade on `examples/small` in swedencentral: plan shows
  only the `moved` blocks, pods and Secret versions unchanged, second plan empty.
  Verified live: the plan showed exactly the six `moved` blocks and nothing
  else, pods/Secret resourceVersions/task-runner token were byte-identical
  across the switch, the second plan was empty, and the smoke test passed.
- [x] 9.2 Infrastructure-only deploy of the new example: whole module applies
  with no Kubernetes provider; follow the README to install KEDA, Secrets, and
  n8n; smoke test passes; documented teardown order leaves nothing behind. Run
  `tests/scripts/preflight-region-check.sh` first; tag with `sa-buddy`/`sa-dev`.
  Verified live: the module applied with zero Kubernetes-API resources, the
  second plan was empty, and the operator walkthrough worked end to end after
  fixing two doc defects found during the run (a missing OCI chart-name
  segment in the Helm install command, and an undocumented required Ingress
  annotation for the module-managed Application Gateway listener
  certificate) — both fixed in this change. Teardown in the documented order
  left nothing Terraform-unaware behind once the order was completed (also
  expanded in this change to name every operator-created object).
