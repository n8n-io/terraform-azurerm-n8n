# Upgrading Kubernetes

This covers bumping the AKS cluster's Kubernetes version on an existing
deployment, and the AKS platform-initiated upgrade path that applies when a
cluster is left on an unsupported version. It does not cover upgrading the
n8n application or Helm chart — see [`docs/upgrading-n8n.md`](./upgrading-n8n.md)
— or this module's own provider/engine pins — see
[`docs/versioning.md`](./versioning.md).

## Why this matters: platform-initiated upgrades

AKS only supports a rolling window of recent Kubernetes minor versions (see
[the AKS supported-versions policy](https://learn.microsoft.com/azure/aks/supported-kubernetes-versions)).
Starting **2027-06-01**, Azure Service Health advisory **6H03-S40** takes
effect: any cluster still running an unsupported minor after a **60-day
grace period** past its end-of-support date is force-upgraded by the
platform to the lowest supported minor (or the current LTS version, for a
cluster enrolled in Long Term Support, which this module does not configure
— see the `aks_sku_tier` variable's description in `variables.tf`, which
notes the module does not set the cluster's `support_plan`). That upgrade
runs **regardless of `aks_automatic_upgrade_channel`**, ignores any
`aks_maintenance_window_auto_upgrade` you configured, and can override Pod
Disruption Budgets.

On module-managed clusters (`create_aks = true`), the module pins
`aks_kubernetes_version` and sets no upgrade channel by default, so a
deployment that never bumps the version eventually hits this path on Azure's
schedule. With `create_aks = false`, the caller manages the cluster and
these inputs have no effect. See
[`docs/troubleshooting.md`](./troubleshooting.md#terraform-plan-wants-to-downgrade-the-kubernetes-version-after-an-aks-platform-upgrade)
for the symptom this produces in `terraform plan` once it happens, and the
fix.

## Version inputs

| Variable | Controls | Default |
| --- | --- | --- |
| `aks_kubernetes_version` | The AKS control plane's Kubernetes version. A minor alias (e.g. `"1.36"`) resolves to the latest GA patch at upgrade time and stays an alias in state; an exact patch (`"1.36.5"`) is sent verbatim. | `"1.36"`, pinned |
| `aks_node_pools_follow_cluster_version` | Whether both node pools' `orchestrator_version` follows `aks_kubernetes_version` in the same apply. | `true` |
| `aks_automatic_upgrade_channel` | Opt-in AKS auto-upgrade channel: `"patch"`, `"stable"`, `"rapid"`, or `"node-image"`. `null` keeps today's behavior (no channel). | `null` |
| `aks_node_os_upgrade_channel` | Opt-in node OS channel: `"Unmanaged"`, `"SecurityPatch"`, `"NodeImage"`, or `"None"`. `null` uses the azurerm provider default, `"NodeImage"`, which existing clusters already run. | `null` |
| `aks_maintenance_window_auto_upgrade` | Optional schedule restricting when `aks_automatic_upgrade_channel` upgrades run. | `null` (any time) |
| `aks_maintenance_window_node_os` | Optional schedule restricting when AKS-managed node OS upgrades run. | `null` (any time) |

`aks_automatic_upgrade_channel`, `aks_node_os_upgrade_channel`, and the two
`aks_maintenance_window_*` inputs are new
(issue [#95](https://github.com/n8n-io/terraform-azurerm-n8n/issues/95));
the first two rows predate them. See each variable's description in
`variables.tf` for the full contract, including the cross-variable
validation that requires a minor alias whenever a version-moving channel
(`"patch"`, `"stable"`, or `"rapid"`) is set.

## Routine: checking for and applying a version bump

Do this periodically (for example, before every n8n chart bump, since
the KEDA version's tested Kubernetes window is one input to that
decision too), and whenever the troubleshooting entry above sends you here:

1. **Check what Azure currently supports and offers** in your region:

   ```bash
   az aks get-versions --location <region> -o table
   ```

   This lists every Kubernetes version Azure will accept for a new cluster
   or an upgrade in that region, each flagged `isDefault`, and (for a
   version that is out of support) its own end-of-life data. Cross-reference
   against the [supported-versions policy](https://learn.microsoft.com/azure/aks/supported-kubernetes-versions)
   for which of those are still inside the standard support window versus
   LTS-only.

2. **Check what the cluster is running now**:

   ```bash
   az aks show --resource-group <resource_group> --name <cluster> \
     --query "{kubernetesVersion:kubernetesVersion, currentKubernetesVersion:currentKubernetesVersion}" \
     -o table
   ```

   `kubernetesVersion` is the alias or patch Terraform's state and `az`
   agree on; `currentKubernetesVersion` is the exact patch actually running.
   If these ever disagree with `aks_kubernetes_version` in your
   configuration, read the troubleshooting entry above before proceeding.

3. **Decide the target minor.** Minor versions cannot be skipped — move one
   minor per apply — and AKS cannot downgrade. Pick the next supported
   minor, not necessarily the latest: confirm the KEDA version's tested
   window and your `n8n_chart_version`/`n8n_image_tag` combination cover it
   first (see [`docs/upgrading-n8n.md`](./upgrading-n8n.md)). With
   `install_keda = true` (the default) that is `keda_chart_version`; see its
   description in `variables.tf`. With `install_keda = false` the module
   does not install KEDA, so check the version you install yourself.

4. **Apply the version in its own change**, with no other module changes in
   the same apply, so a failure is easy to isolate:

   ```hcl
   aks_kubernetes_version = "1.37"
   ```

   This applies to module-managed clusters (`create_aks = true`). The
   examples that create their own cluster do not expose
   `aks_kubernetes_version` as an input; if you deploy from one of them,
   add this line to the `module "n8n"` block in its `main.tf`. With
   `create_aks = false` (`examples/customer-managed-cluster`,
   `examples/customer-managed-everything`), the module does not manage the
   cluster, so upgrade it where it is managed: the caller-owned
   `azurerm_kubernetes_cluster.existing` in those examples, or the team
   that owns the cluster.

   Before applying, confirm vCPU quota headroom for the surge nodes (see
   [`docs/troubleshooting.md`](./troubleshooting.md#changing-aks_kubernetes_version-upgrades-the-control-plane-and-both-node-pools)
   for the surge mechanics and sizing). `terraform plan` should show only
   the expected `kubernetes_version`/`orchestrator_version` changes.

5. **After the apply**, confirm the running version and re-run
   `tests/scripts/smoke-test.sh` against the live stack.

## Opting into an auto-upgrade channel

Setting `aks_automatic_upgrade_channel` moves the "when does this cluster
upgrade" decision from "the platform decides, on 2027-06-01's forced-upgrade
schedule, whenever you fall out of support" to "Azure decides, on an
ongoing basis, inside the channel's cadence". That is still not fully
Terraform-driven, but it is earlier and more predictable:

- `"patch"` only moves the patch within the pinned minor. Combine with a
  minor alias (`aks_kubernetes_version = "1.36"`, not `"1.36.5"`) — the
  validation on `aks_automatic_upgrade_channel` requires this — so Azure's
  patch bump stays compatible with the alias and produces no plan diff.
- `"stable"` and `"rapid"` can advance the **minor** version automatically.
  Even with a minor alias, when that happens the next `terraform plan`
  wants to move back to the old alias — see the troubleshooting entry
  linked above. Budget for re-pinning `aks_kubernetes_version` by hand
  after every such move, or stay on `"patch"` and do minor bumps yourself
  with the routine above.
- `"node-image"` is a legacy channel that Microsoft no longer recommends.
  It only touches the node image, never `kubernetes_version`, and forces
  `aks_node_os_upgrade_channel` to `"NodeImage"` (validated). For node
  image upgrades, leave `aks_automatic_upgrade_channel` null or `"patch"`
  and set `aks_node_os_upgrade_channel = "NodeImage"` instead
  ([AKS auto-upgrade](https://learn.microsoft.com/azure/aks/auto-upgrade-cluster)).

While any `aks_automatic_upgrade_channel` is set, AKS upgrades the control
plane and the node pools together and does not support upgrading only the
control plane ([AKS control plane upgrade](https://learn.microsoft.com/azure/aks/upgrade-aks-control-plane)).
The `aks_node_pools_follow_cluster_version = false` procedure in
[`docs/troubleshooting.md`](./troubleshooting.md#changing-aks_kubernetes_version-upgrades-the-control-plane-and-both-node-pools)
only applies while the channel is null.

## Choosing a node OS channel

`aks_node_os_upgrade_channel` decides how node operating systems get
security fixes ([AKS node OS auto-upgrade](https://learn.microsoft.com/azure/aks/auto-upgrade-node-os-image)):

- `"NodeImage"` (the provider default): AKS reimages nodes with a new node
  image about once a week. Each run drains and surge-replaces nodes, which
  restarts n8n pods.
- `"SecurityPatch"`: AKS applies tested, security-only patches. It patches
  nodes live without draining pods when it can, and reimages them only
  when needed. It keeps extra node images in the node resource group, at
  an extra cost.
- `"Unmanaged"`: the node OS patches itself (on Ubuntu, unattended
  upgrades roughly once a day), outside AKS maintenance windows, and you
  handle reboots. Switching from `"NodeImage"` to `"Unmanaged"` reimages
  every node once.
- `"None"`: no automatic security updates. You own OS patching.

## Maintenance windows

Pair a channel with `aks_maintenance_window_auto_upgrade` /
`aks_maintenance_window_node_os` to confine it to a window you control
instead of letting Azure pick any time. A window only schedules upgrades.
It does not turn on a channel, it does not schedule the OS's own patching
under `"Unmanaged"`, and platform-initiated upgrades of an unsupported
version ignore it. AKS can also run urgent or critical maintenance outside
the window or inside a blackout
([planned maintenance](https://learn.microsoft.com/azure/aks/planned-maintenance)).

`start_time` is required. `start_date` and the `not_allowed` blackout spans
are calendar dates (`"YYYY-MM-DD"`), because AKS stores them without a time
of day. The module rejects values the AKS API would reject, such as a
weekly interval above 4 or `day_of_month = 0`, at plan time:

```hcl
aks_maintenance_window_auto_upgrade = {
  frequency   = "Weekly"
  interval    = 1
  duration    = 4
  day_of_week = "Sunday"
  start_time  = "02:00"
  utc_offset  = "+01:00"
  not_allowed = [
    { start = "2027-12-20", end = "2028-01-03" },
  ]
}

aks_maintenance_window_node_os = {
  frequency   = "Weekly"
  interval    = 1
  duration    = 4
  day_of_week = "Saturday"
  start_time  = "02:00"
  utc_offset  = "+01:00"
}
```

Confirm the azurerm-managed maintenance configurations after applying:

```bash
az aks maintenanceconfiguration list \
  --resource-group <resource_group> --cluster-name <cluster> -o table
az aks maintenanceconfiguration show \
  --resource-group <resource_group> --cluster-name <cluster> \
  --name aksManagedAutoUpgradeSchedule
az aks maintenanceconfiguration show \
  --resource-group <resource_group> --cluster-name <cluster> \
  --name aksManagedNodeOSUpgradeSchedule
```

## Advisory check for an out-of-support version

`check.aks_kubernetes_version_within_documented_support_floor` (`aks.tf`)
warns at plan time when `aks_kubernetes_version`'s minor falls below a
hand-maintained, deliberately conservative floor
(`local.aks_kubernetes_minimum_supported_minor`, `locals.tf`). This is
advisory only — Terraform cannot query Azure's live supported-versions
window at plan time — so treat a warning as a prompt to run step 1 above,
not as authoritative on its own.
