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
  friendly_name_prefix = "n8nsmall"
  n8n_domain           = "n8n.test.example.com"
  public_dns_zone_name = "test.example.com"
  n8n_license_key      = "test-license-key-not-real"
}

run "small_tier_plan" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = azurerm_subnet.aks.address_prefixes[0] == "10.0.0.0/21"
    error_message = "The small AKS subnet must preserve its documented /21 address space."
  }

  assert {
    condition     = azurerm_subnet.postgres.delegation[0].service_delegation[0].name == "Microsoft.DBforPostgreSQL/flexibleServers"
    error_message = "The PostgreSQL subnet must carry the Flexible Server delegation."
  }

  assert {
    condition     = length(azurerm_subnet.postgres.service_endpoint) == 1 && azurerm_subnet.postgres.service_endpoint[0].service == "Microsoft.Storage"
    error_message = "The PostgreSQL subnet must keep its single Microsoft.Storage service endpoint (the azurerm 5.x service_endpoint block)."
  }

  assert {
    condition     = azurerm_subnet.redis.private_endpoint_network_policies == "Disabled" && azurerm_subnet.private_endpoints.private_endpoint_network_policies == "Disabled"
    error_message = "Both private-endpoint subnets must disable private endpoint network policies."
  }

  assert {
    condition = output.tier_configuration == {
      aks_node_vm_size         = "Standard_D2s_v5"
      aks_availability_zones   = tolist(["1", "2", "3"])
      aks_node_count_min       = 2
      aks_node_count_max       = 6
      pg_sku_name              = "GP_Standard_D2s_v3"
      pg_storage_mb            = 32768
      pg_backup_retention_days = 7
      redis_sku_name           = "Balanced_B0"
      storage_replication_type = "LRS"
      webhook_max_replicas     = 8
      main_min_replicas        = 2
    }
    error_message = "The small example must preserve its documented root-module sizing decisions."
  }

  assert {
    condition     = module.n8n.n8n_url == "https://n8n.test.example.com"
    error_message = "The root module URL output must preserve the canonical domain."
  }

  assert {
    condition     = var.partner_id == "f1198e81-0323-4ce9-9753-ed1a8c596b19"
    error_message = "partner_id must default to n8n's Microsoft-issued Customer Usage Attribution GUID."
  }
}

run "small_tier_single_main_override" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas = 1
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = output.tier_configuration.main_min_replicas == 1
    error_message = "Setting main minimum to 1 must pass 1 through to the root module."
  }

  assert {
    condition     = module.n8n.n8n_url == "https://n8n.test.example.com"
    error_message = "Unrelated example settings must remain unchanged when selecting single-main."
  }
}

run "small_tier_pg_backup_retention_days_override" {
  command = plan

  variables {
    pg_backup_retention_days = 20
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = output.tier_configuration.pg_backup_retention_days == 20
    error_message = "Overriding pg_backup_retention_days must pass the new value through to the root module."
  }
}

run "small_tier_blob_delete_retention_days_override" {
  command = plan

  variables {
    blob_delete_retention_days = 30
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = var.blob_delete_retention_days == 30
    error_message = "Overriding blob_delete_retention_days must accept and retain the override value passed as the module.n8n input."
  }

  assert {
    condition     = module.n8n.n8n_url == "https://n8n.test.example.com"
    error_message = "Setting blob_delete_retention_days must not change unrelated example outputs."
  }
}

# Offline license activation passthrough. The root module requires exactly one
# license credential, so this plan only succeeds if n8n_license_cert_secret_ref
# reaches module.n8n while n8n_license_key stays null.
run "small_tier_license_cert_secret_ref_passthrough" {
  command = plan

  variables {
    n8n_license_key             = null
    n8n_license_cert_secret_ref = { name = "n8n-license-cert", key = "cert" }
    n8n_extra_env = [
      { name = "N8N_INSTANCE_ID", value = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" },
    ]
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = module.n8n.n8n_url == "https://n8n.test.example.com"
    error_message = "Selecting the offline certificate path must not change unrelated example outputs."
  }
}

run "small_tier_n8n_image_tag_defaults_to_the_chart_appversion" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = module.n8n.n8n_image_tag == null
    error_message = "Leaving n8n_image_tag unset must pass null through to the root module, so the chart's appVersion runs."
  }
}

run "small_tier_n8n_image_tag_override" {
  command = plan

  variables {
    n8n_image_tag = "3.4.1"
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = module.n8n.n8n_image_tag == "3.4.1"
    error_message = "Setting n8n_image_tag must pass the pinned tag through to the root module unchanged."
  }
}

run "small_tier_rejects_a_malformed_n8n_image_tag" {
  command = plan

  variables {
    n8n_image_tag = "latest"
  }

  expect_failures = [var.n8n_image_tag]
}

# The root module has no output for the node pool version, so this run only
# proves the example plans with false. tflint's terraform_unused_declarations
# rule fails CI if main.tf stops passing the variable to module.n8n, and the
# root suite asserts what false does to both node pools.
run "small_tier_node_pools_follow_cluster_version_opt_out" {
  command = plan

  variables {
    aks_node_pools_follow_cluster_version = false
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  assert {
    condition     = module.n8n.n8n_url == "https://n8n.test.example.com"
    error_message = "Opting out of node pool upgrades must not change unrelated example outputs."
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
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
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
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }
}

# Checks only this example's own passthrough declarations: an example test
# cannot read module.n8n's inputs. tests/defaults.tftest.hcl in the
# repository root asserts that null inputs render no auto-upgrade channel,
# the provider's "NodeImage" node OS channel, and no maintenance windows.
run "small_tier_aks_upgrade_inputs_default_to_null" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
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
run "small_tier_accepts_aks_automatic_upgrade_inputs" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8nsmall-tls-test.vault.azure.net/secrets/n8nsmall-n8n-tls/0123456789abcdef0123456789abcdef"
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
