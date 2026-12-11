# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

# Offline fixtures for tests/scripts/check-n8n-chart.sh. The script reads the
# planned helm_release.n8n[0].values attribute from Terraform's verbose JSON test
# output, so these runs exercise the exact value assembled in n8n.tf.

mock_provider "azurerm" {}
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "random" {}
mock_provider "time" {}
mock_provider "kubectl" {}

override_data {
  target = data.azurerm_kubernetes_cluster.existing[0]
  values = {
    id              = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ContainerService/managedClusters/n8ntest-aks"
    oidc_issuer_url = "https://oidc.example.invalid/"
    kube_config = [{
      host                   = "https://aks.example.invalid"
      client_certificate     = "test-certificate"
      client_key             = "test-key"
      cluster_ca_certificate = "test-ca"
      password               = "test-password"
      username               = "test-user"
    }]
  }
}

override_resource {
  target          = azurerm_user_assigned_identity.n8n_workload
  override_during = plan
  values = {
    id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ntest-n8n-workload"
    client_id    = "33333333-3333-3333-3333-333333333333"
    principal_id = "44444444-4444-4444-4444-444444444444"
  }
}

variables {
  location                                     = "eastus"
  resource_group_name                          = "n8ntest-rg"
  friendly_name_prefix                         = "n8ntest"
  vnet_id                                      = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet"
  aks_subnet_id                                = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/aks"
  postgres_subnet_id                           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/postgres"
  redis_subnet_id                              = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/redis"
  appgw_subnet_id                              = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/appgw"
  private_endpoint_subnet_id                   = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/pe"
  n8n_domain                                   = "n8n.test.example.com"
  app_gateway_tls_cert_secret_id               = "https://n8ntest-shared-kv.vault.azure.net/secrets/n8n-tls-cert/abc123"
  n8n_license_key                              = null
  n8n_license_key_secret_ref                   = { name = "test-license", key = "license-key" }
  n8n_encryption_key_secret_ref                = { name = "test-core", key = "N8N_ENCRYPTION_KEY" }
  create_aks                                   = false
  existing_aks_cluster_name                    = "n8ntest-aks"
  existing_aks_resource_group_name             = "n8ntest-rg"
  existing_aks_cluster_prerequisites_confirmed = true
  create_ingress                               = false
  create_database                              = false
  postgres_external_host                       = "test-db.example.invalid"
  postgres_external_username                   = "n8n"
  postgres_external_password                   = null
  postgres_password_secret_ref                 = { name = "test-db", key = "password" }
  create_redis                                 = false
  redis_external_host                          = "test-redis.example.invalid"
  create_blob_storage                          = false
  existing_blob_storage_account_name           = "n8nteststorage"
  existing_blob_container_name                 = "n8n-data"
  existing_blob_container_id                   = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Storage/storageAccounts/n8nteststorage/blobServices/default/containers/n8n-data"
  existing_blob_endpoint                       = "https://n8nteststorage.blob.core.windows.net/"
  existing_blob_prerequisites_confirmed        = true
}

run "multi_main" {
  command = plan

  assert {
    condition = yamldecode(helm_release.n8n[0].values[0]).env.webhookProcessor == {
      EXECUTIONS_DATA_SAVE_ON_SUCCESS        = "all"
      EXECUTIONS_DATA_SAVE_ON_ERROR          = "all"
      EXECUTIONS_DATA_SAVE_ON_PROGRESS       = "false"
      EXECUTIONS_DATA_SAVE_MANUAL_EXECUTIONS = "true"
    }
    error_message = "Webhook processors must receive the default execution-save policies."
  }
}

run "single_main" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas = 1
    n8n_main_hpa_max_replicas = 20
  }
}

run "pg_runtime" {
  command = plan

  variables {
    postgres_connection_timeout_ms             = 45000
    postgres_ping_timeout_ms                   = 15000
    postgres_ping_interval_seconds             = 5
    postgres_ping_max_failures_before_recovery = 6
  }
}

run "ssl_ca" {
  command = plan

  variables {
    postgres_external_ssl_mode = "verify-full"
    postgres_ssl_ca_pem        = "-----BEGIN CERTIFICATE-----\nMIIFake\n-----END CERTIFICATE-----\n"
  }
}

run "worker_timing" {
  command = plan

  variables {
    n8n_queue_worker_lock_duration    = 90000
    n8n_queue_worker_lock_renew_time  = 15000
    n8n_queue_worker_stalled_interval = 45000
    n8n_graceful_shutdown_timeout     = 45
  }
}

run "save_policy" {
  command = plan

  variables {
    n8n_executions_data_save_on_success        = "none"
    n8n_executions_data_save_on_error          = "all"
    n8n_executions_data_save_on_progress       = true
    n8n_executions_data_save_manual_executions = false
  }

  assert {
    condition = yamldecode(helm_release.n8n[0].values[0]).env.webhookProcessor == {
      EXECUTIONS_DATA_SAVE_ON_SUCCESS        = "none"
      EXECUTIONS_DATA_SAVE_ON_ERROR          = "all"
      EXECUTIONS_DATA_SAVE_ON_PROGRESS       = "true"
      EXECUTIONS_DATA_SAVE_MANUAL_EXECUTIONS = "false"
    }
    error_message = "Webhook processors must receive independent save policies and stringified booleans."
  }
}

run "save_policy_inverse" {
  command = plan

  variables {
    n8n_executions_data_save_on_success        = "all"
    n8n_executions_data_save_on_error          = "none"
    n8n_executions_data_save_on_progress       = false
    n8n_executions_data_save_manual_executions = true
  }

  assert {
    condition = yamldecode(helm_release.n8n[0].values[0]).env.webhookProcessor == {
      EXECUTIONS_DATA_SAVE_ON_SUCCESS        = "all"
      EXECUTIONS_DATA_SAVE_ON_ERROR          = "none"
      EXECUTIONS_DATA_SAVE_ON_PROGRESS       = "false"
      EXECUTIONS_DATA_SAVE_MANUAL_EXECUTIONS = "true"
    }
    error_message = "Webhook error retention must vary independently from success retention."
  }
}

run "heap" {
  command = plan

  variables {
    n8n_node_max_old_space_size_mb = 768
  }
}

run "task_runner_config" {
  command = plan

  variables {
    n8n_task_runner_custom_config = {
      config_map_name = "n8n-task-runner-launcher"
    }
  }
}

# Rendered by check-n8n-chart.sh as scaledobject-worker: the chart turns these
# into autoscaling.keda.sh/paused and paused-replicas annotations. 0 is the
# scale-to-zero case the chart guards against Go's falsy zero.
run "worker_pause" {
  command = plan

  variables {
    n8n_worker_keda_pause                = true
    n8n_worker_keda_paused_replica_count = 0
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).keda.worker.pause == true && yamldecode(helm_release.n8n[0].values[0]).keda.worker.pausedReplicaCount == 0
    error_message = "keda.worker.pause and pausedReplicaCount must carry the module inputs."
  }
}

run "dns" {
  command = plan

  variables {
    n8n_dns_config = {
      nameservers = ["10.0.0.10"]
      searches    = ["svc.cluster.local"]
      options     = [{ name = "ndots", value = "1" }, { name = "edns0" }]
    }
  }
}

run "split_url" {
  command = plan

  variables {
    n8n_webhook_url = "https://hooks.test.example.com:8443/n8n/"
  }
}

# Worker-only environment (port-aws-050-enhancements section 2). The chart
# renders env.worker on the worker container only, so check-n8n-chart.sh
# asserts both presence on deployment-worker and absence on deployment-main
# and deployment-webhook-processor.
run "worker_extra_env" {
  command = plan

  variables {
    n8n_worker_extra_env = [
      { name = "N8N_WORKER_ONLY_SETTING", value = "worker-only" },
    ]
  }
}

# Worker pools (port-aws-050-enhancements section 7, early alpha). The
# file-level fixture is already the unauthenticated external-Redis path
# (TLS on, the module default), which is exactly where a pool's keda block must omit
# authenticationRef: the chart schema puts minLength 1 on
# workerGroups[].keda.authenticationRef.name and an empty string fails the
# render. check-n8n-chart.sh renders this against the preview chart build
# (the pinned default chart predates queueMode.workerGroups) and asserts on
# the pool Deployment and ScaledObject.
run "worker_pools" {
  command = plan

  variables {
    n8n_chart_version = "2.0.0-preview.workerpools.1"
    n8n_image_tag     = "3.4.1"
    n8n_worker_pools = [
      { name = "gpu", min_replicas = 0, max_replicas = 3, concurrency = 2 },
    ]
  }
}

# Same pool on an authenticated Redis: the pool's authenticationRef must name
# the module's TriggerAuthentication, matching the default worker's triggers.
run "worker_pools_authenticated" {
  command = plan

  variables {
    n8n_chart_version       = "2.0.0-preview.workerpools.1"
    n8n_image_tag           = "3.4.1"
    redis_external_username = "n8n-queue"
    redis_external_password = "not-a-real-password"
    n8n_worker_pools = [
      { name = "gpu", min_replicas = 0, max_replicas = 3, concurrency = 2 },
    ]
  }
}

# Offline license activation (issue #24). The fixture's n8n_license_key_secret_ref
# is swapped out for n8n_license_cert_secret_ref to prove the config.extraEnv
# secretKeyRef shape passes the chart's real (non-skipped) JSON-schema
# validation and reaches every application pod's env, and that license.enabled
# stays true with no existingSecret/activationKey rendered.
run "license_cert" {
  command = plan

  variables {
    n8n_license_key_secret_ref  = null
    n8n_license_cert_secret_ref = { name = "test-license-cert", key = "cert" }
  }
}

# Helm atomic rollback, task-runner timeout, and execution pruning (issue
# #97, parity with terraform-aws-n8n #224). atomic defaults false
# (helm_release.n8n's atomic/cleanup_on_fail are plan-known top-level
# arguments, asserted directly rather than through the rendered values);
# n8n_task_runner_timeout defaults null (env.shared/env.taskRunner both
# omit N8N_RUNNERS_TASK_TIMEOUT); n8n_pruning_enabled defaults true.
run "helm_atomic_is_off_by_default" {
  command = plan

  assert {
    condition     = helm_release.n8n[0].atomic == false && helm_release.n8n[0].cleanup_on_fail == false
    error_message = "helm_release.n8n must default to atomic = false and cleanup_on_fail = false."
  }

  assert {
    condition     = helm_release.n8n[0].wait == true
    error_message = "helm_release.n8n must still wait for the rollout, so a failed upgrade fails the apply instead of silently succeeding."
  }

  assert {
    condition = (
      !contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.shared), "N8N_RUNNERS_TASK_TIMEOUT")
      && yamldecode(helm_release.n8n[0].values[0]).env.taskRunner == {}
    )
    error_message = "With n8n_task_runner_timeout unset, N8N_RUNNERS_TASK_TIMEOUT must be in neither env.shared nor env.taskRunner, so n8n's own default applies."
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).executions.pruning.enabled == true
      && yamldecode(helm_release.n8n[0].values[0]).executions.pruning.maxAge == 336
      && yamldecode(helm_release.n8n[0].values[0]).executions.pruning.maxCount == 10000
    )
    error_message = "Pruning must default to on, with n8n_pruning_max_age = 336 and n8n_pruning_max_count = 10000."
  }
}

run "helm_atomic_true_turns_on_atomic_only" {
  command = plan

  variables {
    n8n_helm_atomic = true
  }

  assert {
    condition     = helm_release.n8n[0].atomic == true && helm_release.n8n[0].cleanup_on_fail == false
    error_message = "n8n_helm_atomic = true must set atomic on helm_release.n8n and leave cleanup_on_fail off."
  }
}

run "runner_timeout_and_pruning" {
  command = plan

  variables {
    n8n_task_runner_timeout = 900
    n8n_pruning_enabled     = false
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).env.shared["N8N_RUNNERS_TASK_TIMEOUT"] == "900"
      && yamldecode(helm_release.n8n[0].values[0]).env.taskRunner["N8N_RUNNERS_TASK_TIMEOUT"] == "900"
    )
    error_message = "n8n_task_runner_timeout must reach both env.shared (every n8n container) and env.taskRunner (the runner sidecar)."
  }

  assert {
    condition     = yamldecode(helm_release.n8n[0].values[0]).executions.pruning.enabled == false
    error_message = "n8n_pruning_enabled = false must reach executions.pruning.enabled."
  }
}

# Worker concurrency (issue #111). The default fixture leaves both inputs at
# their defaults (n8n_worker_concurrency null, limit -1), so neither
# --concurrency nor N8N_CONCURRENCY_PRODUCTION_LIMIT renders. These two
# fixtures set each one alone; check-n8n-chart.sh renders both against the
# real chart and also proves the chart rejects the two together.
run "worker_concurrency" {
  command = plan

  variables {
    n8n_worker_concurrency = 8
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).queueMode.workerConcurrency == 8
      && !contains(keys(yamldecode(helm_release.n8n[0].values[0]).env.worker), "N8N_CONCURRENCY_PRODUCTION_LIMIT")
    )
    error_message = "n8n_worker_concurrency must render queueMode.workerConcurrency with no N8N_CONCURRENCY_PRODUCTION_LIMIT in env.worker."
  }
}

run "production_limit" {
  command = plan

  variables {
    n8n_execution_concurrency_limit = 50
  }

  assert {
    condition = (
      yamldecode(helm_release.n8n[0].values[0]).env.worker["N8N_CONCURRENCY_PRODUCTION_LIMIT"] == "50"
      && !contains(keys(yamldecode(helm_release.n8n[0].values[0]).queueMode), "workerConcurrency")
    )
    error_message = "n8n_execution_concurrency_limit must render N8N_CONCURRENCY_PRODUCTION_LIMIT in env.worker with no queueMode.workerConcurrency."
  }
}

# Credential-bearing environment (kubernetes_secret_v1.n8n_env). Chart 2.0
# writes every literal env map value into a ConfigMap, so the account key,
# OTLP headers and log-streaming destinations reach env.shared only as
# secretKeyRef references. Each input carries a distinct marker string that
# check-n8n-chart.sh asserts appears nowhere in the rendered chart, while the
# three Deployments carry a secretKeyRef entry for each name.
run "secret_env" {
  command = plan

  variables {
    azure_blob_account_key           = "chart-check-marker-account-key"
    n8n_otel_enabled                 = true
    n8n_otel_exporter_otlp_headers   = "authorization=Bearer chart-check-marker-otlp"
    n8n_log_streaming_managed_by_env = true
    n8n_log_streaming_destinations = [
      { type = "sentry", dsn = "https://chart-check-marker-dsn@sentry.example.invalid/1" },
    ]
  }

  assert {
    condition = (
      toset(local.n8n_secret_env_names) == toset(["N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_KEY", "N8N_OTEL_EXPORTER_OTLP_HEADERS", "N8N_LOG_STREAMING_DESTINATIONS"]) &&
      !strcontains(nonsensitive(helm_release.n8n[0].values[0]), "chart-check-marker")
    )
    error_message = "The account key, OTLP headers and log-streaming destinations must reach the Helm values only as secretKeyRef references, never as literals."
  }
}

run "infrastructure_only_external_services_custom_image" {
  command = plan

  variables {
    create_kubernetes_resources = false
    n8n_image_repository        = "registry.example.invalid/n8n"
    n8n_image_tag               = "3.4.1"
    n8n_task_runner_image_tag   = "3.4.1"
    n8n_image_pull_secrets      = ["regcred"]
    n8n_extra_ca_pem            = <<-EOT
      -----BEGIN CERTIFICATE-----
      MIIBhTCCASugAwIBAgIUdummydummydummydummydummydumMA0GCSqGSIb3DQEB
      CwUAMBMxETAPBgNVBAMMCGR1bW15Y2EwHhcNMjQwMTAxMDAwMDAwWhcNMzQwMTAx
      MDAwMDAwWjATMREwDwYDVQQDDAhkdW1teWNhMFwwDQYJKoZIhvcNAQEBBQADSwAw
      SAJBAK8qdummykeydummykeydummykeydummykeydummykeydummykeydummykey
      QIDAQABo1MwUTAdBgNVHQ4EFgQUdummydummydummydummydummydMB8GA1UdIwQY
      MBaAFHRyJhRyJhRyJhRyJhRyJhRyJhRyJhMA8GA1UdEwEB/wQFMAMBAf8wDQYJKoZI
      hvcNAQELBQADQQBdummydummydummydummydummydummydummydummydummydumm
      -----END CERTIFICATE-----
    EOT
  }

  assert {
    condition     = length(helm_release.n8n) == 0
    error_message = "create_kubernetes_resources = false must leave helm_release.n8n with zero instances."
  }

  assert {
    condition = (
      yamldecode(output.n8n_helm_values).image.repository == "registry.example.invalid/n8n" &&
      yamldecode(output.n8n_helm_values).image.tag == "3.4.1" &&
      yamldecode(output.n8n_helm_values).serviceAccount.create == false
    )
    error_message = "The exported values must carry the custom image repository/tag and disable the chart's own ServiceAccount when image pull Secrets are set, exactly as the module-managed release would render them."
  }
}
