# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

mock_provider "azurerm" {}
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "kubectl" {}
mock_provider "random" {}
mock_provider "time" {}

override_data {
  target = data.azurerm_client_config.current
  values = {
    tenant_id       = "00000000-0000-0000-0000-000000000000"
    object_id       = "11111111-1111-1111-1111-111111111111"
    subscription_id = "22222222-2222-2222-2222-222222222222"
    client_id       = "33333333-3333-3333-3333-333333333333"
  }
}

override_data {
  target = data.azurerm_resource_group.n8n
  values = {
    id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8nsplit-n8n-rg"
  }
}

variables {
  friendly_name_prefix = "n8nsplit"
  n8n_domain           = "n8n.test.example.com"
  n8n_license_key      = "test-license-key-not-real"
}

run "split_ingress_plan" {
  command = plan

  override_resource {
    target          = module.tls_self_signed_admin.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplita-tls-test.vault.azure.net/secrets/n8nsplita-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = module.tls_self_signed_webhook.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplitw-tls-test.vault.azure.net/secrets/n8nsplitw-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.webhook
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8nsplit-n8n-rg/providers/Microsoft.Network/applicationGateways/n8nsplit-webhook-appgw"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.admin
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8nsplit-n8n-rg/providers/Microsoft.Network/applicationGateways/n8nsplit-admin-appgw"
    }
  }

  # The whole point of this example: module ingress disabled, two gateways
  # with opposite frontend modes, each serving a disjoint slice of traffic.

  assert {
    condition     = module.n8n.aks_cluster_name != null
    error_message = "The root module must still create AKS even though create_ingress is false."
  }

  assert {
    condition     = azurerm_application_gateway.webhook.frontend_ip_configuration[0].name == "webhook-frontend-ip"
    error_message = "The webhook Application Gateway must declare its public frontend."
  }

  assert {
    condition     = azurerm_application_gateway.admin.frontend_ip_configuration[0].name == "admin-frontend-ip"
    error_message = "The admin Application Gateway must declare its private, subnet-bound frontend."
  }

  # Every prefix n8n disables on the main pods must be on the public gateway,
  # and there must be no catch-all rule.
  assert {
    condition = alltrue([
      for prefix in ["/webhook", "/webhook-waiting", "/form", "/form-waiting", "/mcp", "/webhook-waiting-slack", "/webhook-waiting-telegram"] :
      contains([for p in kubernetes_ingress_v1.webhook_public.spec[0].rule[0].http[0].path : p.path], prefix)
    ])
    error_message = "The public Ingress must route every webhook path the module exposes, the Slack and Telegram callback paths included."
  }

  assert {
    condition = alltrue([
      for p in kubernetes_ingress_v1.webhook_public.spec[0].rule[0].http[0].path :
      p.backend[0].service[0].name == "n8n-webhook-processor"
    ])
    error_message = "Every path on the public Ingress must target the webhook processor Service."
  }

  assert {
    condition = !contains(
      [for p in kubernetes_ingress_v1.webhook_public.spec[0].rule[0].http[0].path : p.path],
      "/"
    )
    error_message = "The public Ingress must NOT have a catch-all / rule, which would expose the editor UI."
  }

  # The internal Ingress carries the webhook prefixes too, not just the
  # catch-all, or an in-VNet webhook delivery silently hits the editor SPA.
  assert {
    condition = alltrue([
      for prefix in ["/webhook", "/webhook-waiting", "/form", "/form-waiting", "/mcp", "/webhook-waiting-slack", "/webhook-waiting-telegram"] :
      length([
        for p in kubernetes_ingress_v1.admin_internal.spec[0].rule[0].http[0].path :
        p if p.path == prefix && p.backend[0].service[0].name == "n8n-webhook-processor"
      ]) == 1
    ])
    error_message = "The internal Ingress must route the webhook prefixes to the webhook processor."
  }

  # Test-mode prefixes must precede the production prefixes and target main:
  # Application Gateway evaluates string-prefix rules in declared order.
  assert {
    condition = (
      slice([for p in kubernetes_ingress_v1.admin_internal.spec[0].rule[0].http[0].path : p.path], 0, 3) == ["/webhook-test", "/form-test", "/mcp-test"] &&
      alltrue([for p in slice(kubernetes_ingress_v1.admin_internal.spec[0].rule[0].http[0].path, 0, 3) : p.backend[0].service[0].name == "n8n-main"])
    )
    error_message = "The Ingress must route the three editor test-mode prefixes to the main Service ahead of the production webhook prefixes."
  }

  assert {
    condition = one([
      for p in kubernetes_ingress_v1.admin_internal.spec[0].rule[0].http[0].path :
      p.backend[0].service[0].name if p.path == "/"
    ]) == "n8n-main"
    error_message = "The internal Ingress must send the catch-all to the main Service."
  }

  assert {
    condition     = kubernetes_ingress_v1.admin_internal.spec[0].rule[0].http[0].path[length(kubernetes_ingress_v1.admin_internal.spec[0].rule[0].http[0].path) - 1].path == "/"
    error_message = "The catch-all must be declared after the webhook prefixes."
  }

  # Hostnames are split and each Ingress carries the class annotation that
  # routes it to the matching AGIC install, not the other one.
  assert {
    condition     = kubernetes_ingress_v1.webhook_public.spec[0].rule[0].host == "hooks.n8n.test.example.com"
    error_message = "The public Ingress must answer on the webhook hostname."
  }

  assert {
    condition     = kubernetes_ingress_v1.admin_internal.spec[0].rule[0].host == "n8n.test.example.com"
    error_message = "The internal Ingress must answer on the admin hostname."
  }

  # n8n must advertise webhooks on the public hostname while the editor
  # identity (OAuth2 credential callbacks) stays on the admin hostname.
  assert {
    condition = (
      module.n8n.n8n_webhook_url == "https://hooks.n8n.test.example.com" &&
      module.n8n.n8n_url == "https://n8n.test.example.com"
    )
    error_message = "n8n must advertise N8N_WEBHOOK_URL on the public webhook host while N8N_EDITOR_BASE_URL stays on the admin host."
  }

  assert {
    condition     = kubernetes_ingress_v1.webhook_public.metadata[0].annotations["kubernetes.io/ingress.class"] != kubernetes_ingress_v1.admin_internal.metadata[0].annotations["kubernetes.io/ingress.class"]
    error_message = "The two Ingress objects must carry distinct ingress-class annotations so each AGIC install reconciles only its own gateway."
  }

  assert {
    condition     = kubernetes_ingress_v1.admin_internal.metadata[0].annotations["appgw.ingress.kubernetes.io/cookie-based-affinity"] == "true"
    error_message = "The admin Ingress must set cookie-based affinity like the root module: n8n requires session persistence in front of the default two main pods."
  }

  assert {
    condition     = !contains(keys(kubernetes_ingress_v1.webhook_public.metadata[0].annotations), "appgw.ingress.kubernetes.io/cookie-based-affinity")
    error_message = "The public webhook Ingress must not set session affinity: webhook processors do not need it."
  }

  assert {
    condition = alltrue([
      for ingress in [kubernetes_ingress_v1.webhook_public, kubernetes_ingress_v1.admin_internal] : (
        ingress.metadata[0].annotations["appgw.ingress.kubernetes.io/request-timeout"] == "300" &&
        ingress.metadata[0].annotations["appgw.ingress.kubernetes.io/connection-draining"] == "true" &&
        ingress.metadata[0].annotations["appgw.ingress.kubernetes.io/connection-draining-timeout"] == "30"
      )
    ])
    error_message = "Both Ingress objects must match the root module's 300 s request timeout and 30 s connection draining instead of AGIC's 30 s timeout and no draining."
  }

  # The helm provider 3.x takes `set` as a list of objects, not blocks.
  assert {
    condition = (
      { for s in helm_release.agic_webhook.set : s.name => s.value }["kubernetes.ingressClass"] == kubernetes_ingress_v1.webhook_public.metadata[0].annotations["kubernetes.io/ingress.class"] &&
      { for s in helm_release.agic_admin.set : s.name => s.value }["kubernetes.ingressClass"] == kubernetes_ingress_v1.admin_internal.metadata[0].annotations["kubernetes.io/ingress.class"] &&
      { for s in helm_release.agic_webhook.set : s.name => s.value }["appgw.applicationGatewayID"] == azurerm_application_gateway.webhook.id &&
      { for s in helm_release.agic_admin.set : s.name => s.value }["appgw.applicationGatewayID"] == azurerm_application_gateway.admin.id
    )
    error_message = "Each AGIC release must watch its own ingress class and Application Gateway through its set list."
  }

  # Each AGIC identity is scoped to only its own Application Gateway.
  assert {
    condition     = azurerm_role_assignment.agic_webhook_appgw_contributor.scope == azurerm_application_gateway.webhook.id
    error_message = "The webhook AGIC identity must be Contributor on the webhook gateway only."
  }

  assert {
    condition     = azurerm_role_assignment.agic_admin_appgw_contributor.scope == azurerm_application_gateway.admin.id
    error_message = "The admin AGIC identity must be Contributor on the admin gateway only."
  }

  # WAF attaches to the public gateway only, and only when requested.
  assert {
    condition     = azurerm_application_gateway.webhook.sku[0].name == "WAF_v2"
    error_message = "The webhook gateway must use WAF_v2 when create_webhook_waf_policy is true (the default)."
  }

  assert {
    condition     = azurerm_application_gateway.admin.sku[0].name == "Standard_v2"
    error_message = "The admin gateway must never carry a WAF policy: it is already private."
  }

  assert {
    condition = (
      azurerm_application_gateway.webhook.timeouts.create == null &&
      azurerm_application_gateway.webhook.timeouts.update == null &&
      azurerm_application_gateway.webhook.timeouts.delete == "20m" &&
      azurerm_application_gateway.admin.timeouts.create == null &&
      azurerm_application_gateway.admin.timeouts.update == null &&
      azurerm_application_gateway.admin.timeouts.delete == "20m"
    )
    error_message = "Both gateways must bound delete to 20m and leave create/update at the provider's default, matching the module's own gateway."
  }

  assert {
    condition     = kubernetes_ingress_v1.webhook_public.metadata[0].annotations["appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource"] == yamldecode(kubectl_manifest.appgw_rewrite_xff.yaml_body).metadata.name
    error_message = "Ingress webhook_public must reference the AzureApplicationGatewayRewrite that strips the port from X-Forwarded-For."
  }

  assert {
    condition     = kubernetes_ingress_v1.admin_internal.metadata[0].annotations["appgw.ingress.kubernetes.io/rewrite-rule-set-custom-resource"] == yamldecode(kubectl_manifest.appgw_rewrite_xff.yaml_body).metadata.name
    error_message = "Ingress admin_internal must reference the AzureApplicationGatewayRewrite that strips the port from X-Forwarded-For."
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.appgw_rewrite_xff.yaml_body).kind == "AzureApplicationGatewayRewrite" &&
      yamldecode(kubectl_manifest.appgw_rewrite_xff.yaml_body).spec.rewriteRules[0].actions.requestHeaderConfigurations[0].actionType == "set" &&
      yamldecode(kubectl_manifest.appgw_rewrite_xff.yaml_body).spec.rewriteRules[0].actions.requestHeaderConfigurations[0].headerName == "X-Forwarded-For" &&
      yamldecode(kubectl_manifest.appgw_rewrite_xff.yaml_body).spec.rewriteRules[0].actions.requestHeaderConfigurations[0].headerValue == "{var_add_x_forwarded_for_proxy}"
    )
    error_message = "The rewrite must set X-Forwarded-For to {var_add_x_forwarded_for_proxy} so upstream proxy entries survive and the port is dropped."
  }

  # Private-only Application Gateway v2 needs a delegated subnet, a static
  # frontend address, and (so the VNet-only admin rule cannot be widened by the
  # internet-facing webhook rule) its own subnet and NSG.
  assert {
    condition = alltrue([
      for s in [azurerm_subnet.appgw_webhook, azurerm_subnet.appgw_admin] :
      s.delegation[0].service_delegation[0].name == "Microsoft.Network/applicationGateways"
    ])
    error_message = "Both gateway subnets must be delegated to Microsoft.Network/applicationGateways."
  }

  assert {
    condition     = azurerm_application_gateway.admin.frontend_ip_configuration[0].private_ip_address_allocation == "Static" && azurerm_application_gateway.admin.frontend_ip_configuration[0].private_ip_address == "10.0.12.10"
    error_message = "The private-only admin gateway must use a static private frontend address inside its own subnet."
  }

  assert {
    condition     = length([for r in azurerm_network_security_group.appgw_admin.security_rule : r if r.source_address_prefix == "Internet"]) == 0 && length([for r in azurerm_network_security_group.appgw_webhook.security_rule : r if r.source_address_prefix == "Internet"]) == 1
    error_message = "Only the webhook gateway's NSG may admit the Internet; the admin gateway's NSG must not."
  }

  # A private-only gateway has no route to Key Vault's public endpoint, so both
  # gateway subnets carry the Key Vault service endpoint (without it Azure fails
  # the admin gateway create with a bare InternalServerError).
  assert {
    condition = alltrue([
      for s in [azurerm_subnet.appgw_webhook, azurerm_subnet.appgw_admin] :
      contains(s.service_endpoint[*].service, "Microsoft.KeyVault")
    ])
    error_message = "Both gateway subnets must carry the Microsoft.KeyVault service endpoint."
  }

  # Without these annotations AGIC builds only a port-80 listener and serves
  # webhooks and the editor unencrypted.
  assert {
    condition = alltrue([
      for ingress in [kubernetes_ingress_v1.webhook_public, kubernetes_ingress_v1.admin_internal] :
      ingress.metadata[0].annotations["appgw.ingress.kubernetes.io/ssl-redirect"] == "true" &&
      ingress.metadata[0].annotations["appgw.ingress.kubernetes.io/backend-protocol"] == "http" &&
      ingress.metadata[0].annotations["appgw.ingress.kubernetes.io/appgw-ssl-certificate"] == "appgw-ssl-cert"
    ])
    error_message = "Both Ingresses must terminate TLS on the gateway certificate appgw-ssl-cert and redirect plain HTTP."
  }

  assert {
    condition = (
      kubernetes_ingress_v1.admin_internal.metadata[0].annotations["appgw.ingress.kubernetes.io/use-private-ip"] == "true" &&
      !contains(keys(kubernetes_ingress_v1.webhook_public.metadata[0].annotations), "appgw.ingress.kubernetes.io/use-private-ip")
    )
    error_message = "Only the admin Ingress may set use-private-ip: AGIC ignores an Ingress on a gateway with no public IP unless it does."
  }

  # The ingress-azure chart names its service account <release>-sa-ingress-azure,
  # so each federated subject must follow its own release's name and namespace
  # (a mismatch gives AADSTS700213 in the AGIC pod).
  assert {
    condition = (
      azurerm_federated_identity_credential.agic_webhook.subject == "system:serviceaccount:${helm_release.agic_webhook.namespace}:${helm_release.agic_webhook.name}-sa-ingress-azure" &&
      azurerm_federated_identity_credential.agic_admin.subject == "system:serviceaccount:${helm_release.agic_admin.namespace}:${helm_release.agic_admin.name}-sa-ingress-azure"
    )
    error_message = "Each AGIC federated subject must match the chart's service account for that release: system:serviceaccount:<namespace>:<release>-sa-ingress-azure."
  }

  # Both releases would otherwise try to own the cluster-scoped IngressClass
  # azure-application-gateway, and Helm rejects the second install.
  assert {
    condition = alltrue([
      for release in [helm_release.agic_webhook, helm_release.agic_admin] :
      anytrue([for s in release.set : s.name == "kubernetes.ingressClassResource.enabled" && s.value == "false"])
    ])
    error_message = "Both AGIC releases must set kubernetes.ingressClassResource.enabled=false."
  }

  # AGIC assigns the gateway's TLS identity on every gateway update, which needs
  # Microsoft.ManagedIdentity/userAssignedIdentities/assign/action.
  assert {
    condition = alltrue([
      for ra in [azurerm_role_assignment.agic_webhook_tls_identity_operator, azurerm_role_assignment.agic_admin_tls_identity_operator] :
      ra.role_definition_name == "Managed Identity Operator"
    ])
    error_message = "Each AGIC identity needs Managed Identity Operator on its gateway's TLS identity, or gateway updates fail with LinkedAuthorizationFailed."
  }

  assert {
    condition     = var.partner_id == "f1198e81-0323-4ce9-9753-ed1a8c596b19"
    error_message = "partner_id must default to n8n's Microsoft-issued Customer Usage Attribution GUID."
  }
}

run "waf_policy_omitted_uses_standard_v2" {
  command = plan

  variables {
    create_webhook_waf_policy = false
  }

  override_resource {
    target          = module.tls_self_signed_admin.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplita-tls-test.vault.azure.net/secrets/n8nsplita-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = module.tls_self_signed_webhook.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplitw-tls-test.vault.azure.net/secrets/n8nsplitw-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = azurerm_application_gateway.webhook.sku[0].name == "Standard_v2"
    error_message = "create_webhook_waf_policy = false must drop the webhook gateway to Standard_v2."
  }

  assert {
    condition     = length(azurerm_web_application_firewall_policy.webhook) == 0
    error_message = "create_webhook_waf_policy = false must omit the WAF policy resource."
  }
}

run "webhook_subdomain_flows_through_to_every_consumer" {
  command = plan

  variables {
    webhook_subdomain = "callbacks"
  }

  override_resource {
    target          = module.tls_self_signed_admin.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplita-tls-test.vault.azure.net/secrets/n8nsplita-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = module.tls_self_signed_webhook.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplitw-tls-test.vault.azure.net/secrets/n8nsplitw-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = kubernetes_ingress_v1.webhook_public.spec[0].rule[0].host == "callbacks.n8n.test.example.com"
    error_message = "webhook_subdomain must drive the public Ingress host."
  }

  assert {
    condition     = output.webhook_base_url == "https://callbacks.n8n.test.example.com"
    error_message = "webhook_base_url must track webhook_subdomain."
  }
}

run "split_ingress_single_main_override" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas = 1
  }

  override_resource {
    target          = module.tls_self_signed_admin.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplita-tls-test.vault.azure.net/secrets/n8nsplita-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = module.tls_self_signed_webhook.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplitw-tls-test.vault.azure.net/secrets/n8nsplitw-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = output.main_hpa_min_replicas == 1
    error_message = "Setting main minimum to 1 must pass 1 through to the root module."
  }

  assert {
    condition = (
      module.n8n.n8n_webhook_url == "https://hooks.n8n.test.example.com" &&
      module.n8n.n8n_url == "https://n8n.test.example.com"
    )
    error_message = "Selecting single-main must not change the split editor/webhook URLs."
  }
}

run "admin_cidr_validation_rejects_ipv6" {
  command = plan

  variables {
    admin_allowed_cidr_blocks = ["2001:db8::/32"]
  }

  expect_failures = [var.admin_allowed_cidr_blocks]
}

run "webhook_subdomain_validation_rejects_non_dns_label" {
  command = plan

  variables {
    webhook_subdomain = "not_a_label"
  }

  expect_failures = [var.webhook_subdomain]
}

run "webhook_subdomain_validation_rejects_over_63_characters" {
  command = plan

  variables {
    webhook_subdomain = join("", [for i in range(64) : "a"])
  }

  expect_failures = [var.webhook_subdomain]
}

run "n8n_license_key_rejects_the_example_placeholder" {
  command = plan

  variables {
    n8n_license_key = "REPLACE_ME_WITH_YOUR_N8N_LICENSE_KEY"
  }

  expect_failures = [var.n8n_license_key]
}

run "retention_days_defaults_flow_through_unchanged" {
  command = plan

  override_resource {
    target          = module.tls_self_signed_admin.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplita-tls-test.vault.azure.net/secrets/n8nsplita-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = module.tls_self_signed_webhook.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplitw-tls-test.vault.azure.net/secrets/n8nsplitw-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = output.pg_backup_retention_days == 7
    error_message = "The default pg_backup_retention_days (7) must flow through unchanged to the root module."
  }

  assert {
    condition     = output.blob_delete_retention_days == null
    error_message = "The default blob_delete_retention_days (null) must flow through unchanged to the root module."
  }
}

run "retention_days_override_flows_through" {
  command = plan

  variables {
    pg_backup_retention_days   = 20
    blob_delete_retention_days = 30
  }

  override_resource {
    target          = module.tls_self_signed_admin.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplita-tls-test.vault.azure.net/secrets/n8nsplita-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = module.tls_self_signed_webhook.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplitw-tls-test.vault.azure.net/secrets/n8nsplitw-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = output.pg_backup_retention_days == 20
    error_message = "An explicit pg_backup_retention_days override must flow through to the root module."
  }

  assert {
    condition     = output.blob_delete_retention_days == 30
    error_message = "An explicit blob_delete_retention_days override must flow through to the root module."
  }
}

run "rejects_malformed_partner_id" {
  command = plan

  variables {
    partner_id = "not-a-guid"
  }

  expect_failures = [var.partner_id]
}

# Explicit null on a nullable variable with a non-null default is not
# replaced by the default, so the validation itself must accept null.
run "accepts_partner_id_opt_out" {
  command = plan

  variables {
    partner_id = null
  }

  override_resource {
    target          = module.tls_self_signed_admin.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplita-tls-test.vault.azure.net/secrets/n8nsplita-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = module.tls_self_signed_webhook.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplitw-tls-test.vault.azure.net/secrets/n8nsplitw-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.webhook
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8nsplit-n8n-rg/providers/Microsoft.Network/applicationGateways/n8nsplit-webhook-appgw"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.admin
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8nsplit-n8n-rg/providers/Microsoft.Network/applicationGateways/n8nsplit-admin-appgw"
    }
  }
}

# Uppercase input with the pid- prefix and -partnercenter suffix covers the
# case-insensitive regex and both optional forms in one plan.
run "accepts_partner_id_pid_partnercenter_form" {
  command = plan

  variables {
    partner_id = "PID-F1198E81-0323-4CE9-9753-ED1A8C596B19-partnercenter"
  }

  override_resource {
    target          = module.tls_self_signed_admin.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplita-tls-test.vault.azure.net/secrets/n8nsplita-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = module.tls_self_signed_webhook.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplitw-tls-test.vault.azure.net/secrets/n8nsplitw-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.webhook
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8nsplit-n8n-rg/providers/Microsoft.Network/applicationGateways/n8nsplit-webhook-appgw"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.admin
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8nsplit-n8n-rg/providers/Microsoft.Network/applicationGateways/n8nsplit-admin-appgw"
    }
  }
}

# Checks only this example's own passthrough declarations: an example test
# cannot read module.n8n's inputs. tests/defaults.tftest.hcl in the
# repository root asserts that null inputs render no auto-upgrade channel,
# the provider's "NodeImage" node OS channel, and no maintenance windows.
run "split_ingress_aks_upgrade_inputs_default_to_null" {
  command = plan

  override_resource {
    target          = module.tls_self_signed_admin.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplita-tls-test.vault.azure.net/secrets/n8nsplita-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = module.tls_self_signed_webhook.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplitw-tls-test.vault.azure.net/secrets/n8nsplitw-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.webhook
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8nsplit-n8n-rg/providers/Microsoft.Network/applicationGateways/n8nsplit-webhook-appgw"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.admin
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8nsplit-n8n-rg/providers/Microsoft.Network/applicationGateways/n8nsplit-admin-appgw"
    }
  }

  assert {
    condition = (
      var.aks_automatic_upgrade_channel == null &&
      var.aks_node_os_upgrade_channel == null &&
      var.aks_maintenance_window_auto_upgrade == null &&
      var.aks_maintenance_window_node_os == null
    )
    error_message = "This example's passthrough variables for the AKS upgrade inputs must default to null, the same as the root module's defaults."
  }
}

# This run only proves the example plans with every AKS upgrade-channel
# input set (an object shape or attribute-name mismatch would fail the plan
# here, not silently drop the value). tflint's terraform_unused_declarations
# rule fails CI if main.tf stops passing a value through to module.n8n, and
# the root module's own test suite asserts the rendered
# azurerm_kubernetes_cluster attributes.
run "split_ingress_accepts_aks_automatic_upgrade_inputs" {
  command = plan

  override_resource {
    target          = module.tls_self_signed_admin.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplita-tls-test.vault.azure.net/secrets/n8nsplita-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = module.tls_self_signed_webhook.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsplitw-tls-test.vault.azure.net/secrets/n8nsplitw-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.webhook
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8nsplit-n8n-rg/providers/Microsoft.Network/applicationGateways/n8nsplit-webhook-appgw"
    }
  }

  override_resource {
    target          = azurerm_application_gateway.admin
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8nsplit-n8n-rg/providers/Microsoft.Network/applicationGateways/n8nsplit-admin-appgw"
    }
  }

  variables {
    aks_automatic_upgrade_channel = "patch"
    aks_node_os_upgrade_channel   = "SecurityPatch"
    aks_maintenance_window_auto_upgrade = {
      frequency   = "Weekly"
      interval    = 1
      duration    = 4
      start_time  = "02:00"
      day_of_week = "Monday"
    }
    aks_maintenance_window_node_os = {
      frequency  = "Daily"
      interval   = 1
      duration   = 4
      start_time = "03:00"
    }
  }
}
