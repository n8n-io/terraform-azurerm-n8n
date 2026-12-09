# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

mock_provider "azurerm" {
  override_resource {
    target          = module.n8n.azurerm_user_assigned_identity.n8n_workload
    override_during = plan
    values = {
      id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ninfra-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/n8ninfra-n8n-workload"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  override_resource {
    target          = module.n8n.azurerm_postgresql_flexible_server.n8n
    override_during = plan
    values = {
      id   = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ninfra-rg/providers/Microsoft.DBforPostgreSQL/flexibleServers/n8ninfra-postgres"
      fqdn = "n8ninfra-postgres.postgres.database.azure.com"
    }
  }

  override_resource {
    target          = module.n8n.azurerm_managed_redis.n8n
    override_during = plan
    values = {
      id       = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ninfra-rg/providers/Microsoft.Cache/redisEnterprise/n8ninfra-redis"
      hostname = "n8ninfra-redis.region.redisenterprise.cache.azure.net"
      default_database = {
        port               = 10000
        primary_access_key = "synthetic-managed-redis-access-key"
      }
    }
  }
}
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

variables {
  friendly_name_prefix = "n8ninfra"
  n8n_domain           = "n8n.test.example.com"
  public_dns_zone_name = "test.example.com"
}

run "infrastructure_only_tier_plans_clean_with_no_kubernetes_resources" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8ninfra-tls-test.vault.azure.net/secrets/n8ninfra-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = module.n8n.aks_cluster_name != null
    error_message = "The AKS cluster must still be module-managed in infrastructure-only mode."
  }

  # The Application Gateway's id/IP are not plan-known (apply-time); its
  # continued presence in the mode is covered by the root module's own
  # tests/infrastructure-only.tftest.hcl (task 5.1).
  assert {
    condition     = module.n8n.n8n_namespace == "n8n"
    error_message = "n8n_namespace must resolve to the fixed namespace name even though no kubernetes_namespace resource exists in this mode."
  }

  # The zero-instance proof for every kubernetes_*/helm_release/kubectl_manifest
  # resource lives in the root module's own tests/infrastructure-only.tftest.hcl
  # (task 5.1): a module call's nested resource addresses are not exposed to a
  # caller's test file, only its outputs are.
}

run "infrastructure_only_tier_exposes_operator_install_material" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8ninfra-tls-test.vault.azure.net/secrets/n8ninfra-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = output.n8n_namespace == "n8n"
    error_message = "n8n_namespace must name the namespace the operator creates."
  }

  assert {
    condition     = output.n8n_service_name == "n8n-main" && output.n8n_webhook_service_name == "n8n-webhook-processor"
    error_message = "Service name outputs must name the Services the operator's own Ingress routes to."
  }

  assert {
    condition     = length(output.n8n_webhook_path_prefixes) == 7 && length(output.n8n_test_webhook_path_prefixes) == 3
    error_message = "The webhook and test-webhook path-prefix outputs must still be available for the operator's own Ingress."
  }

  assert {
    condition = (
      strcontains(output.n8n_keda_trigger_authentication_manifest, "TriggerAuthentication") &&
      strcontains(output.n8n_appgw_rewrite_manifest, "AzureApplicationGatewayRewrite")
    )
    error_message = "Both CRD-backed manifest outputs must be available for the operator to apply themselves."
  }

  assert {
    condition = (
      yamldecode(output.n8n_helm_values).license.existingSecret.name == "n8n-license-secret" &&
      yamldecode(output.n8n_helm_values).secretRefs.existingSecret == "n8n-encryption-secret"
    )
    error_message = "With no license reference set, the values must name the fixed Secrets this example's README tells the operator to create."
  }

  assert {
    condition     = output.n8n_encryption_key == null
    error_message = "n8n_encryption_key must be null: the operator owns the key in this mode."
  }
}

run "infrastructure_only_tier_accepts_a_license_reference" {
  command = plan

  variables {
    n8n_license_key_secret_ref = { name = "platform-n8n-license" }
    n8n_extra_env = [
      { name = "N8N_INSTANCE_ID", value = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" },
    ]
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8ninfra-tls-test.vault.azure.net/secrets/n8ninfra-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = yamldecode(output.n8n_helm_values).license.existingSecret.name == "platform-n8n-license"
    error_message = "A configured n8n_license_key_secret_ref must reach the values."
  }
}

# Checks only this example's own passthrough declarations: an example test
# cannot read module.n8n's inputs. tests/defaults.tftest.hcl in the
# repository root asserts that null inputs render no auto-upgrade channel,
# the provider's "NodeImage" node OS channel, and no maintenance windows.
run "infrastructure_only_tier_aks_upgrade_inputs_default_to_null" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8ninfra-tls-test.vault.azure.net/secrets/n8ninfra-n8n-tls/0123456789abcdef0123456789abcdef"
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
run "infrastructure_only_tier_accepts_aks_automatic_upgrade_inputs" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8ninfra-tls-test.vault.azure.net/secrets/n8ninfra-n8n-tls/0123456789abcdef0123456789abcdef"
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
