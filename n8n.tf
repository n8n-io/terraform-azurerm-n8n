# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

# ── n8n workload ──────────────────────────────────────────────────────────────

# Generated fallback only — local.n8n_encryption_key prefers a caller-supplied
# var.n8n_encryption_key (database-restore path) and falls back to this
# resource on the module-managed path. Gated to zero when
# n8n_encryption_key_secret_ref selects a caller-managed Secret instead —
# Terraform then has no key value to generate a fallback for.
resource "random_password" "n8n_encryption_key" {
  # Not generated in infrastructure-only mode (create_kubernetes_resources =
  # false): the operator owns the key there, and a generated one would sit in
  # state with nothing reading it.
  count = (var.create_kubernetes_resources && var.n8n_encryption_key == null && !local.n8n_encryption_key_uses_secret_ref) ? 1 : 0

  length           = 48
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

locals {
  # Single source of truth for the key that wraps every credential n8n stores.
  # Consumed by the encryption Secret below and the n8n_encryption_key output.
  # Explicitly null when n8n_encryption_key_secret_ref is set: the module
  # never reads the caller-managed Secret's value, so there is no effective
  # key value to expose. Also null in infrastructure-only mode, where the
  # module neither generates nor accepts a key (its own validation rejects
  # var.n8n_encryption_key there); guarded ahead of the coalesce(), which
  # errors rather than returning null when every argument is null.
  n8n_encryption_key = !var.create_kubernetes_resources ? null : (
    local.n8n_encryption_key_uses_secret_ref ? null : coalesce(var.n8n_encryption_key, try(random_password.n8n_encryption_key[0].result, null))
  )
}

resource "random_password" "n8n_task_runners_token" {
  # Not generated in infrastructure-only mode: the operator creates the
  # n8n-task-runners-secret Secret with a token of their own.
  count = var.create_kubernetes_resources ? 1 : 0

  length  = 48
  special = false
}

# Gated on create_namespace so callers who already own the n8n namespace
# (platform-managed, or shared across teams) can point the module at it
# without Terraform ever creating or deleting it. Every namespaced resource
# below uses local.n8n_namespace (the caller-supplied or module-chosen name)
# rather than this resource's attribute, so nothing downstream depends on
# whether this module owns the namespace. The one exception is the
# n8n_namespace output (outputs.tf), which reads this resource on the
# module-managed path so caller-owned Secrets gain a dependency edge on it.
resource "kubernetes_namespace" "n8n" {
  count = var.create_kubernetes_resources && var.create_namespace ? 1 : 0

  metadata {
    name = local.n8n_namespace
  }

  timeouts {
    delete = "5m"
  }

  depends_on = [time_sleep.aks_api_warmup]
}

# The chart does not render imagePullSecrets on pods or its ServiceAccount.
# When callers provide existing registry Secret names, Terraform creates a
# distinct ServiceAccount that carries those references and the Azure workload
# identity annotation. Secret contents remain caller-owned and never enter this
# module's inputs or state through this contract. Chart 2.0 adds a native
# top-level imagePullSecrets value (n8n-hosting#180) that renders directly on
# each pod spec using the chart's own ServiceAccount; this module keeps its
# distinct-ServiceAccount path because the chart's key carries no workload-
# identity annotation, so adopting it would need this same override anyway.
resource "kubernetes_service_account_v1" "n8n" {
  count = var.create_kubernetes_resources && local.n8n_manages_service_account ? 1 : 0

  metadata {
    name      = local.n8n_service_account_name
    namespace = local.n8n_namespace
    annotations = {
      "azure.workload.identity/client-id" = azurerm_user_assigned_identity.n8n_workload.client_id
    }
  }

  automount_service_account_token = true

  dynamic "image_pull_secret" {
    for_each = var.n8n_image_pull_secrets

    content {
      name = image_pull_secret.value
    }
  }

  depends_on = [kubernetes_namespace.n8n]
}

# ── Secrets ───────────────────────────────────────────────────────────────────

# Gated to zero when postgres_password_secret_ref selects a caller-managed
# Secret instead: the external database path (create_database = false), or
# the module-managed write-only path (postgres_password_write_only = true),
# where the module never holds the password and cannot copy it into a
# Secret. postgres_password_secret_ref's validations in variables.tf reject
# the ref on the managed path otherwise, and reject reusing this Secret's
# name on the write-only path, since the same apply destroys it.
resource "kubernetes_secret" "n8n_db" {
  count = var.create_kubernetes_resources && !local.postgres_password_uses_secret_ref ? 1 : 0

  metadata {
    name      = local.n8n_db_secret_name
    namespace = local.n8n_namespace
  }

  data = {
    password = local.postgres_connection.password
  }

  depends_on = [kubernetes_namespace.n8n]
}

# Created whenever a username is present (module-managed Redis never has one;
# external Redis may) or the password itself is module-managed — i.e. skipped
# entirely only when redis_password_secret_ref selects a caller-managed
# Secret AND no username is configured, matching the "module SHALL not create
# a Redis credential Secret" scenario. The rare combination of a plain
# username alongside a caller-managed password Secret still gets this
# resource, holding only the username; local.redis_password_secret_name
# (locals.tf) points the password reference at the caller's Secret instead.
resource "kubernetes_secret" "n8n_redis" {
  count = var.create_kubernetes_resources && (local.redis_username_present || !local.redis_password_uses_secret_ref) ? 1 : 0

  metadata {
    name      = local.n8n_redis_secret_name
    namespace = local.n8n_namespace
  }

  type = "Opaque"

  data = merge(
    local.redis_username_present ? { username = local.redis_connection.username } : {},
    (local.redis_password_present && !local.redis_password_uses_secret_ref) ? { password = local.redis_connection.password } : {},
  )

  depends_on = [kubernetes_namespace.n8n]
}

# Gated to zero when n8n_license_key_secret_ref selects a caller-managed
# Secret instead, or when n8n_license_cert_secret_ref selects the offline
# N8N_LICENSE_CERT path (rendered through config.extraEnv instead — see
# local.n8n_license_cert_env).
resource "kubernetes_secret" "n8n_license" {
  count = var.create_kubernetes_resources && !(local.n8n_license_key_uses_secret_ref || local.n8n_license_uses_cert) ? 1 : 0

  metadata {
    name      = local.n8n_license_secret_default_name
    namespace = local.n8n_namespace
  }

  data = {
    license-key = var.n8n_license_key
  }

  depends_on = [kubernetes_namespace.n8n]
}

# Gated to zero when n8n_encryption_key_secret_ref selects a caller-managed
# Secret instead. Chart 2.0's secretRefs.env reads only N8N_ENCRYPTION_KEY
# (or N8N_ENCRYPTION_KEY_FILE, which this module does not use) from the
# referenced Secret; N8N_HOST, N8N_PORT and N8N_PROTOCOL are no longer read
# from it (decision 0012). Public URLs come from editor.url/webhook.url
# below, and N8N_PORT is chart-set from service.port.
#
# The three keys are still written, with their chart 1.x values, for one
# release (same as terraform-aws-n8n). Chart 1.x pods read them through
# non-optional secretKeyRefs, so without them any 1.x pod that starts while
# upgrading (the old ReplicaSet replacing an evicted pod mid-rollout, an
# n8n_helm_atomic rollback, or a manual helm rollback to the 1.x revision)
# stays in CreateContainerConfigError. Chart 2.0 ignores them. Remove them
# once rolling back to a chart 1.x release is no longer supported; see
# docs/upgrading-n8n.md.
resource "kubernetes_secret" "n8n_encryption_key" {
  count = var.create_kubernetes_resources && !local.n8n_encryption_key_uses_secret_ref ? 1 : 0

  metadata {
    name      = local.n8n_encryption_secret_default_name
    namespace = local.n8n_namespace
  }

  data = {
    N8N_ENCRYPTION_KEY = local.n8n_encryption_key
    N8N_HOST           = var.n8n_domain
    N8N_PORT           = tostring(local.n8n_service_port)
    N8N_PROTOCOL       = "http"
  }

  depends_on = [kubernetes_namespace.n8n]
}

resource "kubernetes_secret" "n8n_task_runners" {
  count = var.create_kubernetes_resources ? 1 : 0

  metadata {
    name      = local.n8n_task_runners_secret_name
    namespace = local.n8n_namespace
  }

  data = {
    N8N_RUNNERS_AUTH_TOKEN = random_password.n8n_task_runners_token[0].result
  }

  depends_on = [kubernetes_namespace.n8n]
}

# Credential-bearing environment variables (local.n8n_secret_env_names). Chart
# 2.0 writes every literal env.shared value into a ConfigMap, which anyone
# with ConfigMap read access in the namespace can see. These values are
# referenced from env.shared through secretKeyRef instead, which the chart
# renders into each container's env list, never a ConfigMap. The payload still
# enters Terraform state, as it did before through the Helm values.
#
# Created whenever the module manages Kubernetes resources, empty when none
# of those inputs is in effect, for two
# reasons. A count would depend on whether a sensitive input is null, which is
# unknown at plan time when a caller wires in a credential another resource
# creates in the same apply. And a Secret that disappears when the last input
# is cleared would leave the previous Helm revision referencing a Secret that
# no longer exists. The references are optional (local.n8n_secret_env_refs)
# for the same rollback reason at key level: Terraform updates this Secret
# before the Helm release, so a removed key must not stop a pod that still
# runs the previous template from starting.
resource "kubernetes_secret_v1" "n8n_env" {
  count = var.create_kubernetes_resources ? 1 : 0

  metadata {
    name      = local.n8n_env_secret_name
    namespace = local.n8n_namespace
  }

  data = local.n8n_secret_env_data

  depends_on = [kubernetes_namespace.n8n]
}

# Caller-supplied extra CA (n8n_extra_ca_pem). Public certificates only.
resource "kubernetes_secret_v1" "n8n_ca_bundle" {
  count = var.create_kubernetes_resources && local.n8n_extra_ca_enabled ? 1 : 0

  metadata {
    name      = local.n8n_extra_ca_secret_name
    namespace = local.n8n_namespace
  }

  data = {
    "ca.crt" = trimspace(var.n8n_extra_ca_pem)
  }

  # Deliberately no create_before_destroy, unlike terraform-aws-n8n.
  # Terraform propagates create_before_destroy to every dependency and stores
  # it in state, and this Secret depends (through kubernetes_namespace.n8n and
  # time_sleep.aks_api_warmup) on the AKS cluster and node pools. A forced
  # replacement of any of those fixed-name resources would then try to create
  # the new one first and fail on the name, for every caller, even with
  # n8n_extra_ca_pem unset. The cost of leaving it off: setting the input back
  # to null deletes this Secret before the Helm update removes the mount, so
  # old pods can log FailedMount until they are replaced (docs/tls-proxy.md).

  depends_on = [kubernetes_namespace.n8n]
}

# ── Helm values ───────────────────────────────────────────────────────────────
# The values helm_release.n8n receives, as one YAML string. A local rather
# than inline in the release so the n8n_helm_values output can return the
# same string: with create_kubernetes_resources = false there is no release,
# and a cluster operator installs the chart with these values instead. Both
# readers take this one expression, so they cannot drift apart.
#
# The chart is pinned to 2.0.0 (see var.n8n_chart_version and
# docs/upgrading-n8n.md for the move from 1.16.0). The application and task-runner images share one n8n
# version, n8n_image_tag when set, else the chart's appVersion, so storage and
# runner protocol changes cannot drift between pod families.
locals {
  n8n_helm_values = yamlencode(merge({
    image = merge(
      var.n8n_image_tag == null ? {} : { tag = var.n8n_image_tag },
      var.n8n_image_repository == null ? {} : { repository = var.n8n_image_repository },
    )

    # license.enabled stays true on the cert path too: the chart also gates
    # N8N_MULTI_MAIN_SETUP_ENABLED on license.enabled (not on which credential
    # backs it), so turning it off would silently break multi-main leader
    # election. existingSecret is omitted on the cert path because the chart's
    # license helper only ever maps it to N8N_LICENSE_ACTIVATION_KEY, never
    # N8N_LICENSE_CERT (local.n8n_license_cert_env renders that entry instead).
    license = merge(
      { enabled = true },
      local.n8n_license_uses_cert ? {} : {
        existingSecret = {
          name = local.n8n_license_secret_name
          key  = local.n8n_license_secret_key
        }
      },
    )

    # spec.replicas ownership differs per Deployment on chart 1.16.0:
    # - main: the chart renders it unconditionally (multiMain.replicas or
    #   replicaCount, selected by multiMain.enabled), so it is set to the HPA
    #   floor and a Helm upgrade at the floor never scales main down first.
    # - worker: the chart omits it whenever a KEDA ScaledObject renders for
    #   the worker (n8n.autoscalerOwnsReplicas, chart #201). This module always
    #   enables KEDA with non-empty triggers and a floor of at least 1, so the
    #   ScaledObject owns the count outright; workerReplicaCount below only
    #   gates whether the worker Deployment exists (0 would remove it).
    # - webhook-processor: still rendered unconditionally, because this module
    #   never enables the chart's own webhook KEDA scaler or HPA. scaling.tf's
    #   HPA targets the Deployment from outside the chart, so the chart has no
    #   way to know an autoscaler owns it.
    # The pinned schema requires multiMain.replicas >= 2 only while enabled,
    # so leaving it at the configured minimum is safe on both branches.
    multiMain = {
      enabled  = local.n8n_main_multi_enabled
      replicas = var.n8n_main_hpa_min_replicas
      antiAffinity = {
        type = "preferred"
      }
      setup = {
        keyTtl        = 10
        checkInterval = 3
      }
    }

    # Consumed only when multiMain is disabled (deployment-main.yaml's
    # ternary), but always set to the same effective floor for clarity.
    replicaCount = var.n8n_main_hpa_min_replicas

    # Single-main uses Recreate to avoid two main pods running briefly during
    # a rolling upgrade, which would duplicate scheduled-trigger and webhook
    # processing outside multi-main's leader election. Multi-main omits this
    # override ({} deep-merges as a no-op; null would delete the chart's
    # default and break `.Values.strategy.type`) and keeps the chart's default
    # rollout behavior. The chart exposes only this one top-level `strategy`,
    # consumed by the main, worker, and webhook-processor Deployments alike,
    # so single-main also rolls workers and webhook processors with Recreate.
    # This is not a general at-most-one guarantee: it does not protect against
    # manual pod deletion, node loss, or forced operations.
    strategy = local.n8n_main_multi_enabled ? {} : {
      type = "Recreate"
    }

    queueMode = merge(
      {
        enabled            = true
        workerReplicaCount = var.n8n_worker_keda_min_replicas
        # queueMode.workerConcurrency is deliberately never set.
        # n8n_worker_concurrency (the former way to set it) is a removed
        # tombstone (variables.tf): n8n takes a worker's concurrency from
        # N8N_CONCURRENCY_PRODUCTION_LIMIT (env.worker, local.n8n_env_worker
        # below) over the --concurrency flag anyway, so
        # n8n_execution_concurrency_limit is the one input governing it now.
      },
      # One additional worker Deployment and ScaledObject per pool. Omitted
      # entirely on the default path. See worker-pools.tf.
      length(local.n8n_worker_groups) > 0 ? { workerGroups = local.n8n_worker_groups } : {},
    )

    webhookProcessor = {
      enabled                                = true
      replicaCount                           = var.n8n_webhook_hpa_min_replicas
      disableProductionWebhooksOnMainProcess = true
    }

    # useExternal no longer exists on chart 2.0.0 (confirmed via
    # helm template against the published chart): database.type =
    # "postgresdb" plus host already select the external database, the only
    # mode this module ever sends.
    database = {
      type     = "postgresdb"
      host     = local.postgres_connection.host
      port     = local.postgres_connection.port
      database = local.postgres_connection.database
      schema   = "public"
      user     = local.postgres_connection.username
      # ca is set only while postgres_ssl_ca_pem is set and the mode verifies
      # the certificate (local.postgres_ssl_ca_values in locals.tf). The chart
      # renders it into its ConfigMap as DB_POSTGRESDB_SSL_CA (PEM content),
      # so a Helm rollback restores the previous CA and a CA change rolls the
      # pods through the chart's checksum/config annotation.
      ssl = merge(
        {
          enabled            = local.postgres_connection.ssl_mode != "disable"
          rejectUnauthorized = contains(["verify-ca", "verify-full"], local.postgres_connection.ssl_mode)
        },
        local.postgres_ssl_ca_values,
      )
      passwordSecret = {
        name = local.postgres_password_secret_name
        key  = local.postgres_password_secret_key
      }
    }

    # useExternal no longer exists on chart 2.0.0 (confirmed via helm
    # template against the published chart): queue mode connects to
    # redis.host directly, with nothing left to toggle.
    redis = merge({
      enabled  = true
      host     = local.redis_connection.host
      port     = local.redis_connection.port
      username = local.redis_connection.username == null ? "" : local.redis_connection.username
      tls      = local.redis_connection.tls_enabled
      },
      local.redis_password_present ? {
        passwordSecret = {
          name = local.redis_password_secret_name
          key  = local.redis_password_secret_key
        }
      } : {},
      # Bull worker timing overrides (section 4) plus the graceful shutdown
      # timeout (redis.worker.timeout -> N8N_GRACEFUL_SHUTDOWN_TIMEOUT).
      # Empty when every input is null, so the chart's own redis.worker
      # defaults (60000/10000/30000 ms / 30s) apply unchanged. The chart
      # renders N8N_GRACEFUL_SHUTDOWN_TIMEOUT's ConfigMap entry
      # unconditionally and extraEnv is appended after it, so a caller
      # duplicate would silently win over the chart's value. Every extra_env
      # input rejects the name at plan time for that reason (see the
      # reservation in local.n8n_managed_env_names).
      length(local.n8n_queue_worker_settings) == 0 ? {} : {
        worker = local.n8n_queue_worker_settings
      },
    )

    podLabels = {
      "azure.workload.identity/use" = "true"
    }

    serviceAccount = {
      create = !local.n8n_manages_service_account
      name   = local.n8n_service_account_name
      annotations = {
        "azure.workload.identity/client-id" = azurerm_user_assigned_identity.n8n_workload.client_id
      }
    }

    secretRefs = {
      existingSecret = local.n8n_encryption_secret_name
    }

    service = {
      type = "ClusterIP"
      port = local.n8n_service_port
    }

    resources = {
      main = {
        requests = { cpu = var.n8n_main_cpu_request, memory = var.n8n_main_memory_request }
        limits   = { cpu = var.n8n_main_cpu_limit, memory = var.n8n_main_memory_limit }
      }
      worker = {
        requests = { cpu = var.n8n_worker_cpu_request, memory = var.n8n_worker_memory_request }
        limits   = { cpu = var.n8n_worker_cpu_limit, memory = var.n8n_worker_memory_limit }
      }
      webhookProcessor = {
        requests = { cpu = var.n8n_webhook_cpu_request, memory = var.n8n_webhook_memory_request }
        limits   = { cpu = var.n8n_webhook_cpu_limit, memory = var.n8n_webhook_memory_limit }
      }
    }

    executions = {
      timeout    = var.n8n_execution_timeout
      timeoutMax = var.n8n_execution_timeout_max
      # No concurrency block: chart 2.0.0 stable removed
      # executions.concurrency.productionLimit (it rendered in the earlier
      # 2.0.0-rc.1/n8n-hosting#250 tree, but the stable release does not).
      # The limit reaches workers as N8N_CONCURRENCY_PRODUCTION_LIMIT in
      # env.worker instead (local.n8n_env_worker below), matching
      # terraform-aws-n8n #206.
      data = {
        saveOnError          = var.n8n_executions_data_save_on_error
        saveOnSuccess        = var.n8n_executions_data_save_on_success
        saveOnProgress       = var.n8n_executions_data_save_on_progress
        saveManualExecutions = var.n8n_executions_data_save_manual_executions
      }
      pruning = {
        enabled            = var.n8n_pruning_enabled
        maxAge             = var.n8n_pruning_max_age
        maxCount           = var.n8n_pruning_max_count
        hardDeleteBuffer   = 1
        hardDeleteInterval = 15
        softDeleteInterval = 60
      }
    }

    # Public URLs are chart-set from editor.url/webhook.url as of chart 2.0
    # (decision 0012); the chart's Secret no longer carries N8N_HOST or
    # N8N_PROTOCOL to build a fallback from, and with no chart-managed
    # ingress configured here (this module manages its own Ingress outside
    # the chart) there is no other source for either URL. Editor identity
    # always stays on n8n_domain; webhook base is independently overridable
    # (local.n8n_effective_webhook_url, e.g. examples/split-ingress).
    editor = {
      url = local.n8n_editor_base_url
    }

    webhook = {
      url = local.n8n_effective_webhook_url
    }

    config = {
      timezone = var.n8n_timezone
    }

    # Chart 2.0 delivers every non-secret environment variable as flat
    # per-component maps rendered into ConfigMaps and loaded with envFrom
    # (decision 0012), replacing the nine `extraEnv` lists chart 1.x used.
    # `shared` reaches main, worker and webhook-processor pods; `worker` and
    # `webhookProcessor` layer on top of it for that component alone. A key
    # the chart itself sets from a value (N8N_PORT from service.port,
    # N8N_EDITOR_BASE_URL from editor.url, N8N_WEBHOOK_URL from webhook.url,
    # above) fails the render if it also appears in one of these maps, so
    # this module never repeats a value it has already expressed through a
    # dedicated chart key.
    env = {
      shared = merge(
        {
          N8N_LOG_LEVEL                         = var.n8n_log_level
          N8N_LOG_OUTPUT                        = var.n8n_log_output
          N8N_ENFORCE_SETTINGS_FILE_PERMISSIONS = "true"
        },
        # N8N_WEBHOOK_URL itself is chart-set from webhook.url above. Only
        # the deprecated WEBHOOK_URL alias — which the chart does not
        # render, and which n8n reads only on images older than 2.30.0 —
        # still needs an explicit entry here.
        { for e in local.n8n_legacy_webhook_url_env : e.name => e.value },
        {
          N8N_PROXY_HOPS                          = tostring(var.n8n_proxy_hops)
          DB_POSTGRESDB_POOL_SIZE                 = tostring(local.postgres_connection.pool_size)
          N8N_RUNNERS_TASK_REQUEST_TIMEOUT        = tostring(var.n8n_task_runner_request_timeout)
          N8N_LICENSE_DETACH_FLOATING_ON_SHUTDOWN = tostring(var.n8n_license_detach_floating_on_shutdown)
        },
        # Task-runner timeout (issue #97, parity with terraform-aws-n8n
        # #224). Null (the default) sends neither this entry nor the
        # env.taskRunner one below, so n8n's own default applies (60s on
        # n8n 3.x). When set, the runner sidecar applies the limit too and
        # env.shared does not reach it, so the same value is repeated in
        # env.taskRunner.
        var.n8n_task_runner_timeout == null ? {} : { N8N_RUNNERS_TASK_TIMEOUT = tostring(var.n8n_task_runner_timeout) },
        # PostgreSQL connection/health-check runtime tuning (section 3).
        # Null inputs contribute no entries and retain n8n's pinned
        # defaults.
        { for e in local.n8n_postgres_runtime_env : e.name => e.value },
        # DB_POSTGRESDB_SSL_ENABLED is chart-set from database.ssl.enabled
        # as of chart 2.0: the n8n-io/n8n-hosting#175 ConfigMap-key bug this
        # module used to work around (rendering DB_POSTGRESDB_SSL_ENABLED
        # itself whenever the effective ssl_mode was not "disable") is fixed
        # upstream, and database.ssl.enabled is already set that way above,
        # so no entry is needed here.
        # Optional shared V8 heap ceiling (section 6). Null contributes no
        # entries and leaves n8n/Node's own default and any caller
        # NODE_OPTIONS in n8n_extra_env in place.
        { for e in local.n8n_node_heap_env : e.name => e.value },
        # Storage-mode variables live in env.shared because the chart has
        # no Azure-native values block. This shared map renders on main,
        # worker, and webhook containers, which queue mode requires. n8n
        # reads each object from the backend recorded in its ID; the Azure
        # connection below stays rendered while
        # azure_blob_retain_read_access is true, so moving writes to
        # database does not strand existing Azure objects.
        {
          N8N_DEFAULT_BINARY_DATA_MODE    = var.n8n_binary_data_storage_mode
          N8N_EXECUTION_DATA_STORAGE_MODE = var.n8n_execution_data_storage_mode
        },
        # The connection string and account key are not literals here: they
        # arrive through local.n8n_secret_env_refs below.
        local.n8n_azure_storage_enabled ? merge(
          { N8N_EXTERNAL_STORAGE_AZURE_CONTAINER_NAME = local.azure_blob_connection.container_name },
          { for e in local.azure_blob_endpoint_env : e.name => e.value },
          local.azure_blob_connection.connection_string != null ? {} : merge(
            { N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_NAME = local.azure_blob_connection.account_name },
            local.azure_blob_connection.auth_auto_detect ? {
              N8N_EXTERNAL_STORAGE_AZURE_AUTH_AUTO_DETECT = "true"
            } : {},
          ),
        ) : {},
        # Credential-bearing values (Azure Blob connection string or account
        # key, OTLP headers, log-streaming destinations) as secretKeyRef
        # references to kubernetes_secret_v1.n8n_env, so they never land in
        # the chart's env ConfigMaps. Each name is present exactly when the
        # literal used to be.
        local.n8n_secret_env_refs,
        local.n8n_caller_secret_env_refs,
        # Offline license activation (issue #24). Empty unless
        # n8n_license_cert_secret_ref is set; see local.n8n_license_cert_env.
        local.n8n_license_cert_env,
        var.n8n_metrics_enabled ? {
          N8N_METRICS = "true"
        } : {},
        var.n8n_reinstall_missing_packages ? {
          N8N_REINSTALL_MISSING_PACKAGES = "true"
        } : {},
        # OpenTelemetry settings are omitted as one block when disabled.
        # When enabled, null tuning inputs stay absent so n8n's own
        # defaults apply. OTLP headers are a secretKeyRef reference
        # (local.n8n_secret_env_refs above); the value still enters
        # Terraform state through kubernetes_secret_v1.n8n_env.
        var.n8n_otel_enabled ? merge(
          { N8N_OTEL_ENABLED = "true" },
          var.n8n_otel_exporter_otlp_endpoint == null ? {} : { N8N_OTEL_EXPORTER_OTLP_ENDPOINT = var.n8n_otel_exporter_otlp_endpoint },
          var.n8n_otel_exporter_service_name == null ? {} : { N8N_OTEL_EXPORTER_SERVICE_NAME = var.n8n_otel_exporter_service_name },
          var.n8n_otel_traces_sample_rate == null ? {} : { N8N_OTEL_TRACES_SAMPLE_RATE = tostring(var.n8n_otel_traces_sample_rate) },
          var.n8n_otel_traces_include_node_spans == null ? {} : { N8N_OTEL_TRACES_INCLUDE_NODE_SPANS = tostring(var.n8n_otel_traces_include_node_spans) },
          var.n8n_otel_traces_inject_outbound == null ? {} : { N8N_OTEL_TRACES_INJECT_OUTBOUND = tostring(var.n8n_otel_traces_inject_outbound) },
          var.n8n_otel_traces_production_only == null ? {} : { N8N_OTEL_TRACES_PRODUCTION_ONLY = tostring(var.n8n_otel_traces_production_only) },
        ) : {},
        # Enterprise log streaming uses n8n's environment-managed settings
        # activation pattern. The typed destinations JSON can carry
        # authentication headers and DSNs, so it is a secretKeyRef
        # reference (local.n8n_secret_env_refs above).
        var.n8n_log_streaming_managed_by_env ? {
          N8N_LOG_STREAMING_MANAGED_BY_ENV = "true"
        } : {},
        var.n8n_community_packages_prevent_loading ? {
          N8N_COMMUNITY_PACKAGES_PREVENT_LOADING = "true"
        } : {},
        var.n8n_community_packages_registry == null ? {} : {
          N8N_COMMUNITY_PACKAGES_REGISTRY = var.n8n_community_packages_registry
        },
        var.n8n_custom_extensions_path == null ? {} : {
          N8N_CUSTOM_EXTENSIONS = var.n8n_custom_extensions_path
        },
        !var.n8n_templates_enabled ? {
          N8N_TEMPLATES_ENABLED = "false"
        } : {},
        !var.n8n_personalization_enabled ? {
          N8N_PERSONALIZATION_ENABLED = "false"
        } : {},
        # File-based credential overwrites from a caller-managed Secret. The
        # matching volume and read-only mount are assembled in locals.tf
        # and rendered onto all three n8n pod types below. This is n8n's
        # generic "<VAR>_FILE" convention (readEnv in @n8n/config), not a
        # dedicated setting, and readEnv prefers CREDENTIALS_OVERWRITE_DATA
        # over the _FILE variant wherever it appears, which is why
        # n8n_extra_env rejects both names while this entry is active.
        { for e in local.n8n_credentials_overwrite_env : e.name => e.value },
        # Trust bundle for a TLS-intercepting proxy or private CA. The
        # volume and mount come from locals.tf; the name is rejected in
        # every extra_env input while n8n_extra_ca_pem is set.
        { for e in local.n8n_extra_ca_env : e.name => e.value },
        # Worker pools (n8n alpha). The feature is inert unless this is set
        # on the mains, which resolve a project's pool and enqueue to it,
        # as well as the workers, which read N8N_WORKER_POOL_NAME. Webhook
        # pods ignore it but are harmless to set, and env.shared reaches
        # all three. Emitted only when pools are declared, so an untouched
        # deployment sees no diff. The name is reserved in
        # n8n_managed_env_names, so declaring a pool is the only way to
        # switch the feature on. See worker-pools.tf.
        length(var.n8n_worker_pools) > 0 ? {
          N8N_WORKER_POOLS_ENABLED = "true"
        } : {},
        # Caller-supplied escape hatch, merged last so it can shadow
        # anything above it; var.n8n_extra_env is validated against
        # local.n8n_managed_env_names and local.n8n_managed_env_prefixes
        # (variables.tf) so it cannot shadow a module- or chart-managed
        # connection/identity/storage/license var, and chart 2.0 itself
        # also fails the render if a key here is one the chart already
        # sets from a value (decision 0012).
        { for e in var.n8n_extra_env : e.name => e.value },
      )

      # N8N_CONCURRENCY_PRODUCTION_LIMIT comes first, only while
      # n8n_execution_concurrency_limit is not -1 (n8n's own "disabled"
      # value, nothing to emit for it): chart 2.0.0 removed
      # executions.concurrency.productionLimit and asks for the variable in
      # env.worker instead, where n8n uses it as each worker's concurrency.
      # n8n_worker_extra_env cannot repeat the name while it is set
      # (local.n8n_managed_env_names), so merge order never decides it.
      worker = merge(
        var.n8n_execution_concurrency_limit != -1 ? { N8N_CONCURRENCY_PRODUCTION_LIMIT = tostring(var.n8n_execution_concurrency_limit) } : {},
        { for e in var.n8n_worker_extra_env : e.name => e.value },
      )

      # The chart renders executions.data only on main and worker pods
      # (re-checked against the pinned chart:
      # tests/scripts/check-n8n-chart.sh's duplicate detector fails if the
      # chart ever adds them to webhook pods too). The webhook process
      # also decides retention when a queued run finishes, so it must
      # receive the same defaults. Keep these role-specific to avoid
      # duplicating the chart-owned entries on main and worker containers.
      webhookProcessor = {
        EXECUTIONS_DATA_SAVE_ON_SUCCESS        = var.n8n_executions_data_save_on_success
        EXECUTIONS_DATA_SAVE_ON_ERROR          = var.n8n_executions_data_save_on_error
        EXECUTIONS_DATA_SAVE_ON_PROGRESS       = tostring(var.n8n_executions_data_save_on_progress)
        EXECUTIONS_DATA_SAVE_MANUAL_EXECUTIONS = tostring(var.n8n_executions_data_save_manual_executions)
      }

      # env.taskRunner reaches the task-runner sidecar only; env.shared does
      # not. Inert (empty) by default: n8n_task_runner_timeout is null, so
      # this stays {} and the runner keeps n8n's own default. See the
      # env.shared entry above for the companion value.
      taskRunner = var.n8n_task_runner_timeout == null ? {} : { N8N_RUNNERS_TASK_TIMEOUT = tostring(var.n8n_task_runner_timeout) }
    }

    lifecycle = {
      main = {
        terminationGracePeriodSeconds = var.n8n_termination_grace_period
        preStop = {
          enabled = true
          command = ["/bin/sh", "-c", "sleep ${var.n8n_prestop_sleep}"]
        }
      }
      worker = {
        terminationGracePeriodSeconds = var.n8n_termination_grace_period
        preStop = {
          enabled = true
          command = ["/bin/sh", "-c", "sleep ${var.n8n_prestop_sleep}"]
        }
      }
      webhookProcessor = {
        terminationGracePeriodSeconds = var.n8n_termination_grace_period
        preStop = {
          enabled = true
          command = ["/bin/sh", "-c", "sleep ${var.n8n_prestop_sleep}"]
        }
      }
    }

    # Single-main allows voluntary eviction (minAvailable = 0) because
    # Recreate already accepts the resulting downtime; multi-main protects
    # one available replica during voluntary disruption. Chart 2.0 (decision
    # 0004) renders no PDB at all for single-main instead of one with
    # minAvailable = 0 — the same operator-facing outcome, one fewer object
    # in the cluster. check-n8n-chart.sh's single-main fixture asserts that
    # omission against the chart 2.0 checkout.
    pdb = {
      enabled      = true
      minAvailable = local.n8n_main_multi_enabled ? 1 : 0
    }

    # Top-level chart values render on main, worker, and webhook-processor
    # application containers.
    extraVolumes      = local.n8n_extra_volumes
    extraVolumeMounts = local.n8n_extra_volume_mounts

    # Optional pod DNS configuration (port-aws-040-enhancements section 8).
    # local.n8n_dns_config_values is already null-stripped; {} renders as an
    # empty map that the chart's `with` guard treats as absent, so leaving
    # this unconditional keeps every default deployment's dnsConfig omitted.
    dnsConfig = local.n8n_dns_config_values

    # nativePythonRunner no longer exists on chart 2.0.0 (confirmed via
    # helm template against the published chart): the task runner image
    # decides whether Python runs, and the default n8nio/runners image runs
    # both JavaScript and Python. n8n_task_runner_python_enabled is now a
    # deprecated, accept-true-only input (variables.tf).
    taskRunners = {
      enabled = var.n8n_task_runners_enabled
      mode    = "external"
      # repository is merged in only when set, mirroring the top-level
      # image block above, so the chart's default n8nio/runners repository
      # stays the default for every caller who has not mirrored it.
      image = merge(
        var.n8n_task_runner_image_tag == null && var.n8n_image_tag == null ? {} : { tag = coalesce(var.n8n_task_runner_image_tag, var.n8n_image_tag) },
        var.n8n_task_runner_image_repository == null ? {} : { repository = var.n8n_task_runner_image_repository },
      )
      authToken = {
        existingSecret    = var.create_kubernetes_resources ? kubernetes_secret.n8n_task_runners[0].metadata[0].name : local.n8n_task_runners_secret_name
        existingSecretKey = "N8N_RUNNERS_AUTH_TOKEN"
      }
      launcher = {
        logLevel            = "info"
        autoShutdownTimeout = var.n8n_task_runner_auto_shutdown_timeout
      }
      # Caller-owned ConfigMap; the module never creates or reads its
      # payload. Omitted (enabled = false) keeps the runner image's own
      # default launcher configuration file.
      customConfig = local.n8n_task_runner_custom_config_values
      resources = {
        requests = { cpu = var.n8n_task_runner_cpu_request, memory = var.n8n_task_runner_memory_request }
        limits   = { cpu = var.n8n_task_runner_cpu_limit, memory = var.n8n_task_runner_memory_limit }
      }
    }

    # The chart can render the main HPA while KEDA owns workers. chart 2.0
    # renders its own n8n-webhook-processor HPA by default (ported from
    # terraform-aws-n8n #206, found live against the released chart), which
    # collides on name with the Terraform-managed HPA scaling.tf owns, so
    # that one is explicitly disabled here.
    hpa = {
      main = {
        enabled                        = true
        minReplicas                    = var.n8n_main_hpa_min_replicas
        maxReplicas                    = local.n8n_main_hpa_effective_max_replicas
        targetCPUUtilizationPercentage = var.n8n_main_hpa_cpu_threshold
      }
      webhookProcessor = {
        enabled = false
      }
    }

    # Workers scale on both waiting jobs and active jobs held while a task
    # runner is processing them. KEDA takes the maximum result across triggers.
    # Both triggers use the same canonical Redis connection and secret-backed
    # TriggerAuthentication contract.
    keda = {
      enabled = true
      worker = {
        pollingInterval = 15
        cooldownPeriod  = 300
        minReplicaCount = var.n8n_worker_keda_min_replicas
        maxReplicaCount = var.n8n_worker_keda_max_replicas
        # Rendered as ScaledObject annotations by the chart (autoscaling.keda.sh/
        # paused, paused-replicas). A null count renders as YAML null, which the
        # chart's kindIs "invalid" guard treats as unset; the schema types it
        # ["integer", "null"], so no conditional merge is needed.
        pause              = var.n8n_worker_keda_pause
        pausedReplicaCount = var.n8n_worker_keda_paused_replica_count
        triggers = [
          for list_name in local.n8n_bull_queue_keys : {
            type = "redis"
            metadata = {
              address    = "${local.redis_connection.host}:${local.redis_connection.port}"
              listName   = list_name
              listLength = tostring(var.n8n_worker_keda_jobs_per_replica)
              enableTLS  = tostring(local.redis_connection.tls_enabled)
            }
            authenticationRef = {
              name = local.redis_authentication_enabled ? local.n8n_redis_keda_auth_name : ""
            }
          }
        ]
      }
    }
    },
    # Forced-rollout annotations (local.n8n_pod_annotations). The chart merges
    # podAnnotations into every pod template but does not document the key in
    # values.yaml; verified against the pinned chart and the worker-pools
    # preview. Merged only when non-empty so a default deployment renders
    # byte-identical values and sees no Helm diff.
    length(local.n8n_pod_annotations) > 0 ? { podAnnotations = local.n8n_pod_annotations } : {},
  ))
}

# ── Helm release ──────────────────────────────────────────────────────────────
# Skipped in infrastructure-only mode (create_kubernetes_resources = false):
# see local.n8n_helm_values above and the n8n_helm_values output, which
# mirrors both preconditions below so the operator sees the same errors.
# Explicit multiMain.setup, wait, and timeout settings preserve the
# migration-leader and rollback safeguards from the former workload tier.
# atomic (var.n8n_helm_atomic, default false) is opt-in: Helm's own rollback
# restores Kubernetes objects but never the database, so an automatic
# rollback after a one-way migration such as n8n 3.0's can start an older
# n8n on a schema it cannot run on. With atomic off, a failed install or
# upgrade fails the apply and leaves the release for the caller to fix
# forward or roll back by hand (docs/upgrading-n8n.md#rolling-back;
# docs/troubleshooting.md for the hashicorp/helm 3.3.0 failed-first-install
# recovery). cleanup_on_fail stays off unconditionally: it runs before any
# rollback and would delete objects the updated Deployments already
# reference, which an atomic rollback removes anyway.
resource "helm_release" "n8n" {
  count = var.create_kubernetes_resources ? 1 : 0

  name            = "n8n"
  repository      = var.n8n_chart_repository
  chart           = "n8n"
  version         = var.n8n_chart_version
  namespace       = local.n8n_namespace
  wait            = true
  timeout         = var.n8n_helm_timeout
  atomic          = var.n8n_helm_atomic
  cleanup_on_fail = false

  values = [local.n8n_helm_values]

  lifecycle {
    # A hard stop rather than a check: a chart that predates
    # queueMode.workerGroups accepts the key and renders nothing, so with
    # pools declared this release would apply clean, switch
    # N8N_WORKER_POOLS_ENABLED on across every pod, and leave no pool
    # Deployment or ScaledObject behind it. A prerelease version is exempt
    # automatically (local.n8n_chart_renders_worker_pools takes it at the
    # caller's word), so a preview build still installs; a numbered version
    # is exempt only if the caller attests it via
    # n8n_worker_pools_chart_verified. See worker-pools.tf.
    precondition {
      condition     = length(var.n8n_worker_pools) > 0 ? local.n8n_chart_renders_worker_pools : true
      error_message = local.n8n_worker_pools_chart_error
    }

    # Chart 2.x needs n8n 3.x (ported from terraform-aws-n8n #206). Chart
    # 2.0.0 configures task runners the way n8n 3.x expects (N8N_RUNNERS_MODE
    # from the launcher, no runner token on main), and an n8n 2.x main then
    # stops at startup with a missing runner token, so the release never
    # becomes ready. n8n_chart_version accepts only chart major 2 or higher,
    # prereleases included (variables.tf), so this applies to every accepted
    # chart, a 2.x worker-pools preview build too; there is no prerelease
    # exemption, matching terraform-aws-n8n. Only a readable version is
    # checked (local.n8n_image_version_parts); a null n8n_image_tag is never
    # checked, because the chart's own n8n 3.x appVersion applies, and a tag
    # with no parseable version cannot be judged.
    precondition {
      condition = local.n8n_image_version_parts == null ? true : (
        tonumber(local.n8n_image_version_parts[0]) >= 3
      )
      error_message = local.n8n_image_needs_n8n_3_error
    }
  }

  depends_on = [
    kubernetes_namespace.n8n,
    module.controllers,
    kubectl_manifest.keda_trigger_authentication,
    azurerm_federated_identity_credential.n8n_workload,
    kubernetes_service_account_v1.n8n,
    kubernetes_secret.n8n_task_runners,
    kubernetes_secret_v1.n8n_ca_bundle,
    kubernetes_secret_v1.n8n_env,
    # n8n only exits on an Azure connection failure while Azure is a write
    # mode; for azure_blob_retain_read_access it logs nothing and starts
    # without the Azure reader. Create the grant before the release rolls
    # pods. Role propagation can still lag; see docs/data-storage.md.
    azurerm_role_assignment.n8n_blob_data_contributor,
  ]
}

# ── Storage and observability diagnostics ────────────────────────────────────

# Compatibility credentials and custom endpoints are inert when neither an
# active nor historical storage mode uses Azure. This is a warning rather than
# a validation failure because callers may stage credentials before a rollout.
check "azure_blob_tuning_requires_an_azure_mode" {
  assert {
    condition = local.n8n_azure_storage_enabled ? true : (
      var.azure_blob_connection_string == null &&
      var.azure_blob_account_key == null &&
      var.azure_blob_endpoint == null &&
      var.azure_blob_binary_retention_days == null
    )
    error_message = "Azure Blob credentials, endpoint, or retention tuning is set while neither storage mode uses Azure and azure_blob_retain_read_access is false. The values are ignored by n8n. Select an Azure storage mode, set azure_blob_retain_read_access = true to keep historical Azure objects readable, or clear the inert settings."
  }
}

check "otel_tuning_requires_master_switch" {
  assert {
    condition = var.n8n_otel_enabled ? true : (
      var.n8n_otel_exporter_otlp_endpoint == null &&
      var.n8n_otel_exporter_otlp_headers == null &&
      var.n8n_otel_exporter_otlp_headers_secret_ref == null &&
      var.n8n_otel_exporter_service_name == null &&
      var.n8n_otel_traces_sample_rate == null &&
      var.n8n_otel_traces_include_node_spans == null &&
      var.n8n_otel_traces_inject_outbound == null &&
      var.n8n_otel_traces_production_only == null
    )
    error_message = "One or more n8n_otel_* tuning inputs are set while n8n_otel_enabled is false, so no N8N_OTEL_* variables will reach the pods. Enable OpenTelemetry or clear the inert tuning inputs."
  }
}

check "log_streaming_destinations_require_managed_by_env" {
  assert {
    condition     = var.n8n_log_streaming_managed_by_env ? true : (length(var.n8n_log_streaming_destinations) == 0 && var.n8n_log_streaming_destinations_secret_ref == null)
    error_message = "n8n_log_streaming_destinations or n8n_log_streaming_destinations_secret_ref is set while n8n_log_streaming_managed_by_env is false, so the destination JSON will not reach the pods. Enable environment management or clear the inert destinations."
  }
}

# ── Custom image and extension diagnostics ───────────────────────────────────
# These combinations can be intentional, so checks emit plan warnings instead
# of rejecting the configuration. Hard failures remain in variable validation
# for paths, volume references, image references, and environment collisions.

# Only covers the public runner repository. With n8n_task_runner_image_repository
# set, the sidecar no longer pulls n8nio/runners, so this message would name the
# wrong image; custom_task_runner_repository_needs_an_explicit_tag covers that
# case instead, and the two never fire together. Same split as
# terraform-aws-n8n. With n8n_image_tag null the runner inherits the chart's
# appVersion, which n8nio/runners publishes, and
# custom_image_repository_needs_an_explicit_tag reports the missing tag
# instead, so this one stays quiet.
check "custom_image_tag_needs_a_task_runner_tag" {
  assert {
    condition = var.n8n_image_repository != null && var.n8n_image_tag != null ? (
      var.n8n_task_runners_enabled ? (
        var.n8n_task_runner_image_repository == null ? var.n8n_task_runner_image_tag != null : true
      ) : true
    ) : true
    error_message = "n8n_image_repository is set with task runners enabled and the default runner repository, but n8n_task_runner_image_tag is null. Set the runner tag to the underlying n8n version used by the custom application image so n8nio/runners resolves to an existing, protocol-compatible image."
  }
}

# A runner mirror with no explicit tag inherits n8n_image_tag, or the chart's
# appVersion when that is also null. That is fine when the mirror publishes
# that tag, so this is a warning, not a validation: a hard rule would reject a
# valid mirror that carries the inherited tag.
check "custom_task_runner_repository_needs_an_explicit_tag" {
  assert {
    condition = var.n8n_task_runner_image_repository != null ? (
      var.n8n_task_runners_enabled ? var.n8n_task_runner_image_tag != null : true
    ) : true
    error_message = "n8n_task_runner_image_repository is set but n8n_task_runner_image_tag is null, so the runner sidecar's tag falls back to n8n_image_tag (${coalesce(var.n8n_image_tag, "null, so the chart's appVersion")}). If that tag does not exist in ${coalesce(var.n8n_task_runner_image_repository, "the runner repository")}, every pod carrying a runner sidecar fails with ImagePullBackOff and the Helm release rolls back. Set n8n_task_runner_image_tag to a tag that exists in this repository. Ignore this warning only if the repository publishes the inherited tag."
  }
}

# A mirrored application image with no tag gets the chart's own default tag
# appended, which moves with n8n_chart_version and may not exist in the
# mirror. Ported from terraform-aws-n8n.
check "custom_image_repository_needs_an_explicit_tag" {
  assert {
    condition     = var.n8n_image_repository == null || var.n8n_image_tag != null
    error_message = "n8n_image_repository is set but n8n_image_tag is null, so the chart appends its own default tag (its appVersion on upstream charts from 1.12.0, such as 2.43.5 for chart 1.16.0). That tag moves with n8n_chart_version, and the repository must already carry it, or every n8n pod fails with ImagePullBackOff and the Helm release rolls back. Pin n8n_image_tag to a tag the repository publishes."
  }
}

# With n8n_image_tag null, the 2.19.0 and 2.29.0 floors in variables.tf and
# the WEBHOOK_URL cut-over (locals.tf) trust the chart's appVersion only on a
# verified chart (local.n8n_chart_default_image_current). Anywhere else the
# running version is unknown at plan time, so warn whether or not a
# floor-gated feature is on: Azure Blob mode is the default, and a floating
# stable tag also means unreviewed database migrations on every pod restart.
check "n8n_image_version_is_known" {
  assert {
    condition     = !local.n8n_image_version_unknown
    error_message = "n8n_image_tag is null and n8n_chart_version \"${var.n8n_chart_version}\" from ${var.n8n_chart_repository} is not an upstream numbered chart at 1.12.0 or later, so the pods run whatever tag that chart defaults to (charts before 1.12.0 and the worker-pools preview use the floating stable tag). The plan cannot check the n8n 2.29.0 floor (Azure Blob modes) or the 2.19.0 floor (n8n_log_streaming_managed_by_env), and WEBHOOK_URL is rendered next to N8N_WEBHOOK_URL in case the image predates 2.30.0. Pin n8n_image_tag to the version that chart runs."
  }
}

check "task_runner_image_tag_matches_application_version" {
  assert {
    condition = var.n8n_task_runner_image_tag == null ? true : (
      var.n8n_image_tag == null ? false : var.n8n_task_runner_image_tag == join(".", regex("^([0-9]+)\\.([0-9]+)\\.([0-9]+)", var.n8n_image_tag))
    )
    error_message = "n8n_task_runner_image_tag does not match the semantic n8n version at the start of n8n_image_tag. Runner and application protocols are versioned together; use the underlying application version without a custom image suffix. With n8n_image_tag null the application follows the chart's appVersion, which this check cannot compare, while the runner stays pinned across chart bumps; pin n8n_image_tag too, or clear the runner tag."
  }
}

check "task_runner_image_tag_requires_task_runners" {
  assert {
    condition     = var.n8n_task_runner_image_tag != null ? var.n8n_task_runners_enabled : true
    error_message = "n8n_task_runner_image_tag is set while n8n_task_runners_enabled is false, so the tag is inert. Enable task runners or clear the tag."
  }
}

check "task_runner_image_repository_requires_task_runners" {
  assert {
    condition     = var.n8n_task_runner_image_repository != null ? var.n8n_task_runners_enabled : true
    error_message = "n8n_task_runner_image_repository is set while n8n_task_runners_enabled is false, so no runner sidecar is deployed and the repository is inert. Enable task runners or clear the repository."
  }
}

check "worker_keda_paused_replica_count_requires_pause" {
  assert {
    condition     = var.n8n_worker_keda_paused_replica_count != null ? var.n8n_worker_keda_pause : true
    error_message = "n8n_worker_keda_paused_replica_count is set while n8n_worker_keda_pause is false. The chart only renders autoscaling.keda.sh/paused-replicas while the ScaledObject is paused, so the count is inert. Set n8n_worker_keda_pause = true or clear the count."
  }
}

# Pause is only reliable from chart 1.13.0 (local.n8n_worker_keda_pause_supported
# in scaling.tf). A chart older than 1.12.0, including the 1.11.0-based
# worker-pools preview, does not read keda.worker.pause at all, so the pause
# silently never takes effect and workers keep consuming jobs. Chart 1.12.0
# reads it but still renders the worker's spec.replicas on every upgrade, so
# any later apply that changes the release while paused writes the floor back
# over KEDA's held count. Silent for a custom n8n_chart_repository, whose chart
# this module cannot verify. No companion worker-floor check is needed (unlike
# terraform-aws-n8n): n8n_worker_keda_min_replicas is validated to >= 1, so the
# worker ScaledObject always renders.
check "worker_keda_pause_requires_a_supported_chart" {
  assert {
    condition     = (var.n8n_worker_keda_pause || var.n8n_worker_keda_paused_replica_count != null) ? local.n8n_worker_keda_pause_supported : true
    error_message = "n8n_worker_keda_pause or n8n_worker_keda_paused_replica_count is set, but n8n_chart_version on the upstream n8n_chart_repository predates 1.13.0. Charts older than 1.12.0 (including the 1.11.0-based worker-pools preview) do not read keda.worker.pause at all, so workers keep consuming jobs. Chart 1.12.0 reads it but still sets the worker Deployment's spec.replicas on every Helm upgrade, so a later apply while paused can write the replica floor back over the held count. Use n8n_chart_version 1.13.0 or newer, or clear these inputs."
  }
}

# Warning half of the shutdown-window rule. An explicit
# n8n_graceful_shutdown_timeout that does not fit is a hard validation error on
# that variable. Left null, the chart still renders its own default, which must
# fit the same way, but this was never checked before that input existed, so a
# hard error here would break configurations that already plan. Skipped
# entirely for a custom n8n_chart_repository (local.n8n_graceful_shutdown_default_applies),
# whose values.yaml default this module cannot verify.
check "graceful_shutdown_fits_grace_period" {
  assert {
    condition     = local.n8n_graceful_shutdown_default_applies ? local.n8n_chart_default_graceful_shutdown_timeout + var.n8n_prestop_sleep < var.n8n_termination_grace_period : true
    error_message = "n8n_graceful_shutdown_timeout is unset, so n8n uses the chart's default shutdown timeout of ${local.n8n_chart_default_graceful_shutdown_timeout}s. That plus n8n_prestop_sleep (${var.n8n_prestop_sleep}s) does not stay below n8n_termination_grace_period (${var.n8n_termination_grace_period}s), so Kubernetes can SIGKILL a pod before n8n finishes shutting down and interrupt running executions. Set n8n_graceful_shutdown_timeout to a value that fits, lower n8n_prestop_sleep, or raise n8n_termination_grace_period."
  }
}

check "custom_extensions_path_requires_a_source" {
  assert {
    condition = var.n8n_custom_extensions_path != null ? (
      var.n8n_image_repository != null ? true : anytrue([
        for mount in var.n8n_extra_volume_mounts :
        mount.mount_path == var.n8n_custom_extensions_path ? true : startswith(var.n8n_custom_extensions_path, "${mount.mount_path}/")
      ])
    ) : true
    error_message = "n8n_custom_extensions_path is set, but no custom image or extra volume mount puts files at that path. Supply n8n_image_repository, mount a declared volume over the path, or clear the path."
  }
}

check "extra_volumes_should_be_mounted" {
  assert {
    condition = alltrue([
      for volume in var.n8n_extra_volumes :
      contains([for mount in var.n8n_extra_volume_mounts : mount.name], volume.name)
    ])
    error_message = "An n8n_extra_volumes entry has no matching n8n_extra_volume_mounts entry, so the volume is inert. Add a mount or remove the volume."
  }
}

check "image_pull_secrets_need_a_custom_image" {
  assert {
    condition     = length(var.n8n_image_pull_secrets) > 0 ? var.n8n_image_repository != null || (var.n8n_task_runner_image_repository != null && var.n8n_task_runners_enabled) : true
    error_message = "n8n_image_pull_secrets is set while no custom image is in effect: n8n_image_repository is null, and n8n_task_runner_image_repository is either null or ignored because n8n_task_runners_enabled is false. Registry Secrets are attached to the ServiceAccount but every pod still uses its public chart image. Set one of the private custom repositories or clear the inert Secret names."
  }
}

# ── Helm-release settle gate ──────────────────────────────────────────────────
resource "time_sleep" "n8n_helm_settle" {
  count = var.create_kubernetes_resources ? 1 : 0

  create_duration = "${var.n8n_helm_post_install_settle_seconds}s"

  depends_on = [helm_release.n8n]
}

# ── Pod disruption budgets ────────────────────────────────────────────────────
# The chart (checked on 1.16.0) renders a budget for the main pods only, so the
# webhook processors and the default worker get theirs here, selecting the
# labels the chart puts on those Deployments' pods. maxUnavailable = 1, not
# minAvailable: minAvailable = 1 on a one-replica Deployment (the default
# worker floor) would block every voluntary eviction and stall AKS node-image
# upgrades and autoscaler scale-downs. Referencing helm_release.n8n.name orders
# each budget after the release on create and before it on destroy.
resource "kubernetes_pod_disruption_budget_v1" "n8n_webhook" {
  count = var.create_kubernetes_resources && var.n8n_webhook_pdb_enabled ? 1 : 0

  metadata {
    name      = "n8n-webhook-processor"
    namespace = local.n8n_namespace
  }

  spec {
    max_unavailable = "1"

    selector {
      match_labels = {
        "app.kubernetes.io/name"      = "n8n"
        "app.kubernetes.io/component" = "webhook-processor"
        "app.kubernetes.io/instance"  = helm_release.n8n[0].name
      }
    }
  }
}

resource "kubernetes_pod_disruption_budget_v1" "n8n_worker" {
  count = var.create_kubernetes_resources && var.n8n_worker_pdb_enabled ? 1 : 0

  metadata {
    name      = "n8n-worker"
    namespace = local.n8n_namespace
  }

  spec {
    max_unavailable = "1"

    selector {
      match_labels = {
        "app.kubernetes.io/name"      = "n8n"
        "app.kubernetes.io/component" = "worker"
        "app.kubernetes.io/instance"  = helm_release.n8n[0].name
      }
    }
  }
}
