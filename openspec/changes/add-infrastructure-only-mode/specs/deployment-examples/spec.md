## ADDED Requirements

### Requirement: Infrastructure-only example

The repository SHALL provide `examples/infrastructure-only`, a self-contained
root that owns its Azure foundation, calls the root module with
`create_kubernetes_resources = false`, declares no `kubernetes`, `helm`, or
`kubectl` provider, and documents the operator steps in its README: install
KEDA, create the application Secrets from the module outputs, apply the
TriggerAuthentication and rewrite manifests, install n8n from `n8n_helm_values`,
and create an Ingress for the module's Application Gateway. The example SHALL
satisfy the repository's example-parity and variable-banner checks, carry its
own provider lock file, and have its own mocked test suite.

#### Scenario: Plan the example without cluster access

- **WHEN** the example's test suite runs with no kubeconfig
- **THEN** every run SHALL pass and none SHALL contact a Kubernetes API

#### Scenario: Ingress outputs for the operator

- **WHEN** an operator reads the example's outputs
- **THEN** they SHALL expose the service names, ports, path prefixes in
  routing order, and gateway frontend needed to write the Ingress
