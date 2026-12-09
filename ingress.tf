# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

# ── Application Gateway ingress ─────────────────────────────────────────────
# The managed path creates one public or private-only Application Gateway,
# enables the AKS AGIC addon, and installs a host-aware Kubernetes Ingress.
# Setting create_ingress = false omits every resource in this file while the
# n8n namespace, Services, service port, and webhook-prefix outputs remain
# available for caller-owned routing.

# ── Application Gateway identities and frontend ─────────────────────────────

resource "azurerm_user_assigned_identity" "appgw_tls_cert" {
  count = var.create_ingress ? 1 : 0

  name                = "${var.friendly_name_prefix}-appgw-tls"
  resource_group_name = var.resource_group_name
  location            = var.location

  tags = merge(local.common_tags, { Name = "${var.friendly_name_prefix}-appgw-tls" })
}

resource "azurerm_public_ip" "appgw" {
  count = var.create_ingress && var.appgw_frontend_mode == "public" ? 1 : 0

  name                = local.appgw_pip_name
  resource_group_name = var.resource_group_name
  location            = var.location
  allocation_method   = "Static"
  sku                 = "Standard"
  domain_name_label   = "${var.friendly_name_prefix}-n8n"

  tags = merge(local.common_tags, { Name = local.appgw_pip_name })
}

# ── Application Gateway subnet NSG ──────────────────────────────────────────
# Source restrictions apply to the whole gateway, including production
# webhook routes. Azure control-plane traffic and load-balancer health probes
# must remain allowed ahead of the explicit deny rule or the gateway becomes
# unhealthy. Application Gateway v2 uses GatewayManager ports 65200-65535.
resource "azurerm_network_security_group" "appgw" {
  count = var.create_ingress ? 1 : 0

  name                = local.appgw_nsg_name
  resource_group_name = var.resource_group_name
  location            = var.location

  security_rule {
    name                       = "AllowGatewayManager"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "65200-65535"
    source_address_prefix      = "GatewayManager"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "AllowAzureLoadBalancer"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "AzureLoadBalancer"
    destination_address_prefix = "*"
  }

  security_rule {
    name                    = "AllowN8nFrontend"
    priority                = 120
    direction               = "Inbound"
    access                  = "Allow"
    protocol                = "Tcp"
    source_port_range       = "*"
    destination_port_ranges = ["80", "443"]
    source_address_prefix = length(var.appgw_allowed_inbound_cidrs) == 0 ? (
      var.appgw_frontend_mode == "internal" ? "VirtualNetwork" : "Internet"
    ) : null
    source_address_prefixes    = length(var.appgw_allowed_inbound_cidrs) > 0 ? var.appgw_allowed_inbound_cidrs : null
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "DenyOtherInbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }

  tags = merge(local.common_tags, { Name = local.appgw_nsg_name })
}

resource "azurerm_subnet_network_security_group_association" "appgw" {
  count = var.create_ingress ? 1 : 0

  subnet_id                 = var.appgw_subnet_id
  network_security_group_id = azurerm_network_security_group.appgw[0].id
}

# ── Web application firewall ─────────────────────────────────────────────────
# Azure retired inline WAF configuration. Create a dedicated OWASP 3.2 policy
# for WAF_v2 unless the caller supplies an existing policy ID. Standard_v2 has
# no WAF policy attachment.
resource "azurerm_web_application_firewall_policy" "appgw" {
  count = var.create_ingress && var.appgw_sku_name == "WAF_v2" && var.appgw_waf_policy_id == null ? 1 : 0

  name                = "${local.app_gateway_name}-waf-policy"
  resource_group_name = var.resource_group_name
  location            = var.location

  policy_settings {
    enabled            = true
    mode               = var.appgw_waf_mode
    request_body_check = true
    # Pinned to what every azurerm 4.x create sent when the argument was
    # unset. The azurerm 5.0 upgrade guide documents a `true` default that
    # 5.x does not implement yet; pinning keeps a later provider release from
    # starting to enforce the upload limit below on existing gateways.
    file_upload_enforcement     = false
    file_upload_limit_in_mb     = 100
    max_request_body_size_in_kb = 128
  }

  managed_rules {
    managed_rule_set {
      type    = "OWASP"
      version = "3.2"
    }
  }

  tags = merge(local.common_tags, { Name = "${local.app_gateway_name}-waf-policy" })
}

# ── Application Gateway ─────────────────────────────────────────────────────

# Checkov cannot resolve a variable-backed predefined policy name. The input
# validation permits only the 2022 TLS 1.2-or-later policies and defaults to
# the stricter AppGwSslPolicy20220101S variant.
resource "azurerm_application_gateway" "n8n" {
  # checkov:skip=CKV_AZURE_218:Policy is constrained by appgw_ssl_policy validation to Azure's TLS 1.2-or-later 2022 policy family.
  count = var.create_ingress ? 1 : 0

  name                = local.app_gateway_name
  resource_group_name = var.resource_group_name
  location            = var.location
  # Application Gateway HTTP/2 intermittently resets the editor's large
  # initial asset burst, leaving the UI blank on otherwise healthy backends.
  http2_enabled = false

  sku {
    name     = var.appgw_sku_name
    tier     = var.appgw_sku_name
    capacity = var.appgw_autoscaling_enabled ? null : var.appgw_capacity
  }

  dynamic "autoscale_configuration" {
    for_each = var.appgw_autoscaling_enabled ? [1] : []

    content {
      min_capacity = var.appgw_autoscale_min_capacity
      max_capacity = var.appgw_autoscale_max_capacity
    }
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.appgw_tls_cert[0].id]
  }

  gateway_ip_configuration {
    name      = "appgw-ip-config"
    subnet_id = var.appgw_subnet_id
  }

  # Start from an HTTPS-only placeholder listener. AGIC adds the port 80
  # redirect after it reconciles the Ingress, and that controller-owned
  # frontend-port/listener drift is intentionally ignored below.
  frontend_port {
    name = "https"
    port = 443
  }

  dynamic "frontend_ip_configuration" {
    for_each = var.appgw_frontend_mode == "public" ? [1] : []

    content {
      name                 = local.appgw_frontend_ip_configuration_name
      public_ip_address_id = azurerm_public_ip.appgw[0].id
    }
  }

  dynamic "frontend_ip_configuration" {
    for_each = var.appgw_frontend_mode == "internal" ? [1] : []

    content {
      name                          = local.appgw_frontend_ip_configuration_name
      subnet_id                     = var.appgw_subnet_id
      private_ip_address_allocation = "Static"
      private_ip_address            = var.appgw_private_ip_address
    }
  }

  backend_address_pool {
    name = "default-backend-pool"
  }

  backend_http_settings {
    name                  = "default-backend-settings"
    cookie_based_affinity = "Disabled"
    port                  = 80
    protocol              = "Http"
    request_timeout       = 30
  }

  http_listener {
    name                           = "default-listener"
    frontend_ip_configuration_name = local.appgw_frontend_ip_configuration_name
    frontend_port_name             = "https"
    protocol                       = "Https"
    ssl_certificate_name           = "appgw-ssl-cert"
  }

  request_routing_rule {
    name                       = "default-rule"
    priority                   = 100
    rule_type                  = "Basic"
    http_listener_name         = "default-listener"
    backend_address_pool_name  = "default-backend-pool"
    backend_http_settings_name = "default-backend-settings"
  }

  ssl_certificate {
    name                = "appgw-ssl-cert"
    key_vault_secret_id = var.app_gateway_tls_cert_secret_id
  }

  ssl_policy {
    policy_type = "Predefined"
    policy_name = var.appgw_ssl_policy
  }

  firewall_policy_id = var.appgw_sku_name == "WAF_v2" ? (
    var.appgw_waf_policy_id != null ? var.appgw_waf_policy_id : azurerm_web_application_firewall_policy.appgw[0].id
  ) : null

  tags = merge(local.common_tags, { Name = local.app_gateway_name })

  # Bound the provider's delete wait. The azurerm default is 90 minutes per
  # operation, and a gateway that landed in provisioningState Failed (for
  # example after a partially failed first apply) made `terraform destroy`
  # poll for over an hour after Azure had already marked the delete failed.
  # Create and update keep the provider default, so a slow but successful
  # operation is not turned into a failure. The provider stores timeouts in
  # state only on a create or a real update: a gateway that existed before
  # this value was added keeps the 90-minute delete default until then.
  timeouts {
    delete = "20m"
  }

  # AGIC owns the listener, pool, probe, and path-map blocks it renders from
  # the Ingress. ssl_certificate is deliberately not ignored: AGIC references
  # the module-owned `appgw-ssl-cert` by name and never rewrites it, and
  # ignoring it would silently drop every rotation of
  # var.app_gateway_tls_cert_secret_id on an existing gateway.
  lifecycle {
    ignore_changes = [
      backend_address_pool,
      backend_http_settings,
      frontend_port,
      http_listener,
      probe,
      redirect_configuration,
      request_routing_rule,
      rewrite_rule_set,
      url_path_map,
      tags["ingress-for-aks-cluster-id"],
      tags["managed-by-k8s-ingress"],
    ]
  }

  depends_on = [
    azurerm_subnet_network_security_group_association.appgw,
    time_sleep.appgw_kv_secrets_user_rbac_propagation,
  ]
}

# ── AGIC runtime permissions ─────────────────────────────────────────────────
# The AKS addon creates its own identity. Grant that identity the minimum
# scopes needed to reconcile this gateway and attach its TLS-reader UAMI.
resource "azurerm_role_assignment" "agic_addon_appgw_contributor" {
  count = var.create_ingress ? 1 : 0

  scope                = azurerm_application_gateway.n8n[0].id
  role_definition_name = "Contributor"
  principal_id         = azurerm_kubernetes_cluster.n8n[0].ingress_application_gateway[0].ingress_application_gateway_identity[0].object_id
}

resource "azurerm_role_assignment" "agic_addon_appgw_tls_uami_operator" {
  count = var.create_ingress ? 1 : 0

  scope                = azurerm_user_assigned_identity.appgw_tls_cert[0].id
  role_definition_name = "Managed Identity Operator"
  principal_id         = azurerm_kubernetes_cluster.n8n[0].ingress_application_gateway[0].ingress_application_gateway_identity[0].object_id
}

resource "azurerm_role_assignment" "agic_addon_appgw_subnet_network_contributor" {
  count = var.create_ingress ? 1 : 0

  scope                = var.appgw_subnet_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_kubernetes_cluster.n8n[0].ingress_application_gateway[0].ingress_application_gateway_identity[0].object_id
}

# ── Client IP without the source port ────────────────────────────────────────
# Application Gateway v2 writes X-Forwarded-For as IP:port, so with
# N8N_PROXY_HOPS=1 Express reports req.ip as "203.0.113.7:51234". n8n's
# express-rate-limit then rejects the key (ERR_ERL_INVALID_IP_ADDRESS) and
# the per-IP limiter never groups one client's requests. The
# {var_add_x_forwarded_for_proxy} server variable is the incoming
# X-Forwarded-For with the client IP, minus its port, appended, so entries an
# upstream proxy such as Azure Front Door added survive and n8n_proxy_hops = 2
# still resolves the right client. {var_client_ip} would drop them.
#
# The gateway ignores rewrite_rule_set changes because AGIC owns it, so the
# rule set is an AzureApplicationGatewayRewrite custom resource that AGIC
# reconciles onto the gateway and attaches through the Ingress annotation in
# local.appgw_ingress_default_annotations. kubectl_manifest defers schema
# resolution to apply time, like the KEDA TriggerAuthentication. It depends on
# time_sleep.aks_api_warmup directly, not only through kubernetes_namespace.n8n,
# so a caller-owned namespace (create_namespace = false) gets the same API
# readiness gate. create_ingress requires create_aks, so the gate always exists
# here.
locals {
  # Extracted so n8n_appgw_rewrite_manifest (outputs.tf) can expose the same
  # string the operator applies themselves in infrastructure-only mode
  # (create_kubernetes_resources = false), where this resource has no
  # instance.
  appgw_rewrite_xff_yaml = yamlencode({
    apiVersion = "appgw.ingress.azure.io/v1beta1"
    kind       = "AzureApplicationGatewayRewrite"
    metadata = {
      name      = local.appgw_rewrite_xff_name
      namespace = local.n8n_namespace
    }
    spec = {
      rewriteRules = [{
        name         = "strip-xff-port"
        ruleSequence = 100
        actions = {
          requestHeaderConfigurations = [{
            actionType  = "set"
            headerName  = "X-Forwarded-For"
            headerValue = "{var_add_x_forwarded_for_proxy}"
          }]
        }
      }]
    }
  })
}

resource "kubectl_manifest" "appgw_rewrite_xff" {
  count = var.create_kubernetes_resources && var.create_ingress ? 1 : 0

  yaml_body = local.appgw_rewrite_xff_yaml

  depends_on = [
    kubernetes_namespace.n8n,
    time_sleep.aks_api_warmup,
  ]
}

# ── AGIC-managed Kubernetes Ingress ──────────────────────────────────────────
# For every host, the three editor test-mode prefixes are declared first and
# target the main Service, then all seven production webhook paths target
# the webhook processors, then the catch-all targets main. AGIC renders
# Prefix rules as string-prefix patterns (`/webhook*` also matches
# `/webhook-test`), and Application Gateway evaluates them in declared order,
# so this ordering is what keeps test webhooks on mains and production
# webhooks off them.
resource "kubernetes_ingress_v1" "n8n" {
  count = var.create_kubernetes_resources && var.create_ingress ? 1 : 0

  metadata {
    name        = "n8n-ingress"
    namespace   = local.n8n_namespace
    annotations = local.appgw_ingress_annotations
  }

  spec {
    ingress_class_name = "azure-application-gateway"

    dynamic "rule" {
      for_each = local.n8n_ingress_domains

      content {
        host = rule.value

        http {
          dynamic "path" {
            for_each = local.n8n_test_webhook_path_prefixes

            content {
              path      = path.value
              path_type = "Prefix"

              backend {
                service {
                  name = "${helm_release.n8n[0].name}-main"
                  port {
                    number = local.n8n_service_port
                  }
                }
              }
            }
          }

          dynamic "path" {
            for_each = local.n8n_webhook_path_prefixes

            content {
              path      = path.value
              path_type = "Prefix"

              backend {
                service {
                  name = "${helm_release.n8n[0].name}-webhook-processor"
                  port {
                    number = local.n8n_service_port
                  }
                }
              }
            }
          }

          path {
            path      = "/"
            path_type = "Prefix"

            backend {
              service {
                name = "${helm_release.n8n[0].name}-main"
                port {
                  number = local.n8n_service_port
                }
              }
            }
          }
        }
      }
    }
  }

  timeouts {
    create = "10m"
    delete = "10m"
  }

  depends_on = [
    kubernetes_namespace.n8n,
    azurerm_role_assignment.agic_addon_appgw_contributor,
    azurerm_role_assignment.agic_addon_appgw_tls_uami_operator,
    azurerm_role_assignment.agic_addon_appgw_subnet_network_contributor,
    azurerm_role_assignment.agic_addon_rg_reader,
    time_sleep.n8n_helm_settle,
    kubectl_manifest.appgw_rewrite_xff,
  ]
}

# ── Ingress diagnostics ──────────────────────────────────────────────────────

check "ingress_tuning_requires_module_managed_ingress" {
  assert {
    condition = var.create_ingress ? true : (
      var.appgw_frontend_mode == "public" &&
      var.appgw_sku_name == "WAF_v2" &&
      var.appgw_capacity == 2 &&
      !var.appgw_autoscaling_enabled &&
      var.appgw_autoscale_min_capacity == 2 &&
      var.appgw_autoscale_max_capacity == 10 &&
      var.appgw_ssl_policy == "AppGwSslPolicy20220101S" &&
      var.appgw_waf_mode == "Detection" &&
      var.appgw_waf_policy_id == null &&
      length(var.appgw_allowed_inbound_cidrs) == 0 &&
      length(var.ingress_annotations) == 0
    )
    error_message = "Application Gateway mode, SKU, capacity, autoscaling, TLS, WAF, source restrictions, or ingress annotations are customized while create_ingress is false, so those values are inert. Configure equivalent controls on the caller-owned gateways or restore the defaults."
  }
}

check "appgw_private_ip_requires_internal_frontend" {
  assert {
    condition     = var.appgw_private_ip_address == null || (var.create_ingress && var.appgw_frontend_mode == "internal")
    error_message = "appgw_private_ip_address is set, but the module-managed Application Gateway has no private frontend (appgw_frontend_mode is public or create_ingress is false), so the address is ignored."
  }
}

# With create_kubernetes_resources = false the Application Gateway still
# exists, so the gateway checks above still apply, but the module creates no
# Kubernetes Ingress for ingress_annotations to land on. Only the annotation
# checks are gated on that switch. create_ingress = false is already covered
# by ingress_tuning_requires_module_managed_ingress, so this check only fires
# on the infrastructure-only path to avoid a second warning there.
check "ingress_annotations_require_module_managed_ingress" {
  assert {
    condition     = (var.create_ingress && !var.create_kubernetes_resources) ? length(var.ingress_annotations) == 0 : true
    error_message = "ingress_annotations is set while create_kubernetes_resources is false, so the module creates no Kubernetes Ingress and the annotations are inert. Put them on your own Ingress instead (docs/infrastructure-only.md), or clear the input."
  }
}

check "ingress_annotations_override_module_controls" {
  assert {
    condition = (var.create_ingress && var.create_kubernetes_resources) ? length(setintersection(
      toset(keys(var.ingress_annotations)),
      local.appgw_ingress_control_annotation_names,
    )) == 0 : true
    error_message = "ingress_annotations overrides one or more module-owned AGIC annotations for TLS, frontend selection, backend protocol, timeout, draining, affinity, or the X-Forwarded-For rewrite. Caller annotations are merged last and win; confirm the override preserves the intended dedicated ingress control. A caller rewrite rule set replaces n8n-strip-xff-port, so it must strip the client port from X-Forwarded-For itself."
  }
}
