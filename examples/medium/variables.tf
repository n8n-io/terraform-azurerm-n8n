# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

variable "location" {
  description = "Azure region for the example. Confirm that the selected AKS, PostgreSQL, Redis, zone, and storage SKUs are available there."
  type        = string
  default     = "eastus"

  validation {
    condition     = can(regex("^[a-z]+[a-z0-9]*$", var.location))
    error_message = "location must use an Azure short name such as eastus or westeurope."
  }
}

variable "friendly_name_prefix" {
  description = "Lowercase alphanumeric prefix used for Azure resource names. Change it to avoid globally unique name collisions."
  type        = string
  default     = "n8nmedium"

  validation {
    condition     = can(regex("^[a-z0-9]{2,12}$", var.friendly_name_prefix))
    error_message = "friendly_name_prefix must contain 2 to 12 lowercase letters or digits."
  }
}

variable "n8n_domain" {
  description = "Canonical fully-qualified domain for n8n. It must be the Azure DNS zone apex or a subdomain of public_dns_zone_name."
  type        = string

  validation {
    condition     = can(regex("^(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\\.)+[a-zA-Z]{2,63}$", var.n8n_domain))
    error_message = "n8n_domain must be a valid fully-qualified domain name."
  }
}

variable "public_dns_zone_name" {
  description = "Public Azure DNS zone created by this example. Delegate its output name servers at the domain registrar."
  type        = string

  validation {
    condition = (
      lower(var.n8n_domain) == lower(var.public_dns_zone_name) ||
      endswith(lower(var.n8n_domain), ".${lower(var.public_dns_zone_name)}")
    )
    error_message = "n8n_domain must be the public_dns_zone_name apex or one of its subdomains."
  }
}

variable "aks_api_authorized_ip_ranges" {
  description = "Operator and CI IPv4 CIDRs allowed to reach the public AKS API. Empty leaves it unrestricted and is not recommended for production."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for cidr in var.aks_api_authorized_ip_ranges : can(cidrnetmask(cidr)) && !strcontains(cidr, ":")])
    error_message = "aks_api_authorized_ip_ranges must contain valid IPv4 CIDRs."
  }
}

# Passthroughs for the root module's AKS platform-initiated upgrade inputs
# (issue #95). Null (the default) matches the root module's own defaults, so
# leaving them unset plans no change.

# no validation: the root module validates the channel enum and its
# cross-variable rules (aks_kubernetes_version minor-alias requirement,
# node-image/node_os_upgrade_channel coupling).
variable "aks_automatic_upgrade_channel" {
  description = "Passed through to the root module's aks_automatic_upgrade_channel. Null (the default) keeps today's behavior (no AKS auto-upgrade channel). \"patch\", \"stable\", and \"rapid\" require aks_kubernetes_version to be a minor alias such as \"1.36\", never an exact patch such as \"1.36.5\"; the root module's default, \"1.36\", already is one. This example does not expose aks_kubernetes_version as its own input, so to pin or raise it (for example after \"stable\" or \"rapid\" moves the cluster to a newer minor) set `aks_kubernetes_version = \"1.37\"`, using the cluster's running minor, in the module \"n8n\" block of main.tf. See the root variable's description and docs/troubleshooting.md in the repository root before setting \"stable\" or \"rapid\"."
  type        = string
  default     = null
}

# no validation: the root module validates the channel enum and the
# node-image coupling.
variable "aks_node_os_upgrade_channel" {
  description = "Passed through to the root module's aks_node_os_upgrade_channel. Null (the default) uses the azurerm provider default, \"NodeImage\", which existing clusters already run. See the root variable's description for what each channel does to nodes."
  type        = string
  default     = null
}

# no validation: the root module validates the object's shape and
# cross-field rules (frequency/day_of_week/day_of_month/week_index
# combinations, duration range, start_time format, not_allowed timestamps).
variable "aks_maintenance_window_auto_upgrade" {
  description = "Passed through to the root module's aks_maintenance_window_auto_upgrade. Null (the default) lets Azure pick any time for aks_automatic_upgrade_channel upgrades."
  type = object({
    frequency    = string
    interval     = number
    duration     = number
    start_time   = string
    utc_offset   = optional(string, "+00:00")
    day_of_week  = optional(string)
    day_of_month = optional(number)
    week_index   = optional(string)
    start_date   = optional(string)
    not_allowed = optional(list(object({
      start = string
      end   = string
    })), [])
  })
  default = null
}

# no validation: the root module validates the object's shape and
# cross-field rules.
variable "aks_maintenance_window_node_os" {
  description = "Passed through to the root module's aks_maintenance_window_node_os. Null (the default) lets Azure pick any time for aks_node_os_upgrade_channel upgrades."
  type = object({
    frequency    = string
    interval     = number
    duration     = number
    start_time   = string
    utc_offset   = optional(string, "+00:00")
    day_of_week  = optional(string)
    day_of_month = optional(number)
    week_index   = optional(string)
    start_date   = optional(string)
    not_allowed = optional(list(object({
      start = string
      end   = string
    })), [])
  })
  default = null
}

variable "n8n_license_key" {
  description = "n8n Enterprise license activation key."
  type        = string
  sensitive   = true

  validation {
    condition     = trimspace(var.n8n_license_key) != "" && var.n8n_license_key != "REPLACE_ME_WITH_YOUR_N8N_LICENSE_KEY"
    error_message = "n8n_license_key must contain a real n8n Enterprise license key, not the example placeholder."
  }
}

variable "n8n_main_hpa_min_replicas" {
  description = "Minimum main replicas passed through to the root module's n8n_main_hpa_min_replicas, the sole topology selector. The default of 3 keeps this example on multi-main. Set to 1 to select single-main queue mode for a license without feat:multipleMainInstances (including Business licenses); other selected features, such as Azure Blob binary/execution-data entitlements, still require their own license grants and are not affected by this setting."
  type        = number
  default     = 3
  nullable    = false

  validation {
    condition     = var.n8n_main_hpa_min_replicas >= 1 && var.n8n_main_hpa_min_replicas == floor(var.n8n_main_hpa_min_replicas)
    error_message = "n8n_main_hpa_min_replicas must be a whole number of at least 1."
  }
}

variable "n8n_image_tag" {
  description = "n8n application image tag, passed straight through to the root module's n8n_image_tag. Null (the default) sends no tag, so the chart's own default runs: its appVersion (3.4.1 at the module's default chart 2.0.0), which moves only when the module's n8n_chart_version moves, so upgrading the module can also upgrade n8n across its database migrations. Pin a concrete version (for example \"3.4.1\") in production to upgrade n8n deliberately; see [docs/upgrading-n8n.md](../../docs/upgrading-n8n.md)."
  type        = string
  default     = null

  validation {
    # Keep in sync with the module root's n8n_image_tag format validation.
    condition     = var.n8n_image_tag == null || can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+(?:-[a-zA-Z0-9._-]+)?$", var.n8n_image_tag))
    error_message = "n8n_image_tag must be null or start with a semantic application version such as 3.4.1 or 3.4.1-custom."
  }
}

variable "pg_backup_retention_days" {
  description = "Number of days to retain automated PostgreSQL Flexible Server backups, passed through to the root module. The medium tier defaults to 14. Azure enforces a range of 7-35 days for Flexible Server."
  type        = number
  default     = 14
  nullable    = false

  validation {
    condition     = var.pg_backup_retention_days >= 7 && var.pg_backup_retention_days <= 35
    error_message = "pg_backup_retention_days must be between 7 and 35 (inclusive); Azure Flexible Server does not support disabling backups."
  }
}

variable "blob_delete_retention_days" {
  description = "Optional soft-delete retention window, in days, for the module-managed Blob storage account, passed through to the root module. Null (the default) leaves soft delete disabled."
  type        = number
  default     = null

  validation {
    condition     = var.blob_delete_retention_days == null || (var.blob_delete_retention_days >= 1 && var.blob_delete_retention_days <= 365 && var.blob_delete_retention_days == floor(var.blob_delete_retention_days))
    error_message = "blob_delete_retention_days must be a whole number from 1 through 365 (the Azure Blob soft-delete retention bounds), or null to leave soft delete disabled."
  }
}

variable "partner_id" {
  description = "Azure Customer Usage Attribution (CUA) tracking ID for the azurerm provider's partner_id, which Microsoft documents as the Terraform route. Defaults to n8n's Microsoft-issued tracking GUID; set to null to opt out, which sends no partner_id and falls back to the ARM_PARTNER_ID environment variable. Accepts `<guid>`, `pid-<guid>`, or `pid-<guid>-partnercenter`."
  type        = string
  default     = "f1198e81-0323-4ce9-9753-ed1a8c596b19"

  validation {
    condition     = var.partner_id == null ? true : can(regex("(?i)^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|pid-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(-partnercenter)?)$", var.partner_id))
    error_message = "partner_id must be null, a GUID, `pid-<guid>`, or `pid-<guid>-partnercenter`."
  }
}

# no validation: Azure validates tag limits at apply time.
variable "common_tags" {
  description = "Additional Azure tags applied to example and module resources."
  type        = map(string)
  default     = {}
}

# no validation: the root module validates n8n_extra_ca_pem (certificates only, reserved names).
variable "n8n_extra_ca_pem" {
  description = "PEM-encoded CA certificate(s) n8n should trust for outbound TLS (TLS-inspecting proxy or private CA). Certificates only. Passed to the module; see https://github.com/n8n-io/terraform-azurerm-n8n/blob/main/docs/tls-proxy.md. Changing it rolls the n8n pods."
  type        = string
  default     = null
}

# no validation: the root module rejects reserved and duplicate names.
variable "n8n_extra_env" {
  description = "Additional non-secret environment variables for the main, worker, and webhook-processor application containers (not the task-runner sidecars), for example HTTP_PROXY, HTTPS_PROXY, and NO_PROXY for an egress proxy. Passed to the module; see https://github.com/n8n-io/terraform-azurerm-n8n/blob/main/docs/tls-proxy.md."
  type = list(object({
    name  = string
    value = string
  }))
  default = []
}
