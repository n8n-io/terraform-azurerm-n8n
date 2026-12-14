# Upgrading n8n

This covers bumping the deployed n8n version or Helm chart on an existing
deployment. It does not cover upgrading this module or its providers; see
[Compatibility](../README.md#compatibility) for those and
[`docs/versioning.md`](./versioning.md) for the full inventory of every
version this module pins (providers, engines, controller charts, CI
toolchain) and how each is bumped. The AWS and GCP siblings carry the same
guide; the per-version sections below cover only what reaches this module.

## Version inputs

| Variable | Controls | Default |
| --- | --- | --- |
| `n8n_chart_version` | The [n8n Helm chart](https://github.com/n8n-io/n8n-hosting/tree/main/charts/n8n) version, which determines the chart's templates, defaults, and which values it accepts. Chart major `2` or higher is required. | `"2.0.0"`, pinned |
| `n8n_image_tag` | The n8n application image tag actually running inside the pods. | `null`, meaning the chart's `appVersion` (`3.4.1` at chart `2.0.0`), as in the AWS and GCP siblings. A chart bump then also upgrades n8n. Pin a version in production to upgrade n8n deliberately. |
| `n8n_task_runner_image_tag` | Task runner image tag; keep aligned with the underlying n8n version when using a custom application tag. | `null`, meaning `n8n_image_tag`, else the chart's `appVersion` |

Bumping the image tag alone gets you a new n8n version without changing the
chart's templates or value schema. Bumping the chart version can also change
what values the chart accepts and what the chart renders, so treat it as the
larger-blast-radius change of the two. With `n8n_image_tag = null` a chart
bump is both changes at once: the new chart's `appVersion` replaces the
running n8n version, across its database migrations.

## Moving to the chart-default image tag

`n8n_image_tag` now defaults to `null` (it was `"2.35.0"`;
[#57](https://github.com/n8n-io/terraform-azurerm-n8n/issues/57)). With a
null tag the module sends no `image.tag` or `taskRunners.image.tag`, so the
chart's own default runs: its `appVersion` on upstream charts from `1.12.0`
(`2.43.5` at `1.16.0`). A caller that relied on the old default therefore
moves from n8n `2.35.0` to `2.43.5` on the next apply after upgrading the
module, and every later `n8n_chart_version` bump moves n8n again. A caller
that already sets `n8n_image_tag` sees no change: the rendered values are
byte-identical.

1. Read the version running now:

   ```bash
   kubectl -n <namespace> get deploy n8n-main \
     -o jsonpath='{.spec.template.spec.containers[0].image}'
   ```

   or the "Application version" table `tests/scripts/smoke-test.sh` prints.
2. Decide. To stay on that version (recommended for production), set
   `n8n_image_tag = "2.35.0"` (or the tag after the last `:` in the image
   reference step 1 printed) in the same change that upgrades the module, and plan the n8n upgrade separately with
   [Bumping](#bumping). To accept the move, continue.
3. Before accepting, take a PostgreSQL backup (a Flexible Server on-demand
   backup or restore point, or `pg_dump` for an external database) and back
   up the n8n encryption key (`n8n_encryption_key` output, or your own
   Secret).
4. `terraform apply`. The first n8n pod to start on the new version (main
   or worker; the live upgrade saw a worker run them) runs the forward-only
   migrations from the version step 1 printed (`2.35.0` if you relied on the
   old default) to the chart's `appVersion` during the rollout, inside
   `n8n_helm_timeout` (600 seconds by default). On a large database, raise
   `n8n_helm_timeout` first.
5. Rolling back means restoring the database backup with the old tag pinned.
   A Helm rollback (by hand, or automatically with `n8n_helm_atomic = true`)
   restores Kubernetes objects, not migrations, so setting the tag back alone
   is not enough once the migrations have run.

The version floors treat a null tag on an upstream numbered chart at
`1.12.0` or later as current (`local.n8n_chart_default_image_current`).
With a null tag on any other chart (older, a prerelease including the
worker-pools preview, or a custom `n8n_chart_repository`), the plan warns
through `check.n8n_image_version_is_known`, still renders `WEBHOOK_URL`
next to `N8N_WEBHOOK_URL`, and fails when `n8n_worker_pools` is set. Pin
the tag there.

## Moving to the PostgreSQL 18 default

`pg_version` now defaults to `"18"` (it was `"16"`;
[#103](https://github.com/n8n-io/terraform-azurerm-n8n/issues/103)). n8n
3.x logs `Postgres 16 is outside the supported range` on every pod while it
runs on 16. Raising the version is not a replacement: Azure runs an
in-place major version upgrade that stops the server and cannot be rolled
back except by a point-in-time restore to a new server.

What the next apply does depends on who owns the server:

| Server | Affected | To stay on 16 |
| --- | --- | --- |
| Module-managed (`create_database = true`), including copies of every example except the two in the next row | Only if `pg_version` is not set. An existing pin stays in effect. | Set `pg_version = "16"` inside the `module "n8n"` block. The examples declare no `pg_version` root variable, so setting it in `terraform.tfvars` has no effect. |
| Example-owned server in a copy of `examples/large` or `examples/customer-managed-everything` (`create_database = false`) | Only if you take the updated example code, where that server's `version` moved from `"16"` to `"18"`. Upgrading the module alone does not change your copy. | Keep `version = "16"` on that resource. |
| Any other external server (`create_database = false`) | No | Nothing to do. `pg_version` is ignored there. |

1. To keep the server on 16, apply the pin from the table in the same change
   that upgrades the module. Then run `terraform plan` and confirm it shows
   no `version` change on any `azurerm_postgresql_flexible_server` before
   you apply.
2. To upgrade, plan a maintenance window and read Azure's
   [major version upgrade prerequisites](https://learn.microsoft.com/azure/postgresql/flexible-server/concepts-major-version-upgrade).
   With zone-redundant high availability (`pg_enable_high_availability =
   true`, or `examples/large`), Azure turns high availability off for the
   upgrade and back on afterwards with a new standby server. Before you
   apply, check that the standby zone has capacity and that network
   security group rules allow the standby traffic Azure's guide lists.
3. Take a `pg_dump` and back up the n8n encryption key. Then raise
   `pg_version` (or the example-owned server's `version`) to `"17"` or
   `"18"` and `terraform apply`. n8n is unavailable while the server is
   stopped.
4. After the apply, confirm high availability is healthy again. If it
   stayed off, correct the network rules and turn it back on before you
   call the upgrade complete.

Pinning 16 only prevents the upgrade. It is not a rollback: after a
successful upgrade, setting the version back to 16 plans a replacement
with an empty server. Stop if a plan shows the server being replaced.

## Moving from KEDA chart 2.15.0 to 2.21.0

The default `keda_chart_version` (root module and `modules/controllers`)
moved from `2.15.0` to `2.21.0`
([KEDA v2.21.0](https://github.com/kedacore/keda/releases/tag/v2.21.0)),
matching `terraform-aws-n8n` #159 (`terraform-google-n8n` #37 makes the
same bump and is still open). KEDA 2.15 is tested only on Kubernetes 1.28
to 1.30, so the module's `aks_kubernetes_version` default at the time
(`1.35`) ran it outside its tested window; 2.21 is tested on 1.34 to 1.36
([compatibility matrix](https://keda.sh/docs/2.21/operate/cluster/#kubernetes-compatibility)),
which covers both `1.35` and the current default, `1.36`, but not `1.37`.

- **Security fix.** `2.21.0` is the first patched release for KEDA's
  critical CVE-2026-77524
  ([GHSA-637c-6jxx-4rwm](https://github.com/advisories/GHSA-637c-6jxx-4rwm)):
  a namespace admin can escalate to cluster admin through a
  `TriggerAuthentication`. Every release before `2.21.0`, including the old
  `2.15.0` default, is affected. KEDA's own repository advisory lists no
  patched version; the GitHub Advisory Database records `2.21.0` as the
  first patched version of `github.com/kedacore/keda/v2`.

- **Who this applies to.** Only `install_keda = true` (the default), where
  the module installs KEDA through `modules/controllers`. With
  `install_keda = false` the module plans no KEDA Helm release and ignores
  `keda_chart_version`, so nothing below happens on apply: whoever owns
  that KEDA install upgrades it (to `2.21.0` or later for the security fix
  above), choosing a release KEDA tests on that cluster's Kubernetes
  version.
- **What the next apply does.** A caller that does not pin
  `keda_chart_version` plans one in-place change,
  `module.controllers.helm_release.keda[0]` `2.15.0` to `2.21.0`. The Helm
  upgrade rolls the operator, metrics API server, and admission webhook
  pods once; nothing in the n8n namespace is replaced. Expect a short
  external-metrics gap while the pods restart, during which the worker HPA
  holds its current replica count. Through the root module the release is
  always `atomic` (direct `modules/controllers` callers control this with
  `keda_helm_atomic`, default `true`), so a failed upgrade rolls back to
  `2.15.0`. KEDA is cluster-wide: the upgrade also changes the controller
  for every other `ScaledObject` and `ScaledJob` in the cluster, which
  matters most on a shared cluster with `create_aks = false`.
- **The jump crosses six minors in one Helm upgrade.** KEDA publishes
  migration notes only for 2.20 to 2.21. The breaking changes on the way
  (2.16 to 2.21) remove the NATS Streaming scaler, remove settings from
  the Pulsar, CPU/memory, IBM MQ, External, GCP Pub/Sub, Huawei Cloudeye,
  InfluxDB, Azure Data Explorer, and Temporal scalers, enforce service
  account token audiences (Vault Kubernetes authentication and
  `boundServiceAccountToken`), and change the Azure Pipelines scaler
  default. The module uses none of them: its `TriggerAuthentication`
  (`locals.tf`) uses only `secretTargetRef`, and
  the n8n chart's worker `ScaledObject` uses only the `redis` scaler with
  `address`, `listName`, `listLength`, and `enableTLS`, all still read the
  same way by the 2.21 Redis scaler. If you run your own KEDA objects on the
  same install, read KEDA's [migration guide](https://keda.sh/docs/2.21/migration/)
  and the release notes for each minor first.
- **CRDs upgrade with the release.** The chart renders its CRDs from
  `templates/`, so the Helm upgrade updates them in place. Every KEDA CRD
  still serves and stores only `v1alpha1`, so no stored object is
  converted. The upgrade from 2.15 adds one CRD,
  `clustercloudeventsources.eventing.keda.sh`, which the chart has shipped
  since 2.16.
  Since 2.20 the CRDs carry schema validation (`minimum`, `minLength`,
  `minItems`, `enum`, and a rule that `minReplicaCount` must not exceed
  `maxReplicaCount`). The module's own objects satisfy it (the worker and
  pool replica bounds are already validated at plan time); a caller's own
  object that does not is rejected on its next create or update.
- **ScaledObject conditions.** In 2.21 the `Ready` condition reflects only
  the `ScaledObject`'s own validity; HPA health moved to a new `HPAActive`
  condition. Read both when checking scaling after the upgrade.
- **KEDA's own Prometheus metrics.** 2.17 removed the deprecated KEDA
  operator metric names. The module scrapes none of them; update any
  dashboard or alert of your own that does.
- **Older clusters.** With `install_keda = true`, check the Kubernetes
  version of the cluster KEDA runs on: `aks_kubernetes_version` when
  `create_aks = true`, or the caller-managed cluster's own version when
  `create_aks = false` (`aks_kubernetes_version` does not describe that
  cluster). Below 1.34, pin a release KEDA tests there (`"2.20.2"` on
  1.33, `"2.19.0"` on 1.32, `"2.18.3"` on 1.31) as a temporary hold. None of them carries the
  CVE-2026-77524 fix above, so weigh that before holding, and move to the
  default as soon as the cluster reaches 1.34.

## Moving from chart 1.15.0 to 1.16.0

`helm_release.n8n` plans only the `version` change: the module sends
`1.16.0` the same values it sent `1.15.0`. Every n8n pod still rolls once,
because the chart version is a pod template label (`helm.sh/chart`) and
also changes each pod's `checksum/config` annotation. Unpinned callers (`n8n_image_tag = null`) also move n8n from
`2.42.4` to `2.43.5`, the new `appVersion`, across its database migrations;
see [Moving to the chart-default image tag](#moving-to-the-chart-default-image-tag).
Rendering the module's fixtures against both charts shows three changes for
this module, apart from those labels and that checksum:

- **No main PodDisruptionBudget in single-main** (n8n-hosting #228). The
  chart now renders the main PDB only while main can run more than one
  replica. Multi-main (`n8n_main_hpa_min_replicas` of 2 or more) keeps its
  `minAvailable: 1` budget. Single-main loses its `minAvailable: 0` budget,
  and Helm deletes `pdb/n8n-main` on the upgrade. That budget already
  permitted every voluntary eviction, so node drains and AKS upgrades behave
  as before. The module still sends `pdb.minAvailable = 0` for single-main,
  which older charts (including the worker-pools preview) render.
  `tests/scripts/smoke-test.sh` now accepts either shape for single-main and
  still requires `minAvailable: 1` for multi-main.
- **Liveness probe on the worker task-runner sidecar** (n8n-hosting #223):
  an HTTP GET on `/healthz`, port 5680, the launcher's own health server,
  every 10 seconds; Kubernetes restarts the sidecar after 6 failures. The
  module never sets `N8N_RUNNERS_LAUNCHER_HEALTH_CHECK_PORT`, and a
  caller-managed launcher file (`n8n_task_runner_custom_config`) cannot move
  that port, because the launcher reads it from the environment only. Main
  pods carry no sidecar in queue mode, so only workers get the probe. This
  module does not expose `taskRunners.probes`.
- **New render-time guards** (n8n-hosting #229): more than one main
  (`replicaCount`, or `hpa.main.maxReplicas` above 1) requires
  `multiMain.enabled`, which requires `license.enabled`. The module derives
  `multiMain.enabled` from `n8n_main_hpa_min_replicas`, clamps the
  single-main HPA to 1, and always enables the license, so every
  configuration it accepts passes. `tests/scripts/check-n8n-chart.sh`
  renders both topologies.

Not exposed by this module: `editor.url` (#243; the module keeps rendering
its own `N8N_EDITOR_BASE_URL` and sets neither `ingress` nor `webhook.url`,
so the chart renders none), `hostAliases` (#167), image digests and
`persistence.annotations` (#240), per-role `podSecurityContext` and
`containerSecurityContext` (#236; their defaults render the same security
contexts as `1.15.0`), and `secretRefs.env.N8N_ENCRYPTION_KEY_FILE` (#183;
the module passes its key through `secretRefs.existingSecret`). The
task-runner sidecar moved into a shared template helper with the same
resources and the same placement, so `1.16.0` joins
`local.n8n_chart_has_worker_only_runners`.

**Check after the upgrade** (namespace `n8n` unless you changed it):

1. `helm history n8n -n n8n`: the newest revision is `deployed` with chart
   `n8n-1.16.0`, and no `failed` or rolled-back revision came after the
   previous one.
2. `kubectl rollout status deploy/n8n-main deploy/n8n-worker deploy/n8n-webhook-processor -n n8n`.
3. `kubectl get deploy n8n-main -n n8n -o jsonpath='{.spec.template.spec.containers[0].image}'`
   prints `docker.n8n.io/n8nio/n8n:2.43.5` with `n8n_image_tag = null`, or
   your pinned tag.
4. `kubectl get pdb -n n8n`: multi-main lists `n8n-main` with
   `MIN AVAILABLE` 1; single-main lists no `n8n-main`. It also lists
   `n8n-webhook-processor` when `n8n_webhook_pdb_enabled` is `true` and
   `n8n-worker` when `n8n_worker_pdb_enabled` is `true`, each with
   `MAX UNAVAILABLE` 1. These two are module-owned, not rendered by the chart.
5. `kubectl get deploy n8n-worker -n n8n -o json | jq '.spec.template.spec.containers[] | select(.name == "task-runner") | .livenessProbe.httpGet'`
   prints path `/healthz` and port `5680`. Over the next few minutes the
   worker pods' restart counts stay flat and
   `kubectl get events -n n8n --field-selector reason=Unhealthy` lists no
   `task-runner` liveness failures.
6. `tests/scripts/smoke-test.sh` passes.

Failure signs: the Helm upgrade fails with an `n8n` values-validation error
naming `multiMain`, `replicaCount`, or `hpa.main` (not expected from any
configuration the module accepts; report it), worker `task-runner`
containers restarting on `Liveness probe failed` (read the sidecar logs for
the launcher's health server), or the apply rolling back to `1.15.0`.

## Moving from chart 1.14.0 to 1.15.0

`helm_release.n8n` plans the `version` change and, on the upstream chart
repository with PostgreSQL TLS on (always on the module-managed Flexible
Server; on the external path unless
`postgres_external_ssl_mode = "disable"`), the removal of the module's own
`DB_POSTGRESDB_SSL_ENABLED` entry from `config.extraEnv`. A custom `n8n_chart_repository` or a
prerelease version keeps that entry (see below). Every n8n pod rolls once. No `deployment-*.yaml` template changed, so replica
ownership, the worker `ScaledObject`, and task-runner placement are as on
`1.14.0`. The upstream changes:

- **`DB_POSTGRESDB_SSL` renamed to `DB_POSTGRESDB_SSL_ENABLED`** in the
  chart ConfigMap and pod env (n8n-hosting #175). This is the name n8n
  reads, and the module had been setting it itself through
  `config.extraEnv` because older charts used the wrong one (see
  [PostgreSQL TLS](./postgresql-tls.md#db_postgresdb_ssl_enabled-chart-20-and-later)).
  Kept as is, every n8n container would carry the name twice, so on the
  upstream repository at a numbered `1.15.0` or newer the module now leaves
  it to the chart (`local.n8n_chart_renders_postgres_ssl_enabled`). The
  rendered manifests give each n8n container exactly one
  `DB_POSTGRESDB_SSL_ENABLED`, a `configMapKeyRef` to the chart's ConfigMap
  key of the same name (value `"true"`), and no `DB_POSTGRESDB_SSL`;
  `tests/scripts/check-n8n-chart.sh` verifies this offline. The live pods
  match after the upgrade, keeping the effective value `"true"` so n8n's
  TLS behavior does not change (verified on a live in-place upgrade from
  `1.14.0`, see below).
- **`extraObjects`** (n8n-hosting #219) renders extra Kubernetes objects
  inside the release, and **`database.ssl.existingSecret`** (n8n-hosting
  #222) sources a CA, client certificate, or client key from a Secret.
  Neither is exposed by this module. The chart's `NOTES.txt` warns when
  `database.ssl.key` is set; the module never sets it.

The chart's `appVersion` moved to `2.42.4`. Unpinned callers
(`n8n_image_tag = null`) also move n8n to `2.42.4` with this bump; see
[Moving to the chart-default image tag](#moving-to-the-chart-default-image-tag).

**What the upgrade from `1.14.0` does (verified live once).** On `1.14.0`
the chart's entry is `DB_POSTGRESDB_SSL` and the module's is
`DB_POSTGRESDB_SSL_ENABLED`, so no container carries a duplicate name
before or after. Helm's three-way strategic merge patch keys env entries
by `name`, so it replaces the module's `value: "true"` literal with the
chart's `configMapKeyRef` in place and deletes `DB_POSTGRESDB_SSL`. This
was observed on a live `examples/small` upgrade in swedencentral (upstream
repository, chart `1.14.0` to `1.15.0`, TLS on, multi-main): the Helm
release went to revision 2 as `deployed` with no rollback and no
`value`/`valueFrom` error, main, worker and webhook-processor stayed at
their replica floors, each n8n container carried exactly one
`DB_POSTGRESDB_SSL_ENABLED` from ConfigMap `n8n`, and `printenv` in a main
pod printed `true`. It is one run on one chart source: run the checks below
on every upgraded deployment, against the expected shape for your chart
source.

Duplicates can only arise where the module cannot verify the chart: a
custom `n8n_chart_repository` or a prerelease at `1.15.0` or newer keeps
the module's entry, and if that chart also renders
`DB_POSTGRESDB_SSL_ENABLED` (as upstream `1.15.0` does), each container
carries the name twice (both `"true"`; Kubernetes may print a "hides
previous definition" warning). A chart that does not render it leaves the
module's entry as the only one. A strategic merge patch matches list
entries by `name`, so a later change that removes one of two same-named
entries (for example switching such a deployment to the upstream
repository) is the riskiest path: check the pods afterwards as below, and
`kubectl rollout restart` with a re-apply if the name went missing.

**Expected `DB_POSTGRESDB_SSL_ENABLED` shape after the upgrade**, per n8n
container (main, worker, and webhook-processor; the `task-runner` sidecar
carries none):

| Chart source and TLS | Expected entries | ConfigMap `n8n` |
| --- | --- | --- |
| Upstream `n8n_chart_repository`, numbered `1.15.0` or newer, TLS on | Exactly one, `configMapKeyRef` `n8n` / `DB_POSTGRESDB_SSL_ENABLED` | `DB_POSTGRESDB_SSL_ENABLED: "true"`, no `DB_POSTGRESDB_SSL` |
| Custom repository or prerelease whose chart does not render the name | Exactly one, the module's `value: "true"` | Whatever that chart renders (for example `DB_POSTGRESDB_SSL`); not checked |
| Custom repository or prerelease whose chart renders the name | Two by design: the chart's `configMapKeyRef` first, then the module's `value: "true"` | `DB_POSTGRESDB_SSL_ENABLED: "true"` |
| `postgres_external_ssl_mode = "disable"` (any chart) | None | No `DB_POSTGRESDB_SSL*` key |

**Check after the upgrade** (namespace `n8n` unless you changed it):

1. `helm history n8n -n n8n`: the newest revision is `deployed` with the
   chart you selected in `n8n_chart_version` (`n8n-1.15.0` for the
   default; a prerelease or mirrored chart shows its own version), and no
   `failed` or rolled-back revision came after the previous one (with
   `n8n_helm_atomic = true`, `atomic` rolls a failed upgrade back, so a
   successful-looking apply that left `1.14.0` deployed means it failed;
   with the default `false`, a failed upgrade instead leaves the release
   `failed`, which `helm history` also shows).
2. `kubectl rollout status deploy/n8n-main deploy/n8n-worker deploy/n8n-webhook-processor -n n8n`.
3. For each of those Deployments, the n8n container's
   `DB_POSTGRESDB_SSL_ENABLED` entries match the table row for your chart
   source:
   `kubectl get deploy n8n-main -n n8n -o json | jq '[.spec.template.spec.containers[] | {name, ssl: [.env[]? | select(.name | startswith("DB_POSTGRESDB_SSL"))]}]'`
   (the filter also lists `DB_POSTGRESDB_SSL_REJECT_UNAUTHORIZED` and
   `DB_POSTGRESDB_SSL_CA` where your TLS mode renders them; those do not
   change, and the `task-runner` sidecar lists none).
4. Where the table expects a ConfigMap key, check it with
   `kubectl get configmap n8n -n n8n -o json | jq '.data | with_entries(select(.key | startswith("DB_POSTGRESDB_SSL")))'`.
5. With TLS on, `printenv DB_POSTGRESDB_SSL_ENABLED` in a running pod
   prints `true`, and the n8n logs show no PostgreSQL connection or TLS
   errors.
6. `tests/scripts/smoke-test.sh` passes.

Failure signs: the Helm upgrade fails with
`valueFrom: Invalid value: "": may not be specified when 'value' is not empty`
(the patch kept the old literal next to the new reference), a container
whose `DB_POSTGRESDB_SSL_ENABLED` entries differ from its table row (for
example none with TLS on, or two on the upstream chart), or main pods
failing their readiness probe on database connection errors after the
roll.

## Moving from chart 1.16.0 to 2.0.0

`n8n_chart_version` now defaults to `"2.0.0"` (was `"1.16.0"`), the stable
chart (appVersion `3.4.1`). With `n8n_image_tag = null` (most deployments),
this upgrade also moves the running application from n8n 2.x to n8n 3.x.
`n8n_chart_version` rejects any chart `1.x` and any `2.0.0-rc.N` candidate
at plan time now, prereleases included, so the `1.11.0`-based
`examples/worker-pools` preview chart is rejected too. Every accepted chart,
prereleases included, also rejects a readable `n8n_image_tag` below n8n
`3.0`: chart 2.x configures task runners the way n8n 3.x expects, and an
n8n 2.x main stops at startup with a missing runner token.

**n8n 3.0's database migration is one-way.** Before you apply:

1. Check the n8n 3.0 breaking changes:
   [n8n v3.0 breaking changes](https://docs.n8n.io/changelog/v30-breaking-changes).
2. Run n8n's Migration Report on the running deployment, and back up the
   PostgreSQL database together with its encryption key
   (`terraform output -raw n8n_encryption_key`, or wherever
   `n8n_encryption_key_secret_ref` keeps it). n8n cannot decrypt stored
   credentials with the wrong key, and going back to n8n 2.x means
   restoring this backup. For a module-managed server, write down the UTC
   time just before you apply: the rollback restores the server to that
   point in time. Also write down the newest n8n migration
   (`SELECT name FROM migrations ORDER BY timestamp DESC LIMIT 1`): the
   rollback checks the restored copy against it. See
   [Rolling back to n8n 2.x](#rolling-back-to-n8n-2x).
3. If your database is large, consider raising `n8n_helm_timeout` for this
   one apply: n8n 3.0 runs its migrations when the first n8n pod starts,
   and the apply fails if the release is not ready within the timeout.
4. On multi-main, plan for the whole rollout to finish in one apply:
   followers wait for the elected leader's migration signal the same way
   they always have (see
   [`docs/troubleshooting.md`](./troubleshooting.md#terraform-apply-n8n-ui-hangs-on-n8n-is-starting-up)).

**A failed upgrade no longer rolls itself back by default.** `n8n_helm_atomic`
is new and defaults to `false`; `cleanup_on_fail` is now always `false`. The
Helm release has always run with both on before this release, so a failed
upgrade was always rolled back automatically. That rollback restores
Kubernetes objects but not the database, so once an n8n 3.x pod has started,
it would bring n8n 2.x pods back on a database they cannot run on. Now a
failed upgrade fails the apply instead of restoring the previous release:
Helm applies manifests before it waits for readiness, so some or all of the
new pod templates and ConfigMaps can already be live even though the
release shows `failed`. Inspect the actual running workload (`kubectl get
deploy,pods -n <namespace>`, `helm history n8n -n <namespace>`) rather than
assuming the previous revision is still what is running, then fix the
cause and apply again, or follow
[Rolling back to n8n 2.x](#rolling-back-to-n8n-2x).
Do not set `n8n_helm_atomic = true` for this upgrade. Once you are on n8n
3.x, set it to `true` to get the old automatic-rollback behavior back for
upgrades that carry no one-way migration. On `hashicorp/helm` 3.3.0 (this
module's pin), a failed *first* install with `atomic = false` is not saved
to Terraform state ([hashicorp/terraform-provider-helm#1886](https://github.com/hashicorp/terraform-provider-helm/issues/1886));
see [`docs/troubleshooting.md`](./troubleshooting.md) for the `helm
uninstall` recovery, or set `n8n_helm_atomic = true` for a first install to
avoid it. The flag covers the n8n release only; the KEDA controller release
stays atomic.

**JavaScript Code node tasks stop after 60 seconds.** `n8n_task_runner_timeout`
is new and defaults to `null`, so n8n 3.0's own default (60 seconds) applies
instead of the 300-second default n8n 2.x shipped. Python tasks already
stopped at 60 seconds on n8n 2.x. Set `n8n_task_runner_timeout = 300` to keep
the 2.x JavaScript limit; the module then sends it to both the n8n process
(`env.shared`) and the task-runner sidecar (`env.taskRunner`), because both
apply the limit.

**Pruning can only be turned off with `n8n_pruning_enabled = false`.**
`n8n_pruning_enabled` is new and defaults to `true`, matching the module's
previous hardcoded behavior. Chart 2.0 computes `EXECUTIONS_DATA_PRUNE` from
`executions.pruning.enabled` and fails the render on a duplicate, so a
caller who set `EXECUTIONS_DATA_PRUNE = "false"` through `n8n_extra_env` on
chart `1.x` must move it to `n8n_pruning_enabled = false` in the same
change, or pruning turns on and starts deleting executions older than
`n8n_pruning_max_age` or beyond `n8n_pruning_max_count`.

**`n8n_worker_pools` deployments cannot adopt this release at all.**
`worker-pools.tf` still sends `workerGroups[].extraEnv` in the chart's
pre-2.0 list shape, because no chart 2.x build has integrated
`queueMode.workerGroups` with the new env maps
([#90](https://github.com/n8n-io/terraform-azurerm-n8n/issues/90)), and
`n8n_chart_version`'s own chart-major-2 requirement is now unconditional
(no prerelease exemption), so the previously-working `1.11.0`-based
`examples/worker-pools` preview chart fails plan outright on this module
version -- there is no chart pin, numbered or prerelease, that both passes
`n8n_chart_version` and renders `queueMode.workerGroups` today. Do not
upgrade an `n8n_worker_pools` deployment's module pin past `0.2.0`; stay on
that release (chart `1.16.0` default, or the `1.11.0`-based preview for
pools) until a chart 2.x build carries the feature.

**`config.extraEnv` becomes per-component maps** (chart decision 0012).
The chart's single shared list, plus `queueMode.workerExtraEnv`, are
replaced by `env.shared`, `env.worker`, and `env.webhookProcessor` flat
`NAME: value` maps. `n8n.tf` builds these from the module's existing
inputs. For every configuration other than `n8n_worker_pools` above,
nothing user-facing changes except one pod roll, because every n8n pod's
environment moves from `valueFrom` list entries into ConfigMaps the chart
loads with `envFrom`. Two consequences of the move: a literal
value such as `HTTPS_PROXY = "$(HTTP_PROXY)"` in `n8n_extra_env` no longer
expands `$(HTTP_PROXY)` (Kubernetes only expands `$(VAR)` references inside
explicit `env[].value` entries, not ConfigMap data), and anyone who can
read ConfigMaps in the n8n namespace can read those literal values. Use a dedicated
`*_secret_ref` input only for credentials this module supports; there is no
generic secret-backed extra-env input. `n8n_extra_env` and `n8n_worker_extra_env` also reject more
names now: chart 2.0 fails its own render on a collision with a name it
computes itself (`N8N_DEPLOYMENT_ARTIFACT` is the newly reserved one),
where chart `1.x` silently let a second entry win.

- **`n8n_execution_concurrency_limit` defaults to `-1`, down from `100`.**
  `-1` is n8n's own default (no limit) and matches the AWS and Google
  modules. Each worker then runs `n8n_worker_concurrency` jobs at once, or
  n8n's own worker default of 10 when that is unset too. On `0.2.x` the
  limit won over `n8n_worker_concurrency` whenever it was not `-1`. To
  keep the same per-worker concurrency, keep your `0.2.x` limit (set
  `n8n_execution_concurrency_limit = 100` if you never set it) and remove
  `n8n_worker_concurrency`. Keep `n8n_worker_concurrency` only if your
  limit was `-1`. The
  chart-native `executions.concurrency.productionLimit` this module used
  to set worked on chart `1.16.0` and is removed in stable chart `2.0.0`,
  so a limit other than `-1` now reaches workers as
  `N8N_CONCURRENCY_PRODUCTION_LIMIT` in the new `env.worker` map.
- **`n8n_worker_concurrency` and the production limit are exclusive.**
  `n8n_worker_concurrency` renders `queueMode.workerConcurrency` (the
  worker's `--concurrency` flag) only when set, and chart 2.0 fails its
  render when a worker gets both that and
  `N8N_CONCURRENCY_PRODUCTION_LIMIT`. The module rejects that at plan
  time: set one of `n8n_worker_concurrency` or
  `n8n_execution_concurrency_limit`, and leave the other at its default.
- **`n8n_task_runner_python_enabled = false` now fails the plan.** Chart
  `2.0.0` removed `taskRunners.nativePythonRunner`: the runner image
  decides whether Python runs, and the default `n8nio/runners` image runs
  both languages, so the module can no longer turn Python off through this
  value. `true` (the default) still plans and has no effect. To run
  without Python, set `n8n_task_runner_image_repository` and
  `n8n_task_runner_image_tag` to a runner image that does not include it.
- **`database.useExternal` and `redis.useExternal` are no longer sent.**
  Both keys are gone from the stable chart; nothing replaces them, since
  `database.type = "postgresdb"` plus `host`, and `redis.host`, already
  selected the module's only mode. No caller action needed.
- **The caller-managed encryption Secret needs only one key.** The chart's
  `secretRefs.existingSecret` (`n8n_encryption_key_secret_ref`) used to
  require `N8N_ENCRYPTION_KEY`, `N8N_HOST`, `N8N_PORT`, and `N8N_PROTOCOL`
  in one Secret. Chart 2.0 reads only `N8N_ENCRYPTION_KEY` from it; the
  chart sets `N8N_PORT` from `service.port` itself and never sets
  `N8N_HOST` or `N8N_PROTOCOL`. A Secret that still carries the other three
  keeps working — the chart ignores the extra keys — so there is nothing
  to migrate on an existing Secret. Do not remove the three keys until the
  upgrade is complete and you no longer need to roll back to chart 1.x:
  chart 1.x pods read them through non-optional `secretKeyRef`s, so a 1.x
  pod that starts mid-rollout (the old ReplicaSet replacing an evicted
  pod) or after a rollback would stay in `CreateContainerConfigError`.
  The module-managed `n8n-encryption-secret` keeps writing all three with
  their previous values for one release for the same reason.
- **Credential-bearing values move into a module-owned Secret.** Chart 2.0
  writes every literal env map value into a ConfigMap. So that the Azure
  Blob connection string or account key, the OTLP headers and the
  log-streaming destinations JSON never land there, the module stores
  whichever of them is in effect in a new Secret, `n8n-env-secret`
  (`kubernetes_secret_v1.n8n_env`), and references each from `env.shared`
  through an optional `secretKeyRef`. The plan shows that Secret as one new
  resource on every deployment: it is always created, and stays empty when
  none of those inputs is set. A `checksum/env-secret` pod annotation rolls
  the pods whenever its content changes. The references are optional so
  that a pod still running the previous template, after you clear one of
  these inputs or roll back, starts without that variable rather than
  failing with `CreateContainerConfigError`. The values remain in
  Terraform state, as they did before.
- **Public URLs come from `editor.url` / `webhook.url`, not `N8N_HOST` /
  `N8N_PROTOCOL`.** `n8n.tf` sets both values explicitly from `n8n_domain`
  and `n8n_webhook_url`, so n8n's public editor and webhook URLs no longer
  depend on the removed Secret keys. `N8N_HOST` and `N8N_PROTOCOL` are
  dropped from `local.n8n_managed_env_names`: the chart never sets either,
  so a caller may still render them through `n8n_extra_env` if some other
  integration needs them.
- **`n8n_postgres_ssl_enabled_env` is removed.** It worked around
  n8n-hosting#175 by setting `DB_POSTGRESDB_SSL_ENABLED=true` through
  `config.extraEnv` whenever the effective `ssl_mode` was not `disable`.
  Chart 2.0 includes the upstream fix and sets the variable itself from
  `database.ssl.enabled`; see [`docs/postgresql-tls.md`](./postgresql-tls.md).
- **`WEBHOOK_URL` legacy-image fallback renamed `n8n_legacy_webhook_url_env`.**
  A `locals.tf` rename only, matching the chart's current naming; no
  behavior change.
- **`hpa.webhookProcessor` is sent as `enabled = false`.** Chart 2.0 renders
  its own `n8n-webhook-processor` HPA by default, which collides on name
  with the Terraform-managed HPA `scaling.tf` owns; no caller action
  needed.
- **The task runner token Secret needs no change here.** Unlike the AWS
  sibling, this module has always kept `N8N_RUNNERS_AUTH_TOKEN` in its own
  Kubernetes Secret (`n8n-task-runners-secret`), referenced through
  `taskRunners.authToken.existingSecret` — the shape chart 2.0 requires.
- **Every other chart 2.0 change is inert for this module's inputs** — no
  variable changes behavior — but two are visible in what gets deployed:
  - **Single-main's `PodDisruptionBudget` disappears instead of rendering
    with `minAvailable: 0`.** Same effective behavior (voluntary eviction
    allowed, no protected replica), one fewer object in the cluster. See
    [Single-main maintenance](./topology-maintenance.md) for the general
    caveat that this PDB does not change.
  - **The task-runner sidecar gains a liveness probe** when
    `n8n_task_runners_enabled = true` (port 5680, 5s initial delay, 6
    failures over ~3 minutes before a restart). Pods carrying the sidecar
    roll once to pick it up.
  See `AGENTS.md`'s "Chart 2.0 adoption" section for the full audit.

Every n8n pod rolls once on this upgrade, as on any chart version bump,
because its environment moves into the new per-component ConfigMaps.

### Rolling back to n8n 2.x

n8n 2.x cannot run against a database that n8n 3.x has migrated, so going
back to the `0.2.x` line (chart `1.16.0`, n8n 2.x) after any n8n 3.x pod
started restores the database first and the module version second. Every
n8n pod runs pending database migrations when it starts, whether it is a
main, a worker, or a webhook processor. A pod that starts while or after
the restore runs can migrate the restored database again, and a running
worker or webhook processor can also take jobs and cause side effects
(sent emails, API calls) that a database restore cannot undo. So stop every
n8n pod before you restore.

Only PostgreSQL goes back in time. Redis and Azure Blob storage keep their
current contents: jobs still queued in Redis can refer to executions the
restore removed, and binary data that n8n 3.x wrote stays in the container.
Expect to lose the work done between the restore point and step 1.

A live test on AKS ran an earlier version of these steps, from this
module's chart `2.0.0` release (n8n `3.4.1`) back to `0.2.0` (chart
`1.16.0`, n8n `2.43.5`) on `examples/small`, and n8n 2.x came back with
the data from the restore point. A second run covered the `pg_dump` file
path, a failed step 3 apply, and `n8n_worker_keda_pause = true`. The
commands below read the namespace, the password, and the server FQDN
into shell variables once, in "Before you start", so they work for the
bundled examples and for a root that calls the module directly. This
runbook does not apply to `examples/infrastructure-only`, where
Terraform does not own the n8n release.

**Before you start:**

- Check that `kubectl` points at the cluster that runs this deployment
  (`kubectl config current-context`), and set the namespace and the
  server FQDN. The bundled examples output them as `namespace` and
  `postgres_fqdn`; a root that calls the module directly outputs
  `n8n_namespace` and `postgres_fqdn`. `examples/split-ingress` has no
  `postgres_fqdn` output: set `LIVE_FQDN` to the server's FQDN instead
  (`az postgres flexible-server show -g <resource group> -n <server name>
  --query fullyQualifiedDomainName -o tsv`).

  ```bash
  NS=$(terraform output -raw namespace)            # or n8n_namespace
  LIVE_FQDN=$(terraform output -raw postgres_fqdn)
  ```

- Read the PostgreSQL password from the Secret n8n uses. By default that
  is the module's `n8n-db-secret`, key `password`. With
  `postgres_password_secret_ref`, which `postgres_password_write_only =
  true` requires, set `PG_SECRET` and `PG_KEY` to its `name` and `key`
  instead:

  ```bash
  PG_SECRET=n8n-db-secret; PG_KEY=password
  PGPASS=$(kubectl -n "$NS" get secret "$PG_SECRET" \
    -o jsonpath="{.data.$PG_KEY}" | base64 -d)
  ```

- If you set `n8n_encryption_key_secret_ref`, check that your Secret still
  carries `N8N_HOST`, `N8N_PORT`, and `N8N_PROTOCOL` next to
  `N8N_ENCRYPTION_KEY` (see the caller-managed encryption Secret item in
  [Moving from chart 1.16.0 to 2.0.0](#moving-from-chart-1160-to-200)).
  Chart `1.x` reads all four through non-optional references. Without
  them, the step 3 pods stay in `CreateContainerConfigError` and `0.2.x`
  rolls the release back. When the rollback target is chart 2.0, n8n 3.x
  migrates the restored database again. This command lists the key names
  without the values:

  ```bash
  kubectl -n "$NS" get secret <secret name> \
    -o go-template='{{range $k, $v := .data}}{{$k}}{{"\n"}}{{end}}'
  ```

- If you set `n8n_worker_keda_pause = true`, write down the current
  worker count (`kubectl -n "$NS" get deploy n8n-worker -o
  jsonpath='{.spec.replicas}'`) and, if set, the value of
  `n8n_worker_keda_paused_replica_count`. Step 4 puts them back.

1. **Stop all n8n pods.** Executions in flight are interrupted, and
   webhooks fail until the rollback finishes, so plan a maintenance window.
   Pause the worker autoscaler first, otherwise KEDA scales the workers
   back up. The main and webhook-processor HorizontalPodAutoscalers do not
   scale a Deployment up from 0.

   ```bash
   kubectl -n "$NS" annotate scaledobject n8n-worker \
     autoscaling.keda.sh/paused-replicas=0 --overwrite
   kubectl -n "$NS" scale deployment/n8n-main deployment/n8n-webhook-processor \
     deployment/n8n-worker --replicas=0
   kubectl -n "$NS" wait --for=delete pod \
     -l app.kubernetes.io/name=n8n,app.kubernetes.io/instance=n8n --timeout=10m
   ```

   If `n8n_worker_keda_pause = true` already pauses the workers through
   the module, the ScaledObject carries `autoscaling.keda.sh/paused:
   "true"`. With `n8n_worker_keda_paused_replica_count` set, it also
   carries the chart's own `paused-replicas` annotation, which the
   `annotate` command overwrites with 0. Either way, step 4 needs one extra
   command (see there). `n8n_worker_pools` cannot run on this module
   version (see [Moving from chart 1.16.0 to 2.0.0](#moving-from-chart-1160-to-200)),
   so there are no pool ScaledObjects to pause.

   The `annotate` command can print two KEDA warnings, that
   `PollingInterval` and `CooldownPeriod` are configured but not relevant.
   They are harmless: a paused ScaledObject does not poll.

2. **Restore the database from before the upgrade.** An Azure Database for
   PostgreSQL Flexible Server restore never overwrites a server: a
   point-in-time restore, including one from an on-demand backup, always
   creates a **new** server. Restore to a temporary server, then copy only
   the n8n database back into the server the module manages, so the
   Terraform state, private DNS name, and Kubernetes Secrets keep pointing
   at the same server.

   Create the temporary server at the time you wrote down before the
   upgrade, in the same delegated subnet and private DNS zone so pods in
   the cluster can reach it. The restore took 6 to 8 minutes in testing.

   ```bash
   RG=<resource group of the server>; SERVER=<server name>
   read -r SUBNET DNS_ZONE <<<"$(az postgres flexible-server show -g "$RG" -n "$SERVER" \
     --query '[network.delegatedSubnetResourceId, network.privateDnsZoneArmResourceId]' \
     -o tsv | tr '\n' ' ')"
   az postgres flexible-server restore -g "$RG" -n "$SERVER-rollback" \
     --source-server "$SERVER" --restore-time <UTC time before the upgrade> \
     --subnet "$SUBNET" --private-dns-zone "$DNS_ZONE"
   ```

   The temporary server is a copy of the whole source server, but you copy
   back only the n8n database; other databases on the module-managed server
   are not copied back. Then, from a throwaway pod in the cluster, check the
   restored copy, dump it, check the dump, empty the live n8n database, and
   load the dump into it. In the commands below:

   - `<pg_version>` is the PostgreSQL major version the live server runs
     now (the `pg_version` input).
   - `<pg_admin_username>` is that input, `n8n` by default. The
     module-managed database is always `n8n`.
   - `PGPASS` is the password you read before you started.

   ```bash
   kubectl -n "$NS" run pg-rollback --rm -i --restart=Never \
     --image=postgres:<pg_version> \
     --env=PGPASSWORD="$PGPASS" \
     --env=PGUSER=<pg_admin_username> --env=PGSSLMODE=require --env=DB=n8n \
     --env=EXPECTED='<newest migration you wrote down>' \
     --env=LIVE="$LIVE_FQDN" \
     --env=RESTORED="$(az postgres flexible-server show -g "$RG" -n "$SERVER-rollback" \
       --query fullyQualifiedDomainName -o tsv)" \
     --command -- bash -ec '
       [ "$RESTORED" != "$LIVE" ] || exit 1
       Q="SELECT name FROM migrations ORDER BY timestamp DESC LIMIT 1"
       R=$(psql -h "$RESTORED" -d "$DB" -Atc "$Q"); echo "restored: $R"
       [ -n "$R" ] || exit 1
       if [ -n "$EXPECTED" ]; then
         [ "$R" = "$EXPECTED" ] || exit 1
       else
         L=$(psql -h "$LIVE" -d "$DB" -Atc "$Q"); echo "live: $L"
         [ -n "$L" ] && [ "$R" != "$L" ] || exit 1
       fi
       pg_dump -h "$RESTORED" -d "$DB" -Fc --no-owner --no-acl -f /tmp/n8n.dump
       pg_restore -f /dev/null /tmp/n8n.dump
       psql -h "$LIVE" -d "$DB" -c "DROP OWNED BY CURRENT_USER CASCADE"
       pg_restore -h "$LIVE" -d "$DB" --no-owner --no-acl --exit-on-error /tmp/n8n.dump'
   ```

   The script prints the newest n8n migration on the restored copy and
   stops when the two hosts are the same, when the restored copy has no
   migration, or when it differs from `EXPECTED`. If you did not write the
   migration down before the upgrade, set `EXPECTED=''`. The script then
   reads the live database's newest migration too and stops unless both
   are set and differ, because the live database ran the n8n 3.x
   migrations. That fallback does not catch a restore point in the middle
   of the n8n 3.x migrations, so pick the restore time with care. When you
   run this step again after a failed restore, set `EXPECTED` to the
   restored value the first run printed: the live database may no longer
   hold a migration to compare against.
   The script then writes the dump to the pod's disk and reads the whole
   archive back. If any check, the login, or the dump fails, the script
   stops before it changes the live database. For a large database, check that the node has enough free
   ephemeral storage for the dump. If the script fails after the
   `DROP OWNED BY` line, run this step again: the temporary server still
   holds the restored copy. `kubectl run` can print `couldn't attach to
   pod ... falling back to streaming logs`. That is harmless here: the
   script's output and exit code stay correct.

   `DROP OWNED BY` removes every object the login role owns in the n8n
   database, including the tables n8n 3.x added, which a plain restore
   over the existing schema would leave behind. n8n connects as that same
   role, so it owns every n8n table. Use this only when the n8n database
   and the login role are dedicated to n8n, which is the case on the
   module-managed server unless you added objects or grants yourself; if
   you are not sure, stop and restore with your database administrator's
   procedure. `DROP OWNED BY` also revokes privileges granted to that role, in the n8n
   database and on shared objects such as other databases (see the
   [PostgreSQL documentation](https://www.postgresql.org/docs/current/sql-drop-owned.html)),
   and `--no-acl` does not bring them back. If you granted the role extra
   privileges yourself, note them first and grant them again afterwards.
   The password is visible in the pod spec while the pod runs. Delete the
   temporary server once step 5 passes:
   `az postgres flexible-server delete -g "$RG" -n "$SERVER-rollback" --yes`.
   Without `--yes`, the command asks for confirmation, and without a
   terminal it fails and deletes nothing.

   **From a `pg_dump` file instead.** If you took a custom-format
   `pg_dump` before the upgrade, load it from a tools pod. Copy the file in
   with `kubectl cp`; do not stream a binary dump through `kubectl run`
   stdin or stdout, which can fall back to log streaming and corrupt it.
   The same commands should work for an external PostgreSQL server
   (`create_database = false`) that the cluster can reach, but this path
   has not been tested against one. Point `LIVE`, `PGUSER`, and `DB` at it
   (`postgres_external_host`, `postgres_external_username`,
   `postgres_external_database`), and add
   `--env=PGPORT=<postgres_external_port>` and
   `--env=PGSSLMODE=<postgres_external_ssl_mode>` in place of `require`.
   For `verify-ca` or `verify-full`, also copy the CA bundle into the pod
   (`kubectl -n "$NS" cp ca.pem pg-tools:/tmp/ca.pem`) and add
   `--env=PGSSLROOTCERT=/tmp/ca.pem`.

   `DROP OWNED BY ... CASCADE` drops every object the login role owns in
   the database, and objects that depend on them, and revokes the role's
   granted privileges as described above. As on the point-in-time path,
   use it only when the n8n database and the login role are dedicated to
   n8n; otherwise restore with your database administrator's procedure. Before you empty the database, check that the
   copied dump matches the local file (compare the checksum the pod prints
   with the local file's SHA-256), that the whole archive can be read, and
   that the ownership query returns no rows. These checks do not prove that
   the restore will succeed. If the query lists tables, stop: drop and
   recreate the n8n database or schema as their owner instead.

   ```bash
   kubectl -n "$NS" run pg-tools --restart=Never --image=postgres:<pg_version> \
     --env=PGPASSWORD="$PGPASS" \
     --env=PGUSER=<pg_admin_username> --env=PGSSLMODE=require --env=DB=n8n \
     --env=LIVE="$LIVE_FQDN" \
     --command -- sleep infinity
   kubectl -n "$NS" wait --for=condition=Ready pod/pg-tools --timeout=2m
   kubectl -n "$NS" cp n8n-pre-upgrade.dump pg-tools:/tmp/n8n.dump
   kubectl -n "$NS" exec pg-tools -- sha256sum /tmp/n8n.dump
   kubectl -n "$NS" exec pg-tools -- pg_restore -f /dev/null /tmp/n8n.dump
   kubectl -n "$NS" exec -i pg-tools -- \
     bash -c 'psql -v ON_ERROR_STOP=1 -h "$LIVE" -d "$DB"' <<'SQL'
   SELECT schemaname, tablename, tableowner FROM pg_tables
   WHERE schemaname NOT IN ('pg_catalog', 'information_schema')
     AND tableowner <> current_user;
   SQL
   ```

   Then empty the database and load the dump. If the restore fails, the
   dump is still in the pod: fix the cause and run this command again.

   ```bash
   kubectl -n "$NS" exec pg-tools -- bash -ec '
     psql -h "$LIVE" -d "$DB" -c "DROP OWNED BY CURRENT_USER CASCADE"
     pg_restore -h "$LIVE" -d "$DB" --no-owner --no-acl --exit-on-error /tmp/n8n.dump'
   ```

   Delete the pod once the restore succeeded:
   `kubectl -n "$NS" delete pod pg-tools`.

   To take that dump before the upgrade, start the same pod, run
   `pg_dump -h "$LIVE" -d "$DB" -Fc --no-owner --no-acl -f /tmp/n8n.dump`
   in it, and copy the file out with
   `kubectl -n "$NS" cp pg-tools:/tmp/n8n.dump n8n-pre-upgrade.dump`.
   Compare `sha256sum` on both sides. Unlike the point-in-time restore,
   this path needs no temporary server and took under a minute in testing.

3. **Apply the previous module version** with the same inputs as before the
   upgrade, including its `n8n_chart_version`. Remove every input that
   `0.2.x` does not have, such as `n8n_helm_atomic`,
   `n8n_task_runner_timeout`, `n8n_pruning_enabled`, and
   `create_kubernetes_resources` (see [`CHANGELOG.md`](../CHANGELOG.md));
   `terraform plan` names any you missed. The module there always ran
   `atomic = true`, sent no task-runner timeout override, and always
   pruned. On `0.2.x`, `n8n_execution_concurrency_limit` defaulted to
   `100`. To keep this release's `-1` behaviour after the rollback, set
   `n8n_execution_concurrency_limit = -1` explicitly before planning.

   Keep `pg_version` at the version the server runs now. `0.2.x` defaults
   it to `"16"`, and lowering it replaces the server with an empty one. If
   the server moved to 17 or 18 (see
   [Moving to the PostgreSQL 18 default](#moving-to-the-postgresql-18-default)),
   set `pg_version` to that version explicitly. Before you apply, confirm
   that the plan neither replaces any `azurerm_postgresql_flexible_server`
   nor changes its `version`.

   The plan shows the Helm release going back to the previous chart, plus
   any resources this release added or changed (in testing: the Helm
   release and the Ingress updated in place, and `n8n-env-secret`
   destroyed). The restore itself does not show in the plan. The Helm
   upgrade sets the main and webhook-processor replica counts again, so
   those pods start on the restored database. Webhook processors accept
   webhooks again from this point, but the workers stay at 0 until step 4,
   so new jobs wait in the queue until then.

   Because `0.2.x` always sets `atomic = true`, a failed Helm upgrade makes
   Helm roll the release back to the last revision that deployed. When
   that is the chart 2.0 revision, Helm starts n8n 3.x mains and webhook
   processors, which migrate the restored database again. A test that forced the apply to fail (an image tag that does not
   exist) showed exactly that: Helm recorded `Rollback to 2`, n8n 3.4.1
   mains started, and the restored database was back on the n8n 3.x schema
   within a minute. Raise `n8n_helm_timeout` for this apply if the cluster
   is slow to start pods.

   If the apply fails anyway, check what failed before you restore again.
   The newest entry in `helm -n "$NS" history n8n` shows whether Helm
   rolled back and to which chart, and the pod images show which n8n
   version started. The rollback target is chart 1.x if the original n8n
   3.x upgrade never deployed. A short-lived n8n 3.x pod may already have
   exited, so if n8n 3.x may have started at all, go back to step 1,
   repeat step 2 (copy from the temporary server again, or reload the dump
   file), and retry. The pause annotation survives the failed apply and
   Helm's rollback, so re-running step 1 is safe. The retry in the test then succeeded. If the Helm release
   deployed and a different resource failed, n8n 2.x already runs on the
   restored database: fix that resource and apply again without restoring.

4. **Resume the workers.** Remove the pause annotation; KEDA then scales
   the workers back to their configured minimum. A Helm upgrade does not
   remove an annotation added with `kubectl`, and Terraform does not see
   it, so the plan stays clean while the workers sit at 0. This step is
   required.

   ```bash
   kubectl -n "$NS" annotate scaledobject n8n-worker autoscaling.keda.sh/paused-replicas-
   ```

   This command can print the same two harmless KEDA warnings as step 1.

   If `n8n_worker_keda_pause = true` is set, removing the annotation is not
   enough: KEDA's `paused: "true"` holds the workers at their current
   count, which is now 0, and the plan stays clean.

   - With `n8n_worker_keda_paused_replica_count` set, put the value you
     wrote down back instead of removing the annotation. The chart owns
     that annotation, and Helm does not restore it until the value it
     renders changes:

     ```bash
     kubectl -n "$NS" annotate scaledobject n8n-worker \
       autoscaling.keda.sh/paused-replicas=<count> --overwrite
     ```

   - Without it, remove the annotation as above, then scale the workers
     back to the count you wrote down (the paused ScaledObject leaves the
     count alone), or set `n8n_worker_keda_pause = false` and apply:

     ```bash
     kubectl -n "$NS" scale deployment/n8n-worker --replicas=<worker count>
     ```

5. **Check the result.** The pods report the previous n8n version
   (`kubectl exec -n "$NS" <main-pod> -c n8n-main -- n8n --version`), and
   workflows, credentials and execution history match the state at the
   restore time. Credentials only decrypt with the encryption key that was
   in use when the backup was taken; the module keeps its key across
   upgrades, so this holds unless you changed `n8n_encryption_key` or the
   encryption Secret in between. Confirm the workers are back
   (`kubectl -n "$NS" get deploy n8n-worker`), then run `terraform plan`
   once more and expect no changes.

## Moving from chart 1.13.0 to 1.14.0

`helm_release.n8n` plans the `version` change plus the removal of the
module's own `N8N_AVAILABLE_BINARY_DATA_MODES` env entry (below), so every
n8n pod rolls once. The chart's own template changes render nothing
different for this module's configurations. The three upstream changes:

- **`WEBHOOK_URL` renamed to `N8N_WEBHOOK_URL`** in the chart ConfigMap and
  pod env (n8n-hosting #184). The chart emits it only from `webhook.url` or
  an enabled chart ingress; this module sets neither and already renders
  `N8N_WEBHOOK_URL` itself through `config.extraEnv`.
- **`N8N_AVAILABLE_BINARY_DATA_MODES` dropped from the chart's S3 block**
  (n8n-hosting #185). This module never enables `s3`. In the same change
  the module stops rendering the variable itself and replaces
  `n8n_available_binary_data_modes` with `azure_blob_retain_read_access`.
  n8n 2.x never read the variable, so the env removal changes no behavior,
  but it is a pod-template change: every n8n pod rolls once on this apply.
  Setting the old input now fails the plan with a migration message. If
  your list contained `azure` and both storage modes are `database`, set
  `azure_blob_retain_read_access = true` in the same change that deletes
  it; see [Binary data modes](./data-storage.md#binary-data-modes).
- **Values validation reports every failure in one render** (n8n-hosting
  #209). Only the error text changes when several checks fail at once.

The chart's `appVersion` moved to `2.41.4`. This was inert at the time,
when `n8n_image_tag` always set the image; with today's null default an
unpinned caller on this chart runs `2.41.4`.

## Moving from chart 1.11.0 to 1.13.0

This module has not been released with a `1.11.0` default, so this section
only applies to pre-release deployments (for example qualification stacks)
created before the bump, or to callers who pinned `n8n_chart_version` to an
older chart and now move to `1.13.0`. Chart `1.12.0` was never this
module's default; a deployment on `1.11.0` takes both releases in one step. `tests/scripts/chart-values-diff.sh 1.13.0`
shows only the new KEDA pause keys and the `image.tag` default; the two
changes that matter are in `templates/`, which is why the offline
`tests/scripts/check-n8n-chart.sh` renders the real chart rather than
diffing values.

**The chart's `image.tag` default moved from floating `stable` to its
`appVersion`.** This was inert at the time of this bump, when the module
always set `image.tag` from `n8n_image_tag`. Since `n8n_image_tag` defaults
to null, this is what lets a null tag count as a known version on charts
from `1.12.0` (see
[Moving to the chart-default image tag](#moving-to-the-chart-default-image-tag));
on `1.11.0` and older a null tag runs the floating `stable` tag, and the
plan warns.

**The first upgrade resets the worker count to 1, once.**
Chart `1.13.0` stops setting `spec.replicas` on the worker Deployment
wherever an autoscaler already owns the count (n8n-hosting #201), which is
true for every deployment from this module: `keda.enabled` is always on,
the worker `ScaledObject` always has two Redis queue-depth triggers, and
`n8n_worker_keda_min_replicas` is validated to at least 1. Because Helm
*removes* the field rather than changing it, Kubernetes applies its default
of 1 on that one `helm upgrade`. The target is always 1, not the configured
floor, and not the count KEDA had scaled to under load:

- Whenever the worker Deployment runs more than 1 replica at upgrade time,
  Kubernetes starts terminating the surplus pods. That includes a
  deployment sitting exactly at a floor above 1 (`examples/medium` runs a
  floor of 4, `examples/large` a floor of 20) and one KEDA has scaled up
  on queue depth.
- A terminated worker stops taking new jobs and waits for its running
  executions, but only up to its shutdown window: the chart's
  `redis.worker.timeout` (30 seconds by default, rendered as
  `N8N_GRACEFUL_SHUTDOWN_TIMEOUT`); `n8n_graceful_shutdown_timeout`
  overrides it. Setting the value through `n8n_extra_env`,
  `n8n_worker_extra_env`, or a worker pool's `extra_env` is rejected at
  plan time: the chart always renders it as a ConfigMap reference and
  `extraEnv` is appended after it, so a second entry with the same name
  would silently replace the chart's value. The pod is also bounded by
  `n8n_termination_grace_period`: the timeout plus `n8n_prestop_sleep`
  must stay below it. An explicit `n8n_graceful_shutdown_timeout` that does
  not fit fails validation; with the input unset, a chart default that does
  not fit only raises a plan-time warning. Executions still running after
  that can be interrupted.
- The HPA that KEDA manages behind the `ScaledObject`
  (`kubectl get hpa keda-hpa-n8n-worker -n <namespace>`) then restores the
  floor, and scales above it as queue demand requires. This is HPA-driven,
  not bounded by `keda.worker.pollingInterval`, which only sets how often
  KEDA refreshes the external metric. Measured on a live `examples/small`
  upgrade with a floor of 2: `2 -> 1 -> 2` in about 5 seconds, during the
  same rollout that moved worker pods onto the new pod template. Larger
  floors were not measured.
- A deployment at the default floor of 1 that has not scaled above 1 sees
  no change.

Raising the floor beforehand does not help, because the reset goes to 1
either way. For a deployment that runs more than 1 worker, upgrade in a
low-traffic window, pause or reduce incoming work and let running
executions finish before you apply, then confirm the worker count is back
at the floor (`kubectl get deploy n8n-worker -n <namespace>`) and check the
n8n execution list for interrupted runs. After the upgrade a Helm apply at
the floor no longer writes a static count back over KEDA's decision, which
is the point of the upstream fix.

**Main pods lose the task-runner sidecar.** From chart `1.12.0`
(n8n-hosting #179) the sidecar, its env, and the launcher ConfigMap mount
render on main only in standalone mode. This module always runs queue mode,
where n8n offloads manual executions to workers and starts no broker on
main, so the sidecar was idle there. Main pods roll once to drop the
container. `n8n_task_runner_*` resources now describe worker pods only, and
the advisory capacity check (`check.autoscaling_maxima_fit_aks_capacity`)
stops adding the sidecar request to the main ceiling for the verified
charts `1.12.0`, `1.13.0`, `1.14.0`, `1.15.0`, and `1.16.0` (`local.n8n_chart_has_worker_only_runners`);
any other `n8n_chart_version` keeps the conservative allowance. Verify
JavaScript and Python Code nodes through workers after the upgrade,
including manual executions from the editor.

**Webhook processors are unaffected.** Their autoscaler is this module's
own `kubernetes_horizontal_pod_autoscaler_v2` in `scaling.tf`, outside the
chart's KEDA/HPA model (`keda.webhookProcessor.enabled` and
`hpa.webhookProcessor.enabled` are never set), so the chart keeps rendering
`webhookProcessor.replicaCount` exactly as before.

**New inputs.** `n8n_worker_keda_pause` and
`n8n_worker_keda_paused_replica_count` expose the chart's
`keda.worker.pause` / `pausedReplicaCount` (n8n-hosting #177): pause holds
workers at their current count for a maintenance window, and a count of 0
scales them to zero while jobs wait in Redis. Pause applies to the
default worker Deployment only; `n8n_worker_pools` pools keep scaling on
their own queues. It needs `n8n_chart_version` `1.13.0` or later, and
`check.worker_keda_pause_requires_a_supported_chart` warns otherwise:
charts before `1.12.0` (including the `1.11.0`-based worker-pools preview)
ignore the key, and `1.12.0` still writes the worker's `spec.replicas` on
every Helm upgrade, overwriting the held count. The chart's matching
`keda.webhookProcessor.pause` is not exposed, because no webhook
`ScaledObject` exists here for the annotation to act on.

`queueMode.workerGroups` is still not in any numbered chart release, so
`n8n_worker_pools` callers stay on the `1.11.0`-based preview chart and
receive neither #201 nor #179 until a new preview build exists.

## Before bumping

1. Read the breaking-changes doc for every n8n major version you are
   crossing, not just the target: [n8n v2.0 breaking changes](https://docs.n8n.io/2-0-breaking-changes/),
   [n8n v3.0 breaking changes](https://docs.n8n.io/changelog/v30-breaking-changes).
2. Check whether the target n8n version needs a newer chart. If the chart's
   own `values.yaml` schema changed, `n8n_chart_version` needs bumping too,
   not just `n8n_image_tag`. `tests/scripts/chart-values-diff.sh <candidate>`
   diffs the pinned and candidate `values.yaml`; also diff `templates/`
   directly, since a values diff hides rendering changes such as #201 and
   #179 above.
3. On multi-main (`n8n_main_hpa_min_replicas > 1`, the default), any upgrade
   is a rolling restart of the main pods; see
   [`docs/troubleshooting.md`](./troubleshooting.md) for what a failed
   rollout leaves behind. On single-main, the `Recreate` strategy means the
   editor, REST API, and scheduled triggers are unavailable until the
   replacement main is Ready; plan a window (see
   [`docs/topology-maintenance.md`](./topology-maintenance.md)).
4. Take a PostgreSQL Flexible Server on-demand backup or equivalent
   external-database backup. A Helm rollback (by hand, or automatically with
   `n8n_helm_atomic = true`) restores Kubernetes objects, not database
   migrations.

## Bumping

1. Set `n8n_image_tag`, any required `n8n_chart_version`, and, when using a
   custom application tag, the matching `n8n_task_runner_image_tag`. With
   `n8n_image_tag = null`, the chart bump alone is the n8n upgrade.
2. `terraform plan` and review the diff and warnings. A chart-only bump
   plans as exactly one in-place change to `module.n8n.helm_release.n8n`.
3. `terraform apply`. Watch the main pods through the rollout:

   ```bash
   kubectl get pods -n <namespace> -l app.kubernetes.io/component=main -w
   ```

4. Confirm the version actually running matches what you set:

   ```bash
   kubectl exec -n <namespace> <main-pod> -c n8n-main -- n8n --version
   helm -n <namespace> list
   ```

5. Run `tests/scripts/smoke-test.sh` from the root you applied.

## Rolling back

Do not only restore the old tags. If the upgrade ran database migrations,
stop n8n and either run `n8n db:revert` on the current version once per
reversible migration or restore the pre-upgrade database. Check release
notes for irreversible migrations. Then restore the previous chart,
application, and task-runner tags and apply. See n8n's
[reverting an upgrade](https://docs.n8n.io/deploy/host-n8n/install-options/install-with-npm/#reverting-an-upgrade)
guidance. To stop n8n so nothing starts again during the restore, and
start it afterwards, follow step 1 (stop all n8n pods) and step 4 (resume
the workers) of [Rolling back to n8n 2.x](#rolling-back-to-n8n-2x). Those
two steps apply to any database restore. The restore and apply steps
there are specific to the n8n 3.0 rollback.

With the default `n8n_helm_atomic = false`, a failed upgrade leaves the
release `failed` rather than rolling back on its own: fix the cause and
apply again (watch for `Provider produced inconsistent result after apply`,
harmless once `helm history` shows the upgrade `deployed` — see
[`docs/troubleshooting.md`](./troubleshooting.md)), or roll it back by hand
with `helm rollback`. With `n8n_helm_atomic = true`, Helm rolls a failed
upgrade back on its own; if it is left in `pending-rollback`, unstick the
release with `helm rollback` before the next `terraform apply`.
