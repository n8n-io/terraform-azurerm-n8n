# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

# Plan-time tests for create_kubernetes_resources = false, the
# infrastructure-only mode: Terraform provisions Azure and makes no call to
# the Kubernetes API, and a cluster operator installs KEDA and n8n.
#
# A separate file from defaults.tftest.hcl so this mode's runs sit together
# under file-level variables that carry no n8n_license_key, a literal the
# mode rejects. Runs that decode output.n8n_helm_values point the module at
# an external PostgreSQL and Redis endpoint, whose values are plain inputs,
# and override azurerm_user_assigned_identity.n8n_workload's client_id
# (override_during = plan): that Computed-only attribute is embedded in the
# values unconditionally in both modes, and is "known after apply" at plan
# time otherwise, which would make every yamldecode(output.n8n_helm_values)
# assertion below unresolvable under command = plan. See
# default_path_helm_values_match_release in defaults.tftest.hcl, which hits
# the same thing on the default path.
#
# What these runs cannot prove, because every provider is mocked:
#   - that a caller can leave the kubernetes, helm, and kubectl providers
#     unconfigured: verified manually in an isolated configuration at this
#     repository's locked provider versions, no provider block and no
#     kubeconfig, `terraform plan` and `terraform apply` both exit 0 (task 6
#     in openspec/changes/add-infrastructure-only-mode/, not a committed
#     script — same as terraform-aws-n8n#217's equivalent proof),
#   - that the chart accepts the values with operator-created Secrets,
#   - that the rendered values match an earlier release byte for byte.
# Verify those with a real plan, a real `helm template`, and a live deploy.
#
# Run: terraform test -filter=tests/infrastructure-only.tftest.hcl

mock_provider "azurerm" {
  override_resource {
    target          = azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  # Lets runs that do not specifically exercise the external-database or
  # external-Redis path keep the managed defaults and still decode
  # output.n8n_helm_values at plan: azurerm_postgresql_flexible_server.n8n's
  # fqdn and azurerm_managed_redis.n8n's hostname/access key are
  # Computed-only and otherwise stay "known after apply".
  override_resource {
    target          = azurerm_postgresql_flexible_server.n8n
    override_during = plan
    values = {
      id   = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.DBforPostgreSQL/flexibleServers/n8ntest-postgres"
      fqdn = "n8ntest-postgres.postgres.database.azure.com"
    }
  }

  override_resource {
    target          = azurerm_managed_redis.n8n
    override_during = plan
    values = {
      id       = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Cache/redisEnterprise/n8ntest-redis"
      hostname = "n8ntest-redis.region.redisenterprise.cache.azure.net"
      default_database = {
        port               = 10000
        primary_access_key = "synthetic-managed-redis-access-key"
      }
    }
  }
}
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "random" {}
mock_provider "time" {}
mock_provider "kubectl" {}

# No n8n_license_key here, unlike defaults.tftest.hcl: the literal is
# rejected in infrastructure-only mode, so runs on the default path set it
# themselves.
variables {
  location                       = "eastus"
  resource_group_name            = "n8ntest-rg"
  friendly_name_prefix           = "n8ntest"
  common_tags                    = { Environment = "test" }
  vnet_id                        = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet"
  aks_subnet_id                  = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/aks"
  postgres_subnet_id             = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/postgres"
  redis_subnet_id                = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/redis"
  appgw_subnet_id                = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/appgw"
  private_endpoint_subnet_id     = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/pe"
  n8n_domain                     = "n8n.example.com"
  app_gateway_tls_cert_secret_id = "https://n8ntest-shared-kv.vault.azure.net/secrets/n8n-tls-cert/abc123"
}

# ── Default path ──────────────────────────────────────────────────────────

run "toggle_defaults_to_true_and_keeps_every_kubernetes_resource" {
  command = plan

  variables {
    n8n_license_key = "test-license-key-not-real"
  }

  assert {
    condition     = var.create_kubernetes_resources == true
    error_message = "create_kubernetes_resources must default to true so existing callers plan unchanged."
  }

  assert {
    condition = (
      length(helm_release.n8n) == 1 &&
      length(kubernetes_namespace.n8n) == 1 &&
      length(kubernetes_secret.n8n_db) == 1 &&
      length(kubernetes_secret.n8n_redis) == 1 &&
      length(kubernetes_secret.n8n_license) == 1 &&
      length(kubernetes_secret.n8n_encryption_key) == 1 &&
      length(kubernetes_secret.n8n_task_runners) == 1 &&
      length(kubernetes_secret_v1.n8n_env) == 1 &&
      length(random_password.n8n_encryption_key) == 1 &&
      length(random_password.n8n_task_runners_token) == 1 &&
      length(time_sleep.n8n_helm_settle) == 1 &&
      length(time_sleep.aks_api_warmup) == 1
    )
    error_message = "The default path must keep one instance of every module-managed namespace/Secret/release/settle-gate resource."
  }

  assert {
    condition = (
      length(kubernetes_pod_disruption_budget_v1.n8n_webhook) == 1 &&
      length(kubernetes_pod_disruption_budget_v1.n8n_worker) == 1 &&
      length(kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook) == 1 &&
      length(kubectl_manifest.keda_trigger_authentication) == 1 &&
      length(kubectl_manifest.appgw_rewrite_xff) == 1 &&
      length(kubernetes_ingress_v1.n8n) == 1
    )
    error_message = "The default path must keep the budgets, the webhook HPA, both CRD-backed manifests, and the in-cluster Ingress."
  }

  assert {
    condition     = module.controllers.keda_installed == true
    error_message = "module.controllers must still install KEDA on the default path."
  }
}

# The output and the release read one local, so they cannot drift apart. The
# external database and Redis endpoints make every value in it known at plan.
run "default_path_output_is_what_the_release_receives" {
  command = plan

  variables {
    n8n_license_key              = "test-license-key-not-real"
    create_database              = false
    postgres_external_host       = "db.internal.example.com"
    postgres_external_username   = "n8n_app"
    postgres_password_secret_ref = { name = "caller-db-secret", key = "password" }
    create_redis                 = false
    redis_external_host          = "redis.internal.example.com"
    redis_password_secret_ref    = { name = "caller-redis-secret", key = "password" }
  }

  assert {
    condition     = output.n8n_helm_values == helm_release.n8n[0].values[0]
    error_message = "output.n8n_helm_values must be exactly the values string helm_release.n8n receives."
  }

  assert {
    condition = (
      yamldecode(output.n8n_helm_values).taskRunners.authToken.existingSecret == "n8n-task-runners-secret" &&
      yamldecode(output.n8n_helm_values).secretRefs.existingSecret == "n8n-encryption-secret" &&
      yamldecode(output.n8n_helm_values).license.existingSecret.name == "n8n-license-secret"
    )
    error_message = "The default path must keep pointing the chart at the module-managed Secrets by their existing names."
  }

  assert {
    condition     = output.n8n_chart_repository == helm_release.n8n[0].repository && output.n8n_chart_version == helm_release.n8n[0].version
    error_message = "n8n_chart_repository and n8n_chart_version must match what helm_release.n8n installs."
  }
}

# Without a license the default path must still fail: the rule only relaxes
# in infrastructure-only mode.
run "default_path_still_requires_a_license_input" {
  command = plan

  expect_failures = [var.n8n_license_key]
}

# ── Infrastructure-only: nothing in the cluster ───────────────────────────

run "infrastructure_only_creates_no_kubernetes_or_helm_resource" {
  command = plan

  variables {
    create_kubernetes_resources = false
    redis_exporter_enabled      = true
  }

  assert {
    condition = (
      length(helm_release.n8n) == 0 &&
      length(kubernetes_namespace.n8n) == 0 &&
      length(kubernetes_secret.n8n_db) == 0 &&
      length(kubernetes_secret.n8n_redis) == 0 &&
      length(kubernetes_secret.n8n_license) == 0 &&
      length(kubernetes_secret.n8n_encryption_key) == 0 &&
      length(kubernetes_secret.n8n_task_runners) == 0 &&
      length(kubernetes_secret_v1.n8n_env) == 0 &&
      length(kubernetes_service_account_v1.n8n) == 0
    )
    error_message = "Infrastructure-only mode must create no namespace, Secret, ServiceAccount, or n8n release."
  }

  assert {
    condition = (
      length(kubernetes_pod_disruption_budget_v1.n8n_webhook) == 0 &&
      length(kubernetes_pod_disruption_budget_v1.n8n_worker) == 0 &&
      length(kubernetes_horizontal_pod_autoscaler_v2.n8n_webhook) == 0 &&
      length(kubectl_manifest.keda_trigger_authentication) == 0 &&
      length(kubectl_manifest.appgw_rewrite_xff) == 0 &&
      length(kubernetes_ingress_v1.n8n) == 0 &&
      length(kubernetes_deployment_v1.redis_exporter) == 0 &&
      length(kubernetes_service_v1.redis_exporter) == 0 &&
      length(time_sleep.n8n_helm_settle) == 0 &&
      length(time_sleep.aks_api_warmup) == 0
    )
    error_message = "Infrastructure-only mode must create no budget, HPA, CRD-backed manifest, Ingress, exporter, or settle/warm-up gate, even with redis_exporter_enabled = true."
  }

  assert {
    condition     = module.controllers.keda_installed == false && module.controllers.keda_release_name == null
    error_message = "Infrastructure-only mode must install no KEDA release, overriding install_keda's default."
  }

  # The operator owns the application secrets, so Terraform generates none.
  assert {
    condition     = length(random_password.n8n_encryption_key) == 0 && length(random_password.n8n_task_runners_token) == 0
    error_message = "Infrastructure-only mode must not generate an encryption key or a task-runner token into state."
  }
}

run "infrastructure_only_keeps_the_azure_side" {
  command = plan

  variables {
    create_kubernetes_resources = false
  }

  assert {
    condition = (
      length(azurerm_kubernetes_cluster.n8n) == 1 &&
      length(azurerm_postgresql_flexible_server.n8n) == 1 &&
      length(azurerm_managed_redis.n8n) == 1 &&
      length(azurerm_storage_account.n8n) == 1
    )
    error_message = "Infrastructure-only mode must still create AKS, PostgreSQL, Redis, and Blob storage."
  }

  # The Application Gateway, its public IP, and the AGIC addon stay: the
  # operator's own Ingress has a stable, module-created frontend to attach
  # to (design.md decision 2).
  assert {
    condition     = length(azurerm_application_gateway.n8n) == 1 && length(azurerm_public_ip.appgw) == 1
    error_message = "Infrastructure-only mode must still create the Application Gateway and its public IP; only the in-cluster Ingress and the AGIC rewrite manifest go."
  }

  assert {
    condition     = azurerm_user_assigned_identity.n8n_workload.name != null && azurerm_federated_identity_credential.n8n_workload.name != null
    error_message = "Infrastructure-only mode must still create the n8n workload identity and its federated credential."
  }
}

# ── Infrastructure-only: outputs ──────────────────────────────────────────

run "infrastructure_only_outputs_report_what_terraform_does_not_own" {
  command = plan

  variables {
    create_kubernetes_resources = false
  }

  assert {
    condition     = output.n8n_encryption_key == null
    error_message = "n8n_encryption_key must be null in infrastructure-only mode: the operator owns the key."
  }

  assert {
    condition     = output.n8n_namespace == "n8n"
    error_message = "n8n_namespace must return the intended name from var.n8n_namespace when the module creates no namespace."
  }

  assert {
    condition     = output.n8n_helm_release_name == "n8n" && output.n8n_helm_release_revision == null
    error_message = "n8n_helm_release_name must stay the plan-known constant and n8n_helm_release_revision must be null with no release instance."
  }

  # Service names and path prefixes are plan-known constants in both modes:
  # the operator's own Ingress and the chart's Services use the same names
  # the module would have.
  assert {
    condition     = output.n8n_service_name == "n8n-main" && output.n8n_webhook_service_name == "n8n-webhook-processor"
    error_message = "Service name outputs must stay stable constants in infrastructure-only mode."
  }
}

# With no release, the chart outputs are the operator's only source for the
# chart the values are written for.
run "infrastructure_only_outputs_name_the_chart_for_the_values" {
  command = plan

  variables {
    create_kubernetes_resources = false
    n8n_chart_repository        = "oci://myregistry.azurecr.io/n8n-chart-mirror"
    n8n_chart_version           = "3.0.0"
    n8n_image_tag               = "3.5.2"
  }

  assert {
    condition     = output.n8n_chart_repository == var.n8n_chart_repository
    error_message = "n8n_chart_repository must carry the configured chart repository in infrastructure-only mode."
  }

  assert {
    condition     = output.n8n_chart_version == var.n8n_chart_version
    error_message = "n8n_chart_version must carry the configured chart version in infrastructure-only mode."
  }
}

# ── Infrastructure-only: KEDA and AGIC rewrite manifests ──────────────────

run "infrastructure_only_exposes_the_manifests_the_operator_applies" {
  command = plan

  variables {
    create_kubernetes_resources = false
  }

  assert {
    condition = (
      strcontains(output.n8n_keda_trigger_authentication_manifest, "TriggerAuthentication") &&
      strcontains(output.n8n_keda_trigger_authentication_manifest, "n8n-redis-secret")
    )
    error_message = "n8n_keda_trigger_authentication_manifest must reference the KEDA CRD kind and the Redis Secret name the operator creates."
  }

  assert {
    condition     = output.n8n_keda_trigger_authentication_manifest == local.keda_trigger_authentication_yaml
    error_message = "n8n_keda_trigger_authentication_manifest must be exactly the manifest kubectl_manifest.keda_trigger_authentication would have applied."
  }

  assert {
    condition = (
      strcontains(output.n8n_appgw_rewrite_manifest, "AzureApplicationGatewayRewrite") &&
      strcontains(output.n8n_appgw_rewrite_manifest, "X-Forwarded-For")
    )
    error_message = "n8n_appgw_rewrite_manifest must reference the AGIC rewrite CRD kind and the X-Forwarded-For header it fixes."
  }
}

run "infrastructure_only_omits_the_appgw_rewrite_manifest_without_ingress" {
  command = plan

  variables {
    create_kubernetes_resources                  = false
    create_aks                                   = false
    existing_aks_cluster_name                    = "platform-shared-aks"
    existing_aks_resource_group_name             = "platform-shared-rg"
    existing_aks_cluster_prerequisites_confirmed = true
    create_ingress                               = false
  }

  assert {
    condition     = output.n8n_appgw_rewrite_manifest == null
    error_message = "n8n_appgw_rewrite_manifest must be null when create_ingress = false: there is no AGIC rewrite rule set to attach it to."
  }
}

# ── Infrastructure-only: Helm values name operator-created Secrets ────────

run "infrastructure_only_values_name_the_secrets_the_operator_creates" {
  command = plan

  variables {
    create_kubernetes_resources  = false
    create_database              = false
    postgres_external_host       = "db.internal.example.com"
    postgres_external_username   = "n8n_app"
    postgres_password_secret_ref = { name = "caller-db-secret", key = "password" }
    create_redis                 = false
    redis_external_host          = "redis.internal.example.com"
    redis_password_secret_ref    = { name = "caller-redis-secret", key = "password" }
  }

  assert {
    condition = (
      yamldecode(output.n8n_helm_values).secretRefs.existingSecret == "n8n-encryption-secret" &&
      yamldecode(output.n8n_helm_values).license.existingSecret.name == "n8n-license-secret" &&
      yamldecode(output.n8n_helm_values).license.existingSecret.key == "license-key"
    )
    error_message = "With no reference inputs, the values must name n8n-encryption-secret and n8n-license-secret for the encryption key and the license."
  }

  assert {
    condition = (
      yamldecode(output.n8n_helm_values).taskRunners.authToken.existingSecret == "n8n-task-runners-secret" &&
      yamldecode(output.n8n_helm_values).taskRunners.authToken.existingSecretKey == "N8N_RUNNERS_AUTH_TOKEN"
    )
    error_message = "The values must name n8n-task-runners-secret for the task-runner token."
  }

  assert {
    condition = (
      yamldecode(output.n8n_helm_values).database.passwordSecret.name == "caller-db-secret" &&
      yamldecode(output.n8n_helm_values).redis.passwordSecret.name == "caller-redis-secret"
    )
    error_message = "The database and Redis Secret names must still follow their own *_secret_ref inputs, which stay legal in this mode."
  }
}

# A caller's *_secret_ref still wins over the fixed names: only the fallback
# to a module-managed Secret changes in this mode.
run "infrastructure_only_values_keep_caller_secret_references" {
  command = plan

  variables {
    create_kubernetes_resources   = false
    n8n_encryption_key_secret_ref = { name = "caller-core-secret", key = "N8N_ENCRYPTION_KEY" }
    n8n_license_key_secret_ref    = { name = "caller-license-secret", key = "activation" }
  }

  assert {
    condition = (
      yamldecode(output.n8n_helm_values).secretRefs.existingSecret == "caller-core-secret" &&
      yamldecode(output.n8n_helm_values).license.existingSecret.name == "caller-license-secret" &&
      yamldecode(output.n8n_helm_values).license.existingSecret.key == "activation"
    )
    error_message = "Caller references for the encryption key and the license must reach the values with their own name and key."
  }
}

# Offline licensing has no license.existingSecret: the certificate reaches
# n8n through env.shared.
run "infrastructure_only_values_support_the_offline_license_certificate" {
  command = plan

  variables {
    create_kubernetes_resources = false
    n8n_license_cert_secret_ref = { name = "caller-license-cert", key = "cert" }
  }

  assert {
    condition     = !contains(keys(yamldecode(output.n8n_helm_values).license), "existingSecret")
    error_message = "The offline certificate path must not render license.existingSecret."
  }

  assert {
    condition     = yamldecode(output.n8n_helm_values).env.shared.N8N_LICENSE_CERT.secretKeyRef.name == "caller-license-cert"
    error_message = "The offline certificate must reach env.shared as a secretKeyRef to the caller's Secret."
  }
}

# The new otel/log-streaming refs render as non-optional secretKeyRefs and
# never touch n8n-env-secret (which does not exist in this mode).
run "infrastructure_only_values_render_otel_and_log_streaming_refs" {
  command = plan

  variables {
    create_kubernetes_resources               = false
    n8n_otel_enabled                          = true
    n8n_otel_exporter_otlp_headers_secret_ref = { name = "caller-otel-secret" }
    n8n_log_streaming_managed_by_env          = true
    n8n_log_streaming_destinations_secret_ref = { name = "caller-log-streaming-secret" }
  }

  assert {
    condition = (
      yamldecode(output.n8n_helm_values).env.shared.N8N_OTEL_EXPORTER_OTLP_HEADERS.secretKeyRef.name == "caller-otel-secret" &&
      yamldecode(output.n8n_helm_values).env.shared.N8N_OTEL_EXPORTER_OTLP_HEADERS.secretKeyRef.key == "headers" &&
      !contains(keys(yamldecode(output.n8n_helm_values).env.shared.N8N_OTEL_EXPORTER_OTLP_HEADERS.secretKeyRef), "optional")
    )
    error_message = "n8n_otel_exporter_otlp_headers_secret_ref must render as a non-optional secretKeyRef to the caller's own Secret."
  }

  assert {
    condition = (
      yamldecode(output.n8n_helm_values).env.shared.N8N_LOG_STREAMING_DESTINATIONS.secretKeyRef.name == "caller-log-streaming-secret" &&
      yamldecode(output.n8n_helm_values).env.shared.N8N_LOG_STREAMING_DESTINATIONS.secretKeyRef.key == "destinations"
    )
    error_message = "n8n_log_streaming_destinations_secret_ref must render as a secretKeyRef to the caller's own Secret."
  }
}

# ── Infrastructure-only: rejected inputs ──────────────────────────────────
# A literal application secret would sit in state with nothing reading it.

run "infrastructure_only_rejects_a_literal_license_key" {
  command = plan

  variables {
    create_kubernetes_resources = false
    n8n_license_key             = "test-license-key-not-real"
  }

  expect_failures = [var.n8n_license_key]
}

run "infrastructure_only_rejects_a_literal_encryption_key" {
  command = plan

  variables {
    create_kubernetes_resources = false
    n8n_encryption_key          = "0123456789abcdef0123456789abcdef0123456789abcdef"
  }

  expect_failures = [var.n8n_encryption_key]
}

run "infrastructure_only_rejects_a_literal_blob_connection_string" {
  command = plan

  variables {
    create_kubernetes_resources  = false
    azure_blob_connection_string = "DefaultEndpointsProtocol=https;AccountName=x;AccountKey=y"
  }

  expect_failures = [var.azure_blob_connection_string]
}

run "infrastructure_only_rejects_a_literal_blob_account_key" {
  command = plan

  variables {
    create_kubernetes_resources = false
    azure_blob_account_key      = "synthetic-account-key"
  }

  expect_failures = [var.azure_blob_account_key]
}

run "infrastructure_only_rejects_a_literal_external_postgres_password" {
  command = plan

  variables {
    create_kubernetes_resources = false
    create_database             = false
    postgres_external_host      = "db.internal.example.com"
    postgres_external_username  = "n8n_app"
    postgres_external_password  = "not-a-real-password"
  }

  expect_failures = [var.postgres_external_password]
}

run "infrastructure_only_rejects_a_literal_external_redis_password" {
  command = plan

  variables {
    create_kubernetes_resources = false
    create_redis                = false
    redis_external_host         = "redis.internal.example.com"
    redis_external_password     = "not-a-real-password"
  }

  expect_failures = [var.redis_external_password]
}

# The rejection covers the external paths only. On the module-managed
# database and Redis the two literals are ignored, as in every mode: only the
# existing ignored-input checks warn about them.
run "infrastructure_only_ignores_literal_passwords_on_module_managed_services" {
  command = plan

  variables {
    create_kubernetes_resources = false
    postgres_external_password  = "ignored-on-managed-postgres"
    redis_external_password     = "ignored-on-managed-redis"
  }

  expect_failures = [
    check.external_postgres_inputs_require_create_database_false,
    check.external_redis_inputs_require_create_redis_false,
  ]

  assert {
    condition     = length(azurerm_postgresql_flexible_server.n8n) == 1 && length(azurerm_managed_redis.n8n) == 1
    error_message = "Literal external passwords must not block the module-managed database and Redis in infrastructure-only mode."
  }
}

# An unauthenticated external Redis (no password, reference, or username)
# stays legal in this mode, and nothing points at a Redis Secret.
run "infrastructure_only_accepts_an_unauthenticated_external_redis" {
  command = plan

  variables {
    create_kubernetes_resources = false
    create_redis                = false
    redis_external_host         = "redis.internal.example.com"
  }

  assert {
    condition     = !contains(keys(yamldecode(output.n8n_helm_values).redis), "passwordSecret")
    error_message = "An unauthenticated external Redis must render no redis.passwordSecret in the values."
  }

  assert {
    condition     = length(yamldecode(output.n8n_keda_trigger_authentication_manifest).spec.secretTargetRef) == 0
    error_message = "An unauthenticated external Redis must render a TriggerAuthentication with no secretTargetRef."
  }
}

run "infrastructure_only_rejects_a_literal_otel_headers" {
  command = plan

  variables {
    create_kubernetes_resources    = false
    n8n_otel_enabled               = true
    n8n_otel_exporter_otlp_headers = "authorization=Bearer not-a-real-token"
  }

  expect_failures = [var.n8n_otel_exporter_otlp_headers]
}

run "infrastructure_only_rejects_literal_log_streaming_destinations" {
  command = plan

  variables {
    create_kubernetes_resources               = false
    n8n_log_streaming_managed_by_env          = true
    n8n_log_streaming_destinations_secret_ref = { name = "caller-log-streaming-secret" }
    n8n_log_streaming_destinations = [
      { type = "webhook", url = "https://example.com/hook" },
    ]
  }

  expect_failures = [var.n8n_log_streaming_destinations]
}

run "infrastructure_only_requires_log_streaming_destinations_ref_when_managed_by_env" {
  command = plan

  variables {
    create_kubernetes_resources      = false
    n8n_log_streaming_managed_by_env = true
  }

  expect_failures = [var.n8n_log_streaming_destinations_secret_ref]
}

# The release owns this rule on the default path. With no release instance
# the output owns it, so a chart that ignores pools still fails the plan.
run "infrastructure_only_rejects_worker_pools_on_a_numbered_chart" {
  command = plan

  variables {
    create_kubernetes_resources = false
    n8n_chart_version           = "2.0.0"
    n8n_worker_pools            = [{ name = "gpu" }]
  }

  expect_failures = [output.n8n_helm_values]
}

# The same handover for the image rule: helm_release.n8n rejects an n8n 2.x
# image on the default path, and the output does it here.
run "infrastructure_only_rejects_an_n8n_2_image" {
  command = plan

  variables {
    create_kubernetes_resources = false
    n8n_image_tag               = "2.44.5"
  }

  expect_failures = [output.n8n_helm_values]
}

# A 3.x pin other than the chart's own appVersion, so the assertion shows the
# pin reaching the values rather than the chart default. The external
# database and Redis make the values known at plan.
run "infrastructure_only_accepts_an_n8n_3_image" {
  command = plan

  variables {
    create_kubernetes_resources  = false
    create_database              = false
    postgres_external_host       = "db.internal.example.com"
    postgres_external_username   = "n8n_app"
    postgres_password_secret_ref = { name = "caller-db-secret", key = "password" }
    create_redis                 = false
    redis_external_host          = "redis.internal.example.com"
    redis_password_secret_ref    = { name = "caller-redis-secret", key = "password" }
    n8n_image_tag                = "3.5.2"
  }

  assert {
    condition     = yamldecode(output.n8n_helm_values).image.tag == "3.5.2"
    error_message = "An n8n 3.x pin must plan in infrastructure-only mode and reach image.tag in the values."
  }
}

# ── Infrastructure-only: relaxed rules ────────────────────────────────────

run "infrastructure_only_does_not_require_existing_keda_prerequisites_confirmed" {
  command = plan

  variables {
    create_kubernetes_resources = false
    install_keda                = false
  }

  assert {
    condition     = module.controllers.keda_installed == false
    error_message = "install_keda = false must plan cleanly in infrastructure-only mode with no existing_keda_prerequisites_confirmed attestation: the operator owns KEDA by construction."
  }
}

run "infrastructure_only_license_references_are_optional" {
  command = plan

  variables {
    create_kubernetes_resources = false
  }

  assert {
    condition     = length(kubernetes_secret.n8n_license) == 0
    error_message = "Infrastructure-only mode must plan cleanly with no license reference at all: the operator creates n8n-license-secret themselves."
  }
}

# ── Infrastructure-only: ignored-input diagnostics ────────────────────────

# The module creates no Kubernetes Ingress in this mode, so ingress_annotations
# has nothing to land on. Only ingress_annotations_require_module_managed_ingress
# warns: the override check reads the same switch and stays silent, so a
# module-control annotation does not draw a second, misleading warning about
# an Ingress that does not exist.
run "infrastructure_only_warns_that_ingress_annotations_are_inert" {
  command = plan

  variables {
    create_kubernetes_resources = false
    ingress_annotations = {
      "appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource" = "platform-rewrite"
    }
  }

  expect_failures = [check.ingress_annotations_require_module_managed_ingress]

  assert {
    condition     = length(kubernetes_ingress_v1.n8n) == 0
    error_message = "Infrastructure-only mode must create no Kubernetes Ingress for ingress_annotations to land on."
  }
}

# With create_ingress = false as well, the existing gateway-tuning check
# already reports the inert annotations, so the new check stays silent and
# the caller sees one warning, not two.
run "infrastructure_only_without_ingress_warns_once_about_annotations" {
  command = plan

  variables {
    create_kubernetes_resources = false
    create_ingress              = false
    ingress_annotations         = { "example.com/team" = "platform" }
  }

  expect_failures = [check.ingress_tuning_requires_module_managed_ingress]
}

# The new check fires only in infrastructure-only mode: on the default path
# the annotations reach the module's Ingress, so it must stay silent there.
run "default_path_does_not_warn_that_ingress_annotations_are_inert" {
  command = plan

  variables {
    n8n_license_key     = "test-license-key-not-real"
    ingress_annotations = { "example.com/team" = "platform" }
  }

  assert {
    condition     = length(kubernetes_ingress_v1.n8n) == 1
    error_message = "The default path must keep the module's Ingress for ingress_annotations to land on."
  }
}

run "infrastructure_only_warns_that_the_keda_attestation_is_ignored" {
  command = plan

  variables {
    create_kubernetes_resources           = false
    install_keda                          = false
    existing_keda_prerequisites_confirmed = true
  }

  expect_failures = [check.existing_keda_prerequisites_ignored_when_module_managed]
}

# ── Mutation checks (section 5.3) ─────────────────────────────────────────
# Each existing passing run above kills a removed guard. Listed here for
# the reviewer; `terraform test` only proves the current code, not the
# counterfactual, so these are verified by hand when touching the gates:
#   - Removing `&& local.n8n_chart_renders_worker_pools`'s mirrored
#     precondition on output.n8n_helm_values is killed by
#     infrastructure_only_rejects_worker_pools_on_a_numbered_chart.
#   - Removing the n8n-3.x mirrored precondition on output.n8n_helm_values
#     is killed by infrastructure_only_rejects_an_n8n_2_image.
#   - Removing `var.create_kubernetes_resources &&` from
#     kubernetes_namespace.n8n's count is killed by
#     infrastructure_only_creates_no_kubernetes_or_helm_resource (namespace
#     assertion) and by toggle_defaults_to_true_and_keeps_every_kubernetes_resource.
