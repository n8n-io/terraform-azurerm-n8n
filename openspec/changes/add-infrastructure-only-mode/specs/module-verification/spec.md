## ADDED Requirements

### Requirement: Infrastructure-only coverage

The repository SHALL include a root `tests/infrastructure-only.tftest.hcl`
suite asserting that the mode creates no Kubernetes-API resource, keeps the
Azure resources it documents, rejects each operator-owned credential, mirrors
both release preconditions, and exports values identical to the release's. The
default-path root suite and every example suite SHALL continue to pass, and
`openspec/init.sh`, the CI matrices, and `scripts/check-example-parity.sh`
SHALL include the new example.

#### Scenario: Mutate a mirrored rule

- **WHEN** either release precondition is removed from the `n8n_helm_values`
  output
- **THEN** a test in the new suite SHALL fail

#### Scenario: Detect the toggle leaking

- **WHEN** a Kubernetes-API resource lacks the `create_kubernetes_resources`
  gate
- **THEN** a test asserting zero instances in the mode SHALL fail

### Requirement: Unconfigured-provider proof

Verification SHALL include an isolated configuration at the locked provider
versions with no `kubernetes`, `helm`, or `kubectl` provider block and no
kubeconfig, in which every Kubernetes-API resource has `count = 0`, and in
which `terraform plan` and `terraform apply` both exit 0.

#### Scenario: Run the proof

- **WHEN** the isolated configuration is planned and applied
- **THEN** both commands SHALL exit 0 and the transcript SHALL be recorded in
  the change's evidence

### Requirement: No-op upgrade of the default path

An existing deployment upgraded to this change with the default input SHALL
plan with no resource change other than the explicit `moved` blocks.

#### Scenario: Plan an existing state

- **WHEN** a default-path state from the previous release is planned
- **THEN** the plan SHALL show no add, change, or destroy beyond the `moved`
  entries, and `n8n_helm_values` SHALL equal the release's stored values
