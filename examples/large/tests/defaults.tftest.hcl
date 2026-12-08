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

variables {
  friendly_name_prefix = "n8nlarge"
  n8n_domain           = "n8n.test.example.com"
  public_dns_zone_name = "test.example.com"
  n8n_license_key      = "test-license-key-not-real"
}

run "large_tier_plan" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nlarge-tls-test.vault.azure.net/secrets/n8nlarge-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = azurerm_virtual_network.n8n.address_space == toset(["10.0.0.0/15"]) && azurerm_subnet.aks.address_prefixes[0] == "10.0.0.0/18"
    error_message = "The large tier must retain its larger VNet and AKS subnet ranges."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n.sku_name == "GP_Standard_D8s_v3" && azurerm_postgresql_flexible_server.n8n.storage_mb == 524288
    error_message = "The large PostgreSQL server must retain its documented compute and storage."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.n8n.high_availability[0].mode == "ZoneRedundant" && azurerm_postgresql_flexible_server.n8n.high_availability[0].standby_availability_zone == "2"
    error_message = "The large PostgreSQL server must use a zone-redundant standby in zone 2."
  }

  assert {
    condition     = module.n8n.postgres_fqdn == "pgbouncer.pgbouncer.svc.cluster.local"
    error_message = "The root module must use the external PostgreSQL contract through PgBouncer."
  }

  assert {
    condition     = kubernetes_deployment.pgbouncer.spec[0].replicas == "2"
    error_message = "PgBouncer must run two replicas."
  }

  assert {
    condition     = length(kubernetes_deployment.pgbouncer.spec[0].template[0].spec[0].affinity[0].pod_anti_affinity[0].required_during_scheduling_ignored_during_execution) == 1
    error_message = "PgBouncer replicas must use required node anti-affinity."
  }

  assert {
    condition     = kubernetes_pod_disruption_budget_v1.pgbouncer.spec[0].min_available == "1"
    error_message = "PgBouncer must keep one replica available during voluntary disruption."
  }

  assert {
    condition = output.tier_configuration == {
      aks_node_vm_size             = "Standard_D16s_v5"
      aks_node_count_min           = 5
      aks_node_count_max           = 20
      aks_sku_tier                 = "Standard"
      postgres_sku_name            = "GP_Standard_D8s_v3"
      postgres_storage_mb          = 524288
      postgres_zone_redundant      = true
      pgbouncer_replicas           = 2
      redis_sku_name               = "MemoryOptimized_M20"
      redis_high_availability      = true
      storage_replication_type     = "ZRS"
      private_blob_enabled         = true
      binary_data_storage_mode     = "azure"
      execution_data_storage_mode  = "azure"
      main_min_replicas            = 6
      main_max_replicas            = 60
      webhook_min_replicas         = 20
      webhook_max_replicas         = 80
      worker_min_replicas          = 20
      worker_max_replicas          = 160
      appgw_autoscale_min_capacity = 2
      appgw_autoscale_max_capacity = 30
    }
    error_message = "The large example must preserve its documented root-module sizing and availability decisions."
  }

  assert {
    condition     = output.blob_delete_retention_days == null
    error_message = "The default blob_delete_retention_days (null) must reach the root module's blob_delete_retention_days input unchanged."
  }

  assert {
    condition     = var.partner_id == "f1198e81-0323-4ce9-9753-ed1a8c596b19"
    error_message = "partner_id must default to n8n's Microsoft-issued Customer Usage Attribution GUID."
  }
}

run "large_tier_blob_delete_retention_override" {
  command = plan

  variables {
    blob_delete_retention_days = 14
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nlarge-tls-test.vault.azure.net/secrets/n8nlarge-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = output.blob_delete_retention_days == 14
    error_message = "Setting blob_delete_retention_days must reach the root module's blob_delete_retention_days input unchanged."
  }
}

run "large_tier_single_main_override" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas = 1
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nlarge-tls-test.vault.azure.net/secrets/n8nlarge-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = output.tier_configuration.main_min_replicas == 1
    error_message = "Setting main minimum to 1 must pass 1 through to the root module."
  }

  assert {
    condition     = kubernetes_deployment.pgbouncer.spec[0].replicas == "2"
    error_message = "Selecting single-main must not change PgBouncer's two replicas."
  }

  assert {
    condition     = module.n8n.postgres_fqdn == "pgbouncer.pgbouncer.svc.cluster.local"
    error_message = "Selecting single-main must not change the external PostgreSQL/PgBouncer contract, including its unchanged pool-size argument."
  }
}

run "large_tier_n8n_image_tag_defaults_to_the_chart_appversion" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nlarge-tls-test.vault.azure.net/secrets/n8nlarge-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = module.n8n.n8n_image_tag == null
    error_message = "Leaving n8n_image_tag unset must pass null through to the root module, so the chart's appVersion runs."
  }
}

run "large_tier_n8n_image_tag_override" {
  command = plan

  variables {
    n8n_image_tag = "3.4.1"
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nlarge-tls-test.vault.azure.net/secrets/n8nlarge-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = module.n8n.n8n_image_tag == "3.4.1"
    error_message = "Setting n8n_image_tag must pass the pinned tag through to the root module unchanged."
  }
}

run "large_tier_rejects_a_malformed_n8n_image_tag" {
  command = plan

  variables {
    n8n_image_tag = "latest"
  }

  expect_failures = [var.n8n_image_tag]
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
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nlarge-tls-test.vault.azure.net/secrets/n8nlarge-n8n-tls/0123456789abcdef0123456789abcdef"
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
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nlarge-tls-test.vault.azure.net/secrets/n8nlarge-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }
}

# Checks only this example's own passthrough declarations: an example test
# cannot read module.n8n's inputs. tests/defaults.tftest.hcl in the
# repository root asserts that null inputs render no auto-upgrade channel,
# the provider's "NodeImage" node OS channel, and no maintenance windows.
run "large_tier_aks_upgrade_inputs_default_to_null" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nlarge-tls-test.vault.azure.net/secrets/n8nlarge-n8n-tls/0123456789abcdef0123456789abcdef"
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
run "large_tier_accepts_aks_automatic_upgrade_inputs" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nlarge-tls-test.vault.azure.net/secrets/n8nlarge-n8n-tls/0123456789abcdef0123456789abcdef"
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
