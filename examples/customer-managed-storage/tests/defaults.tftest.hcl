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
  friendly_name_prefix = "n8ncms"
  n8n_domain           = "n8n.test.example.com"
  n8n_license_key      = "test-license-key-not-real"
}

run "customer_managed_storage_plan" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8ncms-tls-test.vault.azure.net/secrets/n8ncms-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = random_string.storage_suffix
    override_during = plan
    values = {
      result = "abcdef"
    }
  }

  override_resource {
    target          = azurerm_storage_container.existing
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef/blobServices/default/containers/n8n-data"
    }
  }

  override_resource {
    target          = azurerm_storage_account.existing
    override_during = plan
    values = {
      id                    = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef"
      primary_blob_endpoint = "https://n8ncmsstabcdef.blob.core.windows.net/"
    }
  }

  # The whole point of this example: the module targets the caller-owned
  # storage account and container instead of creating its own.
  assert {
    condition     = module.n8n.storage_account_name == azurerm_storage_account.existing.name
    error_message = "The module's effective storage account must resolve to the caller-owned account, not a module-created one."
  }

  assert {
    condition     = module.n8n.azure_blob_container_name == azurerm_storage_container.existing.name
    error_message = "The module's effective Blob container must resolve to the caller-owned container, not a module-created one."
  }

  assert {
    condition     = output.pg_backup_retention_days == 7
    error_message = "The default pg_backup_retention_days (7) must pass through to the module unchanged."
  }

  assert {
    condition     = var.partner_id == "f1198e81-0323-4ce9-9753-ed1a8c596b19"
    error_message = "partner_id must default to n8n's Microsoft-issued Customer Usage Attribution GUID."
  }
}

run "customer_managed_storage_single_main_override" {
  command = plan

  variables {
    n8n_main_hpa_min_replicas = 1
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8ncms-tls-test.vault.azure.net/secrets/n8ncms-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = random_string.storage_suffix
    override_during = plan
    values = {
      result = "abcdef"
    }
  }

  override_resource {
    target          = azurerm_storage_container.existing
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef/blobServices/default/containers/n8n-data"
    }
  }

  override_resource {
    target          = azurerm_storage_account.existing
    override_during = plan
    values = {
      id                    = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef"
      primary_blob_endpoint = "https://n8ncmsstabcdef.blob.core.windows.net/"
    }
  }

  assert {
    condition     = output.main_hpa_min_replicas == 1
    error_message = "Setting main minimum to 1 must pass 1 through to the root module."
  }

  assert {
    condition     = module.n8n.storage_account_name == azurerm_storage_account.existing.name
    error_message = "Selecting single-main must not change the caller-owned storage targeting."
  }
}

run "customer_managed_storage_pg_backup_retention_override" {
  command = plan

  variables {
    pg_backup_retention_days = 30
  }

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8ncms-tls-test.vault.azure.net/secrets/n8ncms-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = random_string.storage_suffix
    override_during = plan
    values = {
      result = "abcdef"
    }
  }

  override_resource {
    target          = azurerm_storage_container.existing
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef/blobServices/default/containers/n8n-data"
    }
  }

  override_resource {
    target          = azurerm_storage_account.existing
    override_during = plan
    values = {
      id                    = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef"
      primary_blob_endpoint = "https://n8ncmsstabcdef.blob.core.windows.net/"
    }
  }

  assert {
    condition     = output.pg_backup_retention_days == 30
    error_message = "An explicit pg_backup_retention_days override (30) must pass through to the module unchanged."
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
      secret_id = "https://n8ncms-tls-test.vault.azure.net/secrets/n8ncms-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = random_string.storage_suffix
    override_during = plan
    values = {
      result = "abcdef"
    }
  }

  override_resource {
    target          = azurerm_storage_container.existing
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef/blobServices/default/containers/n8n-data"
    }
  }

  override_resource {
    target          = azurerm_storage_account.existing
    override_during = plan
    values = {
      id                    = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef"
      primary_blob_endpoint = "https://n8ncmsstabcdef.blob.core.windows.net/"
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
      secret_id = "https://n8ncms-tls-test.vault.azure.net/secrets/n8ncms-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = random_string.storage_suffix
    override_during = plan
    values = {
      result = "abcdef"
    }
  }

  override_resource {
    target          = azurerm_storage_container.existing
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef/blobServices/default/containers/n8n-data"
    }
  }

  override_resource {
    target          = azurerm_storage_account.existing
    override_during = plan
    values = {
      id                    = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef"
      primary_blob_endpoint = "https://n8ncmsstabcdef.blob.core.windows.net/"
    }
  }
}

# Checks only this example's own passthrough declarations: an example test
# cannot read module.n8n's inputs. tests/defaults.tftest.hcl in the
# repository root asserts that null inputs render no auto-upgrade channel,
# the provider's "NodeImage" node OS channel, and no maintenance windows.
run "customer_managed_storage_aks_upgrade_inputs_default_to_null" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8ncms-tls-test.vault.azure.net/secrets/n8ncms-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = random_string.storage_suffix
    override_during = plan
    values = {
      result = "abcdef"
    }
  }

  override_resource {
    target          = azurerm_storage_container.existing
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef/blobServices/default/containers/n8n-data"
    }
  }

  override_resource {
    target          = azurerm_storage_account.existing
    override_during = plan
    values = {
      id                    = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef"
      primary_blob_endpoint = "https://n8ncmsstabcdef.blob.core.windows.net/"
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
run "customer_managed_storage_accepts_aks_automatic_upgrade_inputs" {
  command = plan

  override_resource {
    target          = module.tls_self_signed.azurerm_key_vault_certificate.self_signed
    override_during = plan
    values = {
      secret_id = "https://n8ncms-tls-test.vault.azure.net/secrets/n8ncms-n8n-tls/0123456789abcdef0123456789abcdef"
    }
  }

  override_resource {
    target          = random_string.storage_suffix
    override_during = plan
    values = {
      result = "abcdef"
    }
  }

  override_resource {
    target          = azurerm_storage_container.existing
    override_during = plan
    values = {
      id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef/blobServices/default/containers/n8n-data"
    }
  }

  override_resource {
    target          = azurerm_storage_account.existing
    override_during = plan
    values = {
      id                    = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/n8ncms-n8n-rg/providers/Microsoft.Storage/storageAccounts/n8ncmsstabcdef"
      primary_blob_endpoint = "https://n8ncmsstabcdef.blob.core.windows.net/"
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
