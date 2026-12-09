# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

# ── Locals ────────────────────────────────────────────────────────────────
# Shared values: the common tag set merged onto every taggable resource and
# deterministic resource names derived from `var.friendly_name_prefix`. Every
# name embeds the prefix so sibling deployments in the same subscription /
# region don't collide on the globally-unique Azure namespaces (storage
# account, Key Vault, App Gateway public-IP DNS label).
#
# Ported from `modules/infra/locals.tf` (the resource-name shape stays
# stable as resources move out of the two submodules and into this root per
# align-azure-with-aws-capabilities sections 2–6) plus the n8n namespace
# local from `modules/workload/locals.tf`. `redis_name` renames the former
# `redis_cache_name` local: section 4 replaces `azurerm_redis_cache` with
# `azurerm_managed_redis`, so the generic name avoids re-introducing the
# legacy resource type into the name.
#
# Azure name-length limits the names below must respect:
#   - Storage Account   3–24 chars (lowercase alnum only — no hyphens)
#   - PostgreSQL FS     3–63 chars (lowercase + digits + hyphens)
#   - AKS cluster       1–63 chars (alnum + hyphens)
#   - Redis             1–63 chars (alnum + hyphens)
#   - Key Vault         3–24 chars (alnum + hyphens)
#
# `friendly_name_prefix` is validated as ^[a-z0-9]{2,12}$ in variables.tf, so
# every suffix below fits within the tightest 24-char Storage Account / Key
# Vault limit. `substr()` is defensive truncation in case that validation is
# ever loosened.

locals {
  common_tags = merge(
    {
      ManagedBy = "terraform"
      Project   = "n8n"
    },
    var.common_tags,
  )

  cluster_name = "${var.friendly_name_prefix}-aks"

  # true only when aks_private_dns_zone_id names a caller-owned zone (not the
  # "System" sentinel or the default null) -- aks.tf switches the cluster's
  # identity to a module-created UserAssigned identity in that case, since
  # Azure requires the identity to already hold Private DNS Zone Contributor
  # on the zone and Network Contributor on the VNet before cluster create (a
  # SystemAssigned identity has no ID to grant a role to until after the
  # cluster exists). "None" is rejected by the variable's validation.
  #
  # var.aks_private_dns_zone_custom_identity overrides this inference with a
  # plan-known literal when the comparison above cannot be: a caller passing
  # a same-apply-created zone ID (e.g. azurerm_private_dns_zone.foo.id) hands
  # this local an unknown string, and an unknown value feeding `count` below
  # makes Terraform reject the plan. Setting the override explicitly decouples
  # the identity-path decision from the zone ID's actual value.
  aks_uses_custom_private_dns_zone = (
    var.aks_private_dns_zone_custom_identity != null ? var.aks_private_dns_zone_custom_identity : (
      var.aks_private_dns_zone_id != null &&
      var.aks_private_dns_zone_id != "System"
    )
  )
  postgres_server_name = "${var.friendly_name_prefix}-postgres"
  redis_name           = "${var.friendly_name_prefix}-redis"
  storage_account_name = substr("${var.friendly_name_prefix}n8nfiles", 0, 24)
  app_gateway_name     = "${var.friendly_name_prefix}-appgw"
  appgw_pip_name       = "${var.friendly_name_prefix}-appgw-pip"
  appgw_nsg_name       = "${var.friendly_name_prefix}-appgw-nsg"

  # ── AKS per-pool sizing overrides ─────────────────────────────────────────
  # aks_system_node_vm_size/_count_min/_count_max (variables.tf) let a caller
  # size the system (default) node pool independently of the n8n-facing user
  # (n8nuser) pool. Each override defaults to null, which falls back to the
  # matching shared aks_node_* value — the pre-existing shared-sizing behavior
  # every release before this input existed, so a caller who never sets these
  # sees no plan change. Consumed by aks.tf (the default_node_pool block) and
  # scaling.tf (the advisory capacity model).
  aks_system_node_vm_size_effective   = coalesce(var.aks_system_node_vm_size, var.aks_node_vm_size)
  aks_system_node_count_min_effective = coalesce(var.aks_system_node_count_min, var.aks_node_count_min)
  aks_system_node_count_max_effective = coalesce(var.aks_system_node_count_max, var.aks_node_count_max)

  # ── AKS node pool Kubernetes version ──────────────────────────────────────
  # orchestrator_version for both node pools (aks.tf). The cluster version is
  # passed through verbatim, so a minor alias ("1.36") stays a minor alias:
  # AKS resolves it to the latest GA patch at upgrade time and keeps the
  # alias as the pool's orchestratorVersion, which is also what a pool
  # created with no orchestrator_version stores (the cluster's
  # kubernetes_version), so unchanged clusters plan no diff. null leaves the
  # attribute unset; the provider marks it Optional+Computed, so the pools
  # keep whatever version Azure reports and only the control plane follows
  # aks_kubernetes_version.
  aks_node_pool_orchestrator_version = var.aks_node_pools_follow_cluster_version ? var.aks_kubernetes_version : null

  # Hand-maintained, deliberately conservative floor for
  # check.aks_kubernetes_version_within_documented_support_floor (aks.tf,
  # issue #95 acceptance criterion 5). Terraform cannot query Azure's live
  # supported-versions window at plan time, so this is not derived from
  # anything computable — update it by hand when
  # https://learn.microsoft.com/azure/aks/supported-kubernetes-versions
  # moves, and keep it at or below every version this module actively
  # tests (the aks_kubernetes_version default and the keda_chart_version
  # tested window are both minor 36 as of this writing) so a default
  # configuration never trips the warning.
  aks_kubernetes_minimum_supported_minor = 33

  # The aks_cluster UserAssigned identity (aks.tf) replaces SystemAssigned
  # for either of two reasons: a BYO private DNS zone (above), or KMS etcd
  # encryption, which AKS rejects on a SystemAssigned identity ("Azure Key
  # Vault KMS feature does not support cluster identity type
  # SystemAssigned"). Only plan-known booleans feed this: a key ID created in
  # the same apply would otherwise make the identity's count unknown, so
  # aks_kms_key_vault_key_id's validation requires one of the two KMS
  # toggles whenever the key ID is set. Keeping a toggle on after clearing
  # the key ID keeps the identity and its grants while KMS is turned off.
  aks_kms_identity_requested = var.aks_kms_role_assignment_enabled || var.aks_kms_cluster_identity_enabled
  aks_needs_user_assigned_identity = (
    local.aks_uses_custom_private_dns_zone ||
    local.aks_kms_identity_requested
  )

  # Namespace names and chart-rendered service coordinates stay centralized so
  # Kubernetes resources, KEDA manifests, outputs, and caller-owned ingress can
  # share one contract.
  n8n_namespace                      = var.n8n_namespace
  keda_namespace                     = var.keda_namespace
  n8n_db_secret_name                 = "n8n-db-secret"
  n8n_redis_secret_name              = "n8n-redis-secret"
  n8n_license_secret_default_name    = "n8n-license-secret"
  n8n_encryption_secret_default_name = "n8n-encryption-secret"
  n8n_task_runners_secret_name       = "n8n-task-runners-secret"
  n8n_redis_keda_auth_name           = "n8n-redis-keda-auth"
  n8n_service_port                   = 5678

  # ── Main topology selection ──────────────────────────────────────────────
  # n8n_main_hpa_min_replicas is the only topology selector (design.md
  # decision 2): a minimum of 1 selects single-main queue mode, which does
  # not require feat:multipleMainInstances; a minimum above 1 selects
  # multi-main, the default. A caller-configured higher main maximum stays
  # valid input in single-main but has no effect — the effective ceiling
  # below clamps to 1 so the chart HPA and scaling.tf's capacity model never
  # exceed what the single-replica path renders.
  n8n_main_multi_enabled              = var.n8n_main_hpa_min_replicas > 1
  n8n_main_hpa_effective_max_replicas = local.n8n_main_multi_enabled ? var.n8n_main_hpa_max_replicas : 1

  # Paths that must reach the webhook processors rather than the mains: the
  # five endpoint families n8n disables on the main pods when production
  # webhooks are off (packages/cli/src/abstract-server.ts, the
  # `if (this.webhooksEnabled)` block), plus two fixed callback paths.
  #
  # The Slack and Telegram human-in-the-loop callbacks are NOT sub-paths of
  # /webhook-waiting. The same block registers them by appending a suffix to the
  # endpoint name with no slash (-slack and -telegram,
  # packages/core/src/utils/hitl-callback-reference.ts), from n8n 2.32.0, giving
  # /webhook-waiting-slack and /webhook-waiting-telegram. A Prefix rule for
  # /webhook-waiting matches whole path elements only on controllers such as
  # NGINX and Gateway API, so a caller-owned ingress needs each path
  # (#94). AGIC renders Prefix as a string-prefix pattern, so the module-managed
  # Application Gateway already matched them through /webhook*; they are listed
  # anyway so the output and the Ingress agree.
  #
  # When bumping the n8n chart or image, re-read the whole block for new routes.
  # Nothing automated compares this list to n8n. Append new entries at the end:
  # the list is exposed as an output, so reordering moves entries a caller may
  # read by position.
  n8n_webhook_path_prefixes = [
    "/webhook",
    "/webhook-waiting",
    "/form",
    "/form-waiting",
    "/mcp",
    "/webhook-waiting-slack",
    "/webhook-waiting-telegram",
  ]

  # Editor test-mode endpoints are served by main pods only. AGIC renders a
  # pathType=Prefix rule as an Application Gateway string-prefix pattern
  # (`/webhook*`), which also matches `/webhook-test/...`, and the gateway
  # evaluates path rules in declared order. These prefixes therefore have to
  # be routed to the main Service ahead of the production prefixes above, or
  # test webhooks, Form Trigger test mode, and MCP test mode land on
  # webhook-processor pods that return 404.
  n8n_test_webhook_path_prefixes = [
    "/webhook-test",
    "/form-test",
    "/mcp-test",
  ]

  # The canonical host remains authoritative for n8n's advertised editor and
  # webhook URLs. Additional domains are routing aliases only. Normalize every
  # host once so the Ingress, section 12 DNS records, and certificate guidance
  # cannot drift on case or duplicate entries.
  n8n_ingress_domains = distinct(concat(
    [lower(var.n8n_domain)],
    [for domain in var.n8n_additional_domains : lower(domain)],
  ))

  # Editor identity always stays on n8n_domain (design.md decision 8): REST
  # and OAuth2 credential callbacks must return to the same host that serves
  # the editor UI. The webhook base is independently overridable so a caller
  # can advertise production webhooks on a different public host (e.g.
  # examples/split-ingress) without moving editor traffic. Null retains the
  # prior single-host behavior.
  n8n_editor_base_url       = "https://${var.n8n_domain}"
  n8n_effective_webhook_url = coalesce(var.n8n_webhook_url, local.n8n_editor_base_url)

  # n8n reads N8N_WEBHOOK_URL from 2.30.0 on and logs WEBHOOK_URL as
  # deprecated from that release. An older image reads only WEBHOOK_URL and
  # otherwise builds webhook URLs from N8N_PROTOCOL://N8N_HOST:N8N_PORT, which
  # here is the internal http://<n8n_domain>:5678/. So the legacy name is sent
  # only to images older than 2.30.0. Same cut-over as terraform-aws-n8n's
  # n8n_needs_legacy_webhook_url_env. With n8n_image_tag null the module sends
  # no image.tag and the chart's own default runs
  # (local.n8n_chart_default_image_current). An unknown version still gets
  # WEBHOOK_URL: harmless on 2.30.0+, required below it. try() keeps a
  # malformed tag from erroring here, so n8n_image_tag's own validation
  # reports it instead.
  n8n_image_known_current   = var.n8n_image_tag == null && local.n8n_chart_default_image_current
  n8n_image_version_unknown = var.n8n_image_tag == null && !local.n8n_chart_default_image_current
  n8n_image_version_parts   = var.n8n_image_tag == null ? null : try(regex("^([0-9]+)\\.([0-9]+)\\.", var.n8n_image_tag), null)
  # Shared by the n8n-3.x precondition on helm_release.n8n, ported from
  # terraform-aws-n8n #206.
  n8n_image_needs_n8n_3_error = local.n8n_image_version_parts == null ? "" : "The pinned n8n image reads as version ${local.n8n_image_version_parts[0]}.${local.n8n_image_version_parts[1]} (from n8n_image_tag), but n8n chart 2.x needs n8n 3.x: it configures task runners the way n8n 3.x expects, and an n8n 2.x main stops at startup with a missing runner token. Set n8n_image_tag to an n8n 3.x version, or leave it null to use the chart's own version. Upgrading from n8n 2.x is one-way; see docs/upgrading-n8n.md."
  n8n_needs_legacy_webhook_url_env = local.n8n_image_version_parts != null ? (
    tonumber(local.n8n_image_version_parts[0]) < 2 || (
      tonumber(local.n8n_image_version_parts[0]) == 2 &&
      tonumber(local.n8n_image_version_parts[1]) < 30
    )
  ) : !local.n8n_image_known_current
  # N8N_WEBHOOK_URL itself is chart-set from webhook.url (n8n.tf, decision
  # 0012) and is never rendered as a user env map entry. Only the
  # deprecated WEBHOOK_URL alias, which the chart does not render, still
  # needs an explicit env.shared entry, and only for images old enough to
  # read nothing else.
  n8n_legacy_webhook_url_env = local.n8n_needs_legacy_webhook_url_env ? [
    { name = "WEBHOOK_URL", value = local.n8n_effective_webhook_url },
  ] : []

  appgw_frontend_ip_configuration_name = "appgw-frontend-ip"
  appgw_rewrite_xff_name               = "n8n-strip-xff-port"
  appgw_ingress_default_annotations = merge(
    {
      "appgw.ingress.kubernetes.io/ssl-redirect"                = "true"
      "appgw.ingress.kubernetes.io/backend-protocol"            = "http"
      "appgw.ingress.kubernetes.io/appgw-ssl-certificate"       = "appgw-ssl-cert"
      "appgw.ingress.kubernetes.io/request-timeout"             = "300"
      "appgw.ingress.kubernetes.io/connection-draining"         = "true"
      "appgw.ingress.kubernetes.io/connection-draining-timeout" = "30"
      "appgw.ingress.kubernetes.io/cookie-based-affinity"       = "true"
    },
    # AGIC attaches no rewrite rule set at all when an Ingress carries both
    # rewrite-rule-set and rewrite-rule-set-custom-resource, so a caller's
    # gateway-defined rule set replaces the X-Forwarded-For rewrite instead of
    # leaving both unattached. check.ingress_annotations_override_module_controls
    # (ingress.tf) warns on either annotation.
    contains(keys(var.ingress_annotations), "appgw.ingress.kubernetes.io/rewrite-rule-set") ? {} : {
      "appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource" = local.appgw_rewrite_xff_name
    },
    var.appgw_frontend_mode == "internal" ? {
      "appgw.ingress.kubernetes.io/use-private-ip" = "true"
    } : {},
  )
  appgw_ingress_annotations = merge(local.appgw_ingress_default_annotations, var.ingress_annotations)
  appgw_ingress_control_annotation_names = toset(concat(
    keys(local.appgw_ingress_default_annotations),
    [
      "appgw.ingress.kubernetes.io/use-private-ip",
      "appgw.ingress.kubernetes.io/rewrite-rule-set",
      "appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource",
    ],
  ))

  # The chart creates the workload-identity service account by default. It does
  # not expose imagePullSecrets, so the module takes ownership only when callers
  # provide existing registry Secret names. A distinct name avoids colliding
  # with the chart-owned account while one apply switches ownership. Chart 2.0
  # adds a native top-level imagePullSecrets value (n8n-hosting#180), but it
  # attaches to the chart's own ServiceAccount, not a workload-identity one, so
  # this module keeps the distinct-ServiceAccount path.
  n8n_manages_service_account = length(var.n8n_image_pull_secrets) > 0
  n8n_service_account_name    = local.n8n_manages_service_account ? "n8n-enterprise-pull" : "n8n-enterprise"

  # Translate typed snake_case volume inputs to the Kubernetes camelCase shape
  # accepted by the chart's all-pod extra volume values. Kubernetes expects an
  # integer defaultMode, while callers supply an octal string to avoid decimal
  # interpretation by Terraform. Caller entries keep their order; the managed
  # credential-overwrite Secret volume and its read-only mount are appended
  # last when n8n_credentials_overwrite_secret_ref is set. That volume projects
  # only the selected key, so the pod never sees the Secret's other keys, and
  # the module never reads the payload itself.
  n8n_extra_volumes = concat(
    [
      for volume in var.n8n_extra_volumes : merge(
        { name = volume.name },
        volume.config_map == null ? {} : {
          configMap = merge(
            { name = volume.config_map.name },
            volume.config_map.default_mode == null ? {} : {
              defaultMode = parseint(volume.config_map.default_mode, 8)
            },
          )
        },
        volume.secret == null ? {} : {
          secret = merge(
            { secretName = volume.secret.secret_name },
            volume.secret.default_mode == null ? {} : {
              defaultMode = parseint(volume.secret.default_mode, 8)
            },
          )
        },
        volume.persistent_volume_claim == null ? {} : {
          persistentVolumeClaim = merge(
            { claimName = volume.persistent_volume_claim.claim_name },
            volume.persistent_volume_claim.read_only == null ? {} : {
              readOnly = volume.persistent_volume_claim.read_only
            },
          )
        },
      )
    ],
    var.n8n_credentials_overwrite_secret_ref == null ? [] : [
      {
        name = "credentials-overwrite"
        secret = {
          secretName = var.n8n_credentials_overwrite_secret_ref.name
          items = [
            {
              key  = var.n8n_credentials_overwrite_secret_ref.key
              path = var.n8n_credentials_overwrite_secret_ref.key
            },
          ]
        }
      },
    ],
    var.n8n_extra_ca_pem == null ? [] : [
      {
        name = "ca-bundle"
        secret = {
          secretName = local.n8n_extra_ca_secret_name
          items      = [{ key = "ca.crt", path = "ca.crt" }]
        }
      },
    ],
  )

  n8n_extra_volume_mounts = concat(
    [
      for mount in var.n8n_extra_volume_mounts : merge(
        {
          name      = mount.name
          mountPath = mount.mount_path
          readOnly  = mount.read_only
        },
        mount.sub_path == null ? {} : { subPath = mount.sub_path },
      )
    ],
    var.n8n_credentials_overwrite_secret_ref == null ? [] : [
      {
        name      = "credentials-overwrite"
        mountPath = "/etc/n8n/credentials-overwrite"
        readOnly  = true
      },
    ],
    var.n8n_extra_ca_pem == null ? [] : [
      {
        name      = "ca-bundle"
        mountPath = local.n8n_extra_ca_mount_path
        subPath   = "ca.crt"
        readOnly  = true
      },
    ],
  )

  # CREDENTIALS_OVERWRITE_DATA_FILE is deliberately absent from
  # local.n8n_managed_env_names below: the variable validation on
  # n8n_credentials_overwrite_secret_ref rejects it (and
  # CREDENTIALS_OVERWRITE_DATA) in n8n_extra_env only while the reference is
  # set, so callers who already deliver the file through the escape hatches
  # keep working until they opt into the dedicated input.
  n8n_credentials_overwrite_env = var.n8n_credentials_overwrite_secret_ref == null ? [] : [
    {
      name  = "CREDENTIALS_OVERWRITE_DATA_FILE"
      value = "/etc/n8n/credentials-overwrite/${var.n8n_credentials_overwrite_secret_ref.key}"
    },
  ]

  # DB_POSTGRESDB_SSL_ENABLED is chart-set from database.ssl.enabled as of
  # chart 2.0 (n8n.tf sets that value to true whenever the effective
  # ssl_mode is not "disable"). The n8n-io/n8n-hosting#175 bug this module
  # used to work around with its own env entry — the chart rendering the
  # wrong ConfigMap key, DB_POSTGRESDB_SSL, which n8n never read — is fixed
  # upstream, so no workaround entry is needed here any more.

  # ── Extra CA bundle (n8n_extra_ca_pem) ──
  # Public certificates only, so a plain Kubernetes Secret is fine. Azure
  # Managed Redis chains to a public root, so there is no module CA to merge
  # and the Secret holds the caller's PEM verbatim. NODE_EXTRA_CA_CERTS is
  # deliberately absent from n8n_managed_env_names: the validation on the
  # variable rejects it only while the input is set, so callers already
  # delivering a CA through n8n_extra_env keep working.
  n8n_extra_ca_enabled     = var.n8n_extra_ca_pem != null
  n8n_extra_ca_secret_name = "n8n-ca-bundle-secret"
  n8n_extra_ca_mount_path  = "/etc/n8n-certs/ca-bundle.crt"

  n8n_extra_ca_env = local.n8n_extra_ca_enabled ? [
    { name = "NODE_EXTRA_CA_CERTS", value = local.n8n_extra_ca_mount_path },
  ] : []

  # Forced-rollout pod annotations, merged into the chart's top-level
  # podAnnotations (n8n.tf), which the chart applies to every pod template
  # (main, worker, webhook processor, and worker pools). The bundle is mounted
  # with subPath, which never receives Secret updates, and Node reads the file
  # only at start, so a changed PEM reaches a pod only through a restart. The
  # hash (never the PEM) rolls the pods. Matches terraform-aws-n8n's
  # checksum/extra-ca annotation. checksum/env-secret does the same for
  # kubernetes_secret_v1.n8n_env: its values reach pods through secretKeyRef,
  # which a running pod never re-reads, and the chart's own checksum/config
  # annotation covers only its ConfigMaps, so without it a rotated account
  # key or OTLP header would not roll the pods. Empty by default so an
  # untouched deployment renders byte-identical Helm values.
  n8n_pod_annotations = merge(
    local.n8n_extra_ca_enabled ? {
      "checksum/extra-ca" = sha256(trimspace(var.n8n_extra_ca_pem))
    } : {},
    length(local.n8n_secret_env_names) > 0 ? {
      "checksum/env-secret" = sha256(jsonencode(local.n8n_secret_env_data))
    } : {},
  )

  # ── Credential-bearing environment (kubernetes_secret_v1.n8n_env) ───────────
  # Chart 2.0 writes every literal env map value into a ConfigMap
  # (n8n-io/n8n-hosting charts/n8n/templates/_env.tpl, "Literals go in the
  # ConfigMaps; references go in env"). These four values can carry
  # credentials, so n8n.tf stores them in a module-owned Secret and sends
  # env.shared a secretKeyRef for each. Each name is selected by exactly the
  # condition that used to render its literal. The predicates read sensitive
  # inputs, so each is unwrapped with nonsensitive(): only whether a value is
  # set becomes visible, which the plan already shows through the Secret's
  # count, never the value itself.
  n8n_env_secret_name = "n8n-env-secret"

  n8n_secret_env_names = compact([
    local.n8n_azure_storage_enabled && nonsensitive(var.azure_blob_connection_string != null) ? "N8N_EXTERNAL_STORAGE_AZURE_CONNECTION_STRING" : "",
    local.n8n_azure_storage_enabled && nonsensitive(var.azure_blob_connection_string == null && var.azure_blob_account_key != null) ? "N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_KEY" : "",
    var.n8n_otel_enabled && nonsensitive(var.n8n_otel_exporter_otlp_headers != null) ? "N8N_OTEL_EXPORTER_OTLP_HEADERS" : "",
    var.n8n_log_streaming_managed_by_env && nonsensitive(length(var.n8n_log_streaming_destinations) > 0) ? "N8N_LOG_STREAMING_DESTINATIONS" : "",
  ])

  # Only the selected names are read, so a null candidate never reaches the
  # Secret. Empty when nothing is selected; kubernetes_secret_v1.n8n_env
  # exists either way (n8n.tf).
  n8n_secret_env_data = {
    for name in local.n8n_secret_env_names : name => {
      N8N_EXTERNAL_STORAGE_AZURE_CONNECTION_STRING = local.azure_blob_connection.connection_string
      N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_KEY       = local.azure_blob_connection.account_key
      N8N_OTEL_EXPORTER_OTLP_HEADERS               = var.n8n_otel_exporter_otlp_headers
      N8N_LOG_STREAMING_DESTINATIONS               = jsonencode(local.n8n_log_streaming_destinations)
    }[name]
  }

  # optional = true: Terraform rewrites the Secret before the Helm release, so
  # when an input is cleared, its key is gone before the Deployment drops the
  # reference. A pod that still starts from the previous template (mid-rollout
  # replacement, or a Helm rollback) then runs without that variable instead
  # of failing with CreateContainerConfigError. The Secret itself always
  # exists, and n8n.tf creates it before the release, so on the paths that
  # set a value the key is always present.
  n8n_secret_env_refs = {
    for name in local.n8n_secret_env_names : name => {
      secretKeyRef = {
        name     = local.n8n_env_secret_name
        key      = name
        optional = true
      }
    }
  }

  # The CA bundle reaches n8n through the chart's own database.ssl.ca value
  # (n8n.tf), which the chart renders into its ConfigMap as
  # DB_POSTGRESDB_SSL_CA. n8n passes that string to the TLS socket as PEM
  # content. Keeping the CA inside the Helm release means a failed upgrade's
  # atomic rollback restores the previous CA together with the pods, and the
  # chart's checksum/config annotation rolls the pods when only the CA
  # changes. A Terraform-managed Secret or ConfigMap would do neither: Helm
  # cannot roll it back, and removing it before the Helm upgrade leaves the
  # previous release mounting an object that no longer exists.
  #
  # Delivery is gated on a verifying mode. Any non-empty CA makes n8n build
  # a TLS options object, and with ssl_mode = "disable" the chart omits
  # DB_POSTGRESDB_SSL_REJECT_UNAUTHORIZED, so n8n's default of true would
  # turn on TLS with certificate verification against a server the caller
  # declared plaintext. Under require/allow/prefer the CA is never used for
  # verification. In every non-verifying mode the input is therefore
  # ignored, and check.postgres_ssl_ca_requires_verify_mode warns.
  postgres_ssl_ca_set    = var.postgres_ssl_ca_pem != null
  postgres_ssl_ca_active = local.postgres_ssl_ca_set && contains(["verify-ca", "verify-full"], local.postgres_connection.ssl_mode)

  # trimspace keeps the rendered value stable when the caller's PEM file ends
  # in a newline, so whitespace-only edits do not roll the pods.
  postgres_ssl_ca_values = local.postgres_ssl_ca_active ? { ca = trimspace(var.postgres_ssl_ca_pem) } : {}

  # PostgreSQL connection/health-check runtime tuning (port-aws-040-enhancements
  # section 3): four nullable inputs rendered as one shared list so main,
  # worker, and webhook containers stay in sync and the offline chart-rendering
  # check can assert on this local directly instead of re-deriving the
  # null-filtering logic by hand. Null omits the entry and keeps n8n's pinned
  # application default.
  n8n_postgres_runtime_env = concat(
    var.postgres_connection_timeout_ms == null ? [] : [
      { name = "DB_POSTGRESDB_CONNECTION_TIMEOUT", value = tostring(var.postgres_connection_timeout_ms) },
    ],
    var.postgres_ping_timeout_ms == null ? [] : [
      { name = "DB_PING_TIMEOUT_MS", value = tostring(var.postgres_ping_timeout_ms) },
    ],
    var.postgres_ping_interval_seconds == null ? [] : [
      { name = "DB_PING_INTERVAL_SECONDS", value = tostring(var.postgres_ping_interval_seconds) },
    ],
    var.postgres_ping_max_failures_before_recovery == null ? [] : [
      { name = "DB_PING_MAX_FAILURES_BEFORE_RECOVERY", value = tostring(var.postgres_ping_max_failures_before_recovery) },
    ],
  )

  # Optional application heap ceiling (port-aws-040-enhancements section 6):
  # one shared entry rendered on main, worker, and webhook application
  # containers. Null omits the entry and leaves any caller NODE_OPTIONS in
  # n8n_extra_env (validated as non-conflicting on the variable itself) in
  # place.
  n8n_node_heap_env = var.n8n_node_max_old_space_size_mb == null ? [] : [
    { name = "NODE_OPTIONS", value = "--max-old-space-size=${var.n8n_node_max_old_space_size_mb}" },
  ]

  # Caller-managed task-runner launcher configuration (port-aws-040-enhancements
  # section 7): mirrors the chart's taskRunners.customConfig shape so n8n.tf
  # and plan-time tests share one source. Null keeps customConfig disabled,
  # which leaves the runner image's own default launcher file in place.
  n8n_task_runner_custom_config_values = {
    enabled       = var.n8n_task_runner_custom_config != null
    configMapName = try(var.n8n_task_runner_custom_config.config_map_name, "")
    configMapKey  = try(var.n8n_task_runner_custom_config.config_map_key, "n8n-task-runners.json")
  }

  # Optional pod DNS configuration (port-aws-040-enhancements section 8):
  # strips null attributes/option values before rendering and collapses a
  # null or effectively empty input to {}. The chart applies dnsConfig via
  # Helm's `with`, which treats an empty map as absent, so {} correctly
  # omits the block on all three pod families without a separate ternary.
  # Built as one flat object-for-comprehension (not merge()) over pre-computed
  # per-key locals: combining merge() with this for-expression's dynamically
  # shaped option elements produces a spurious "Inconsistent conditional
  # result types" error from Terraform's type unification, even though every
  # branch evaluates to a well-formed object at runtime.
  n8n_dns_config_options = (
    var.n8n_dns_config == null || var.n8n_dns_config.options == null ? null : [
      for opt in var.n8n_dns_config.options : {
        for k, v in { name = opt.name, value = opt.value } : k => v if v != null
      }
    ]
  )

  n8n_dns_config_values = {
    for k, v in {
      nameservers = try(var.n8n_dns_config.nameservers, null)
      searches    = try(var.n8n_dns_config.searches, null)
      options     = local.n8n_dns_config_options
    } : k => v if v != null
  }

  # Bull worker timing (port-aws-040-enhancements section 4): one inner map
  # with only non-null keys, merged into the chart's redis.worker block in
  # n8n.tf. A shallow merge of separate worker maps would lose values, so
  # this local composes them together up front. n8n_graceful_shutdown_timeout
  # (timeout key) has no per-setting `{{- if }}` guard in the chart, unlike
  # the three QUEUE_WORKER_* settings: templates/configmap.yaml renders
  # N8N_GRACEFUL_SHUTDOWN_TIMEOUT unconditionally, so omitting this key when
  # the variable is null does not disable anything, Helm just falls back to
  # the chart's own values.yaml default (30s) for redis.worker.timeout.
  n8n_queue_worker_settings = merge(
    var.n8n_queue_worker_lock_duration == null ? {} : { lockDuration = var.n8n_queue_worker_lock_duration },
    var.n8n_queue_worker_lock_renew_time == null ? {} : { lockRenewTime = var.n8n_queue_worker_lock_renew_time },
    var.n8n_queue_worker_stalled_interval == null ? {} : { stalledInterval = var.n8n_queue_worker_stalled_interval },
    var.n8n_graceful_shutdown_timeout == null ? {} : { timeout = var.n8n_graceful_shutdown_timeout },
  )

  # The chart's values.yaml default for redis.worker.timeout, in seconds.
  # Verified for charts 1.11.0 (the worker-pools preview base), 1.13.0,
  # 1.14.0, 1.15.0, and 1.16.0.
  # Used only by check.graceful_shutdown_fits_grace_period (n8n.tf) when
  # n8n_graceful_shutdown_timeout is null. tests/scripts/check-n8n-chart.sh
  # renders the pinned chart and fails if its default drifts from this value,
  # so update both together on a chart bump.
  n8n_chart_default_graceful_shutdown_timeout = 30

  # The upstream OCI repository n8n_chart_repository defaults to. Compared
  # against directly (rather than adding a separate "is this a mirror" input)
  # because it is the one literal already in play as the variable's default.
  n8n_default_chart_repository = "oci://ghcr.io/n8n-io/n8n-helm-chart"

  # Every chart fact this module verifies (the default shutdown timeout below,
  # worker-only task runners and KEDA pause support in scaling.tf) was checked
  # against the upstream repository. A mirror can carry a rebuilt or patched
  # chart under the same version number, so each of those decisions falls back
  # to its "cannot verify" branch whenever this is false. Same rule as
  # terraform-aws-n8n and terraform-google-n8n, which compare against the same
  # literal. An exact string match: any other spelling of the upstream URL
  # (e.g. a trailing slash) is treated as a mirror, which is the safe side.
  n8n_chart_is_upstream = var.n8n_chart_repository == local.n8n_default_chart_repository

  # major.minor is compared as numbers on n8n_chart_version_core, the version
  # core with any prerelease suffix stripped, which
  # local.n8n_worker_keda_pause_supported (scaling.tf) compares too.
  n8n_chart_version_core = split(".", split("-", var.n8n_chart_version)[0])

  # True when the chart's own image default is a concrete n8n version at or
  # above every floor this module checks (2.19, 2.29, 2.30, 2.39): an upstream,
  # numbered chart from 1.12.0 (appVersion 1.12.0: 2.39.6, 1.13.0: 2.40.5,
  # 1.14.0: 2.41.4, 1.15.0: 2.42.4, 1.16.0: 2.43.5). Charts before 1.12.0 and
  # the 1.11.0-based worker-pools preview default to the floating stable tag;
  # a prerelease or a custom n8n_chart_repository cannot be verified. Same
  # predicate as terraform-aws-n8n's n8n_image_known_current, plus the
  # prerelease exclusion. Tag-independent on purpose: n8n_image_tag's own
  # validations read it, and a validation reading a local derived from its own
  # variable is a graph cycle.
  n8n_chart_default_image_current = (
    local.n8n_chart_is_upstream &&
    !strcontains(var.n8n_chart_version, "-") && (
      tonumber(local.n8n_chart_version_core[0]) > 1 || (
        tonumber(local.n8n_chart_version_core[0]) == 1 &&
        tonumber(local.n8n_chart_version_core[1]) >= 12
      )
    )
  )

  # check.graceful_shutdown_fits_grace_period (n8n.tf) only has a verified
  # chart default to compare against on the upstream repository; a private
  # mirror's values.yaml default cannot be verified, so the check is skipped
  # whenever n8n_chart_repository points anywhere else.
  n8n_graceful_shutdown_default_applies = (
    var.n8n_graceful_shutdown_timeout == null &&
    local.n8n_chart_is_upstream
  )

  # Docker's image reference grammar for a repository without a tag or digest,
  # shared by n8n_image_repository and n8n_task_runner_image_repository
  # (variables.tf) so the two cannot drift. Optional registry host (DNS labels
  # or a bracketed IPv6 literal) with an optional port, then one or more
  # lowercase path components separated by "/", each using Docker's separators
  # ("_", "__", ".", or one or more "-"). No scheme, whitespace, uppercase
  # path component, or empty component, which rules out a trailing slash, a
  # doubled slash, and a doubled dot. Same grammar as terraform-aws-n8n's
  # local of the same name.
  image_repository_regex = "^(?:(?:[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)*|\\[[0-9A-Fa-f:]+\\])(?::[0-9]+)?/)?[a-z0-9]+(?:(?:__|[._]|-+)[a-z0-9]+)*(?:/[a-z0-9]+(?:(?:__|[._]|-+)[a-z0-9]+)*)*$"

  # Chart 2.0 renders the escape-hatch inputs below into env.shared/env.worker
  # maps (n8n.tf, decision 0012) and fails the render itself if a key there
  # collides with one the chart, or this module through a dedicated values
  # key, already sets. This plan-time guard catches the same collisions
  # earlier, with a clearer Terraform-native error before any Helm template
  # render. Reserve every current module- and chart-owned connection,
  # identity, storage, license, runner, and topology name so the arbitrary
  # environment escape hatch cannot replace them. N8N_HOST and N8N_PROTOCOL
  # are deliberately absent: chart 2.0 never sets either (editor.url and
  # webhook.url cover URL building, and N8N_PORT covers the port), so a
  # caller may set them in n8n_extra_env if some other integration still
  # needs them (see UPGRADING.md's guidance on the chart's own repository).
  n8n_managed_env_names = [
    "EXECUTIONS_MODE",
    # Chart 2.0 computes this from its own chart metadata (n8n-hosting#250);
    # ported from terraform-aws-n8n #206's reserved-names review follow-up.
    "N8N_DEPLOYMENT_ARTIFACT",
    "N8N_COMMUNITY_PACKAGES_PREVENT_LOADING",
    "N8N_COMMUNITY_PACKAGES_REGISTRY",
    "N8N_CONCURRENCY_PRODUCTION_LIMIT",
    "N8N_CUSTOM_EXTENSIONS",
    "N8N_DEFAULT_BINARY_DATA_MODE",
    "N8N_DISABLE_PRODUCTION_MAIN_PROCESS",
    "N8N_EDITOR_BASE_URL",
    "N8N_ENCRYPTION_KEY",
    "N8N_ENFORCE_SETTINGS_FILE_PERMISSIONS",
    "N8N_EXECUTION_DATA_STORAGE_MODE",
    "N8N_GRACEFUL_SHUTDOWN_TIMEOUT",
    "N8N_LICENSE_ACTIVATION_KEY",
    "N8N_LICENSE_DETACH_FLOATING_ON_SHUTDOWN",
    "N8N_LOG_LEVEL",
    "N8N_LOG_OUTPUT",
    "N8N_METRICS",
    "N8N_NATIVE_PYTHON_RUNNER",
    "N8N_PERSONALIZATION_ENABLED",
    "N8N_PORT",
    "N8N_PROXY_HOPS",
    "N8N_REINSTALL_MISSING_PACKAGES",
    "N8N_TEMPLATES_ENABLED",
    "N8N_WEBHOOK_URL",
    "N8N_WEBHOOK_TIMEOUT",
    "OFFLOAD_MANUAL_EXECUTIONS_TO_WORKERS",
    "TZ",
    # Owned by var.n8n_worker_pools. N8N_WORKER_POOLS_ENABLED is emitted only
    # when pools are declared, and N8N_WORKER_POOL_NAME is set per worker group
    # by the chart. Reached through env.shared (all pods), an override here
    # would either turn the feature on with no pool to route to, or put every
    # worker, main and webhook pod into one pool at once, which is not a
    # topology the feature has.
    #
    # This list also gates n8n_worker_extra_env, which reaches workers alone, so
    # a pool name there is not the same mistake. It is still refused: pool
    # membership comes with a queue and a KEDA scaler that n8n_worker_pools
    # builds together, and pinning the chart's own worker deployment to a pool
    # through the escape hatch would leave those workers on a pool queue nothing
    # scales. See worker-pools.tf.
    "N8N_WORKER_POOLS_ENABLED",
    "N8N_WORKER_POOL_NAME",
    # Keep the deprecated name reserved so callers cannot configure both forms.
    # The module itself still sends it to images older than n8n 2.30.0
    # (local.n8n_needs_legacy_webhook_url_env).
    "WEBHOOK_URL",
  ]

  # Env vars n8n has deprecated and logs a warning for on every start, even
  # though it otherwise ignores them. The module never sets these, and the
  # n8n_extra_env/n8n_worker_extra_env/pool extra_env inputs reject them so a
  # caller cannot bring the warning back either.
  n8n_deprecated_env_names = [
    "N8N_AVAILABLE_BINARY_DATA_MODES",
  ]

  n8n_managed_env_prefixes = [
    "AWS_",
    "AZURE_",
    "DB_",
    "EXECUTIONS_",
    "N8N_EXTERNAL_STORAGE_",
    "N8N_LICENSE_",
    "N8N_LOG_STREAMING_",
    "N8N_MULTI_MAIN_",
    "N8N_OTEL_",
    "N8N_RUNNERS_",
    "QUEUE_",
  ]

  # The two Bull list keys workers hold jobs in. KEDA's worker ScaledObject
  # (n8n.tf) and the optional Redis exporter's REDIS_EXPORTER_CHECK_SINGLE_KEYS
  # (observability.tf) both read this one list, so a future prefix or key
  # change moves both call sites together and the exporter's observed queue
  # keys stay identical to KEDA's by construction (design.md decision 6).
  n8n_bull_queue_keys = ["bull:jobs:wait", "bull:jobs:active"]

  # Authentication remains optional for external Redis. Managed Redis always
  # has an access key. These booleans declassify only whether a credential is
  # present, never the credential itself, so Helm and KEDA can omit dead secret
  # references without exposing the value. A password also counts as present
  # when it is sourced from a caller-managed Secret reference (section 5) —
  # Terraform does not know the value in that case, but Redis still requires
  # AUTH, so the TriggerAuthentication and Helm redis.passwordSecret block
  # below must still render.
  redis_password_present       = var.create_redis ? true : nonsensitive(var.redis_external_password != null || var.redis_password_secret_ref != null)
  redis_username_present       = var.create_redis ? false : var.redis_external_username != null
  redis_authentication_enabled = local.redis_password_present ? true : local.redis_username_present

  # KEDA resolves TriggerAuthentication in the ScaledObject's namespace. The
  # manifest contains secret references only. Redis credentials remain in the
  # Kubernetes Secret and are never embedded in this CR. The password entry
  # points at whichever Secret currently backs it — the module-managed one or
  # a caller-managed reference (local.redis_password_secret_name/_key,
  # redis.tf) — while the username entry always uses the module-managed
  # Secret because kubernetes_secret.n8n_redis (n8n.tf) exists whenever a
  # username is present, regardless of the password source.
  keda_trigger_authentication_yaml = yamlencode({
    apiVersion = "keda.sh/v1alpha1"
    kind       = "TriggerAuthentication"
    metadata = {
      name      = local.n8n_redis_keda_auth_name
      namespace = local.n8n_namespace
    }
    spec = {
      secretTargetRef = concat(
        local.redis_username_present ? [{
          parameter = "username"
          name      = local.n8n_redis_secret_name
          key       = "username"
        }] : [],
        local.redis_password_present ? [{
          parameter = "password"
          name      = local.redis_password_secret_name
          key       = local.redis_password_secret_key
        }] : [],
      )
    }
  })

  # Storage mode selection stays separate from connection configuration. Azure
  # credentials remain rendered while Azure is an active binary or execution
  # backend, or while azure_blob_retain_read_access keeps historical Azure
  # objects readable. N8N_AVAILABLE_BINARY_DATA_MODES is not rendered: n8n 2.x
  # never reads it (no @Env on BinaryDataConfig.availableModes); see
  # local.n8n_deprecated_env_names.
  n8n_azure_storage_enabled = (
    var.n8n_binary_data_storage_mode == "azure" ||
    var.n8n_execution_data_storage_mode == "azure" ||
    var.azure_blob_retain_read_access
  )

  # One canonical Azure Blob connection object for all-pod environment wiring.
  # With no compatibility credential supplied, auth_auto_detect is true and n8n
  # uses DefaultAzureCredential through the federated workload identity. The
  # endpoint override is passed through verbatim; accepting a sovereign Blob
  # endpoint does not certify the full module for that cloud.
  azure_blob_connection = {
    account_name      = local.effective_blob_storage_account_name
    container_name    = local.effective_blob_container_name
    endpoint          = var.azure_blob_endpoint == null ? local.effective_blob_endpoint : var.azure_blob_endpoint
    auth_auto_detect  = var.azure_blob_connection_string == null && var.azure_blob_account_key == null
    connection_string = var.azure_blob_connection_string
    account_key       = var.azure_blob_account_key
  }

  # Managed public-cloud storage can rely on the Azure SDK's account-derived
  # default endpoint. Customer-managed storage must render its required
  # existing endpoint, while an explicit override renders on either path.
  azure_blob_endpoint_env = var.create_blob_storage && var.azure_blob_endpoint == null ? [] : [{
    name  = "N8N_EXTERNAL_STORAGE_AZURE_ENDPOINT"
    value = local.azure_blob_connection.endpoint
  }]

  # Remove absent optional destination fields before JSON encoding. n8n expects
  # the documented flat webhook, syslog, and Sentry objects, not explicit nulls.
  n8n_log_streaming_destinations = [
    for destination in var.n8n_log_streaming_destinations : {
      for name, value in destination : name => value if value != null
    }
  ]

  # ── Customer-managed infrastructure effective references ─────────────────
  # (add-customer-managed-modularity sections 1–2 and 6) Selects one
  # effective value per potentially customer-managed layer so downstream
  # resources and outputs can read a single contract regardless of which
  # side of each create_* switch is active. The "true" branch of each pair
  # indexes into the corresponding `count`-gated managed resource. The
  # "false" branch values come only from validated existing-resource inputs
  # or, for AKS, the read-only `data.azurerm_kubernetes_cluster.existing`
  # lookup (aks.tf) — the module never inspects a customer-managed Azure
  # resource beyond that one documented exception (design.md decision 2).
  effective_aks_cluster_id   = var.create_aks ? azurerm_kubernetes_cluster.n8n[0].id : data.azurerm_kubernetes_cluster.existing[0].id
  effective_aks_cluster_name = var.create_aks ? azurerm_kubernetes_cluster.n8n[0].name : var.existing_aks_cluster_name

  # No root resource or output currently needs the effective AKS resource
  # group name (every module-owned resource that needs a resource group uses
  # var.resource_group_name directly, since UAMIs and role assignments live
  # in the module's own resource group regardless of which AKS resource group
  # is in scope). Kept on the contract, and asserted by
  # tests/defaults.tftest.hcl's `existing_aks_plan_creates_no_managed_resources`
  # run, so a future consumer (e.g. an AKS-resource-group-scoped diagnostic)
  # can read it without re-deriving the create_aks ternary.
  # tflint-ignore: terraform_unused_declarations
  effective_aks_resource_group_name = var.create_aks ? var.resource_group_name : var.existing_aks_resource_group_name

  effective_aks_oidc_issuer_url = var.create_aks ? azurerm_kubernetes_cluster.n8n[0].oidc_issuer_url : data.azurerm_kubernetes_cluster.existing[0].oidc_issuer_url
  effective_aks_kube_config     = var.create_aks ? azurerm_kubernetes_cluster.n8n[0].kube_config : data.azurerm_kubernetes_cluster.existing[0].kube_config

  effective_blob_storage_account_name = var.create_blob_storage ? azurerm_storage_account.n8n[0].name : var.existing_blob_storage_account_name
  effective_blob_container_name       = var.create_blob_storage ? azurerm_storage_container.n8n[0].name : var.existing_blob_container_name
  effective_blob_container_id         = var.create_blob_storage ? azurerm_storage_container.n8n[0].id : var.existing_blob_container_id
  effective_blob_endpoint             = var.create_blob_storage ? azurerm_storage_account.n8n[0].primary_blob_endpoint : var.existing_blob_endpoint

  # Declassify only whether a caller-managed Secret reference replaces a
  # module-generated or literal credential source — never the credential
  # value itself. Section 5 gates the corresponding generated/Kubernetes
  # Secret resources and renders the chart and KEDA TriggerAuthentication
  # from these selections without reading any caller-managed Secret value
  # into Terraform.
  n8n_license_key_uses_secret_ref    = var.n8n_license_key_secret_ref != null
  n8n_license_uses_cert              = var.n8n_license_cert_secret_ref != null
  n8n_encryption_key_uses_secret_ref = var.n8n_encryption_key_secret_ref != null
  postgres_password_uses_secret_ref  = var.postgres_password_secret_ref != null
  redis_password_uses_secret_ref     = var.redis_password_secret_ref != null

  # Effective Secret name and key each credential-consuming resource renders
  # into the chart or the KEDA TriggerAuthentication — the module-managed
  # Secret's coordinates (name always known statically; the resource itself
  # is `count`-gated to zero on the caller-managed branch, so `try()` reads
  # around the absent instance) or the caller-supplied reference's coordinates
  # verbatim. None of these ever read a caller-managed Secret's value. Unused
  # (both null) when n8n_license_uses_cert is true — the cert path never
  # renders license.existingSecret.
  # In infrastructure-only mode (create_kubernetes_resources = false) with no
  # reference set, the module creates no Secret, so this falls back to the
  # fixed name the default path always uses — the operator creates it
  # themselves (docs/infrastructure-only.md).
  n8n_license_secret_name = local.n8n_license_key_uses_secret_ref ? var.n8n_license_key_secret_ref.name : (var.create_kubernetes_resources ? try(kubernetes_secret.n8n_license[0].metadata[0].name, null) : local.n8n_license_secret_default_name)
  n8n_license_secret_key  = local.n8n_license_key_uses_secret_ref ? var.n8n_license_key_secret_ref.key : "license-key"

  # Offline license activation (N8N_LICENSE_CERT, issue #24): rendered through
  # env.shared (n8n.tf) rather than the chart's license.existingSecret block.
  # The chart's license helper only ever maps license.existingSecret to
  # N8N_LICENSE_ACTIVATION_KEY — it has no cert equivalent — but chart 2.0
  # accepts a {secretKeyRef} reference as an env.shared value and renders it
  # into each container's explicit env list (the same mechanism it uses for
  # N8N_LICENSE_ACTIVATION_KEY), never the ConfigMap. Ported from
  # terraform-aws-n8n #206 (merged from its main during that chart-2.0 PR).
  n8n_license_cert_env = local.n8n_license_uses_cert ? {
    N8N_LICENSE_CERT = {
      secretKeyRef = {
        name = var.n8n_license_cert_secret_ref.name
        key  = var.n8n_license_cert_secret_ref.key
      }
    }
  } : {}

  n8n_encryption_secret_name = local.n8n_encryption_key_uses_secret_ref ? var.n8n_encryption_key_secret_ref.name : (var.create_kubernetes_resources ? try(kubernetes_secret.n8n_encryption_key[0].metadata[0].name, null) : local.n8n_encryption_secret_default_name)

  postgres_password_secret_name = local.postgres_password_uses_secret_ref ? var.postgres_password_secret_ref.name : (var.create_kubernetes_resources ? try(kubernetes_secret.n8n_db[0].metadata[0].name, null) : local.n8n_db_secret_name)
  postgres_password_secret_key  = local.postgres_password_uses_secret_ref ? var.postgres_password_secret_ref.key : "password"

  redis_password_secret_name = local.redis_password_uses_secret_ref ? var.redis_password_secret_ref.name : (var.create_kubernetes_resources ? try(kubernetes_secret.n8n_redis[0].metadata[0].name, null) : local.n8n_redis_secret_name)
  redis_password_secret_key  = local.redis_password_uses_secret_ref ? var.redis_password_secret_ref.key : "password"

  # Credential-bearing environment reaching n8n through a caller-owned Secret
  # instead of the module-owned n8n-env-secret (local.n8n_secret_env_refs
  # above). Non-optional, unlike that map: Terraform never clears a key here
  # before the Helm release (there is no module-owned Secret to rewrite), so
  # there is no partial-rollout reason to tolerate a missing key — an
  # operator typo should fail loudly instead of starting a pod without the
  # variable. Accepted and rendered in both modes; design.md decision 5.
  n8n_caller_secret_env_refs = merge(
    (var.n8n_otel_enabled && var.n8n_otel_exporter_otlp_headers_secret_ref != null) ? {
      N8N_OTEL_EXPORTER_OTLP_HEADERS = {
        secretKeyRef = {
          name = var.n8n_otel_exporter_otlp_headers_secret_ref.name
          key  = var.n8n_otel_exporter_otlp_headers_secret_ref.key
        }
      }
    } : {},
    (var.n8n_log_streaming_managed_by_env && var.n8n_log_streaming_destinations_secret_ref != null) ? {
      N8N_LOG_STREAMING_DESTINATIONS = {
        secretKeyRef = {
          name = var.n8n_log_streaming_destinations_secret_ref.name
          key  = var.n8n_log_streaming_destinations_secret_ref.key
        }
      }
    } : {},
  )
}

# ── Ignored-input diagnostics ────────────────────────────────────────────────
# Non-failing warnings for existing-resource references or attestations
# supplied while the corresponding layer remains module-managed. Hard
# failures for incomplete customer-managed contracts live on the
# existing_* variables themselves in variables.tf.
check "existing_aks_reference_ignored_when_module_managed" {
  assert {
    condition = var.create_aks ? (
      var.existing_aks_cluster_name == null &&
      var.existing_aks_resource_group_name == null &&
      !var.existing_aks_cluster_prerequisites_confirmed
    ) : true
    error_message = "existing_aks_cluster_name, existing_aks_resource_group_name, or existing_aks_cluster_prerequisites_confirmed is set while create_aks is true, so the module creates and uses its own AKS cluster and these references are ignored. Set create_aks = false to target the existing cluster, or clear the inert references."
  }
}

check "existing_blob_reference_ignored_when_module_managed" {
  assert {
    condition = var.create_blob_storage ? (
      var.existing_blob_storage_account_name == null &&
      var.existing_blob_container_name == null &&
      var.existing_blob_container_id == null &&
      var.existing_blob_endpoint == null &&
      !var.existing_blob_prerequisites_confirmed
    ) : true
    error_message = "An existing_blob_* reference or existing_blob_prerequisites_confirmed is set while create_blob_storage is true, so the module creates and uses its own Blob storage account and container and these references are ignored. Set create_blob_storage = false to target the existing container, or clear the inert references."
  }
}

check "existing_keda_prerequisites_ignored_when_module_managed" {
  assert {
    condition = (var.install_keda || !var.create_kubernetes_resources) ? !var.existing_keda_prerequisites_confirmed : true
    error_message = var.create_kubernetes_resources ? (
      "existing_keda_prerequisites_confirmed is set while install_keda is true, so the module installs and manages KEDA itself and the attestation is ignored. Set install_keda = false to use the existing installation, or clear the inert attestation."
      ) : (
      "existing_keda_prerequisites_confirmed is set while create_kubernetes_resources is false, so the module installs no KEDA and creates no TriggerAuthentication, and the attestation is ignored. The cluster operator owns KEDA in this mode; clear the inert attestation."
    )
  }
}
