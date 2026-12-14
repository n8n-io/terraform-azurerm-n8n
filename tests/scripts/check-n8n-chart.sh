#!/usr/bin/env bash
# Render the module's actual helm_release.n8n.values against the pinned n8n Helm
# chart and assert on the manifests Helm produces. This is a regression check
# against the real module-to-chart mapping, not an independently maintained
# approximation: fixture values are exported from mocked Terraform plans.
#
# Requires `terraform init -backend=false` to have already run at the module
# root, plus `helm` and `jq` on PATH. No apply, cluster access, Azure credentials,
# or state persistence beyond a throwaway temp directory. Helm's
# built-in JSON-schema validation runs on every `helm template` call below
# (no flag needed to enable it; only `--skip-schema-validation` disables it,
# which this script never passes), so a fixture that violates the chart
# schema fails the corresponding `helm template` invocation.
#
# N8N_CHART_PATH=/path/to/chart renders against a local chart directory
# instead of pulling var.n8n_chart_version from the OCI registry. This is how
# the check runs against a chart that is not published yet (e.g. a chart 2.0
# candidate checked out from an open n8n-hosting pull request): the pinned
# default stays untouched and the registry pull is skipped entirely.
#
# Local usage:
#   terraform init -backend=false   # once, from the repo root
#   tests/scripts/check-n8n-chart.sh
#   N8N_CHART_PATH=/path/to/n8n-hosting/charts/n8n tests/scripts/check-n8n-chart.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

for tool in terraform helm jq; do
  command -v "$tool" >/dev/null || { echo "Required tool missing: $tool" >&2; exit 1; }
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Fixed, non-secret plan-time inputs. These satisfy every non-nullable
# required variable this root module declares; they carry no real Azure
# resource identifiers or credentials. Additional -var flags (e.g. a
# topology override) can be passed as extra arguments — they are appended
# after these fixed values, so they take precedence.
#
# hashicorp/kubernetes ~> 3.0 (port-aws-050-enhancements) prints a
# "Deprecated value used" warning on stdout for every console invocation
# that evaluates the root's kubernetes_namespace.n8n-backed output, even
# when -no-color is set and stderr is discarded. `tail -n 1` below keeps
# only the actual expression result (always the last output line) so a
# stray warning line never breaks `jq -er .`.
console() {
  terraform console -no-color -state="$tmp/terraform.tfstate" \
    -var='location=eastus' \
    -var='resource_group_name=n8ntest-rg' \
    -var='friendly_name_prefix=n8ntest' \
    -var='vnet_id=/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet' \
    -var='aks_subnet_id=/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/aks' \
    -var='postgres_subnet_id=/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/postgres' \
    -var='redis_subnet_id=/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/redis' \
    -var='appgw_subnet_id=/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/appgw' \
    -var='private_endpoint_subnet_id=/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/n8ntest-rg/providers/Microsoft.Network/virtualNetworks/n8ntest-vnet/subnets/pe' \
    -var='n8n_domain=n8n.test.example.com' \
    -var='app_gateway_tls_cert_secret_id=https://n8ntest-shared-kv.vault.azure.net/secrets/n8n-tls-cert/abc123' \
    -var='n8n_license_key=test-license-key-not-real' \
    "$@" | tail -n 1 | jq -er .
}

chart_version=$(console <<< 'var.n8n_chart_version')
if [[ -n "${N8N_CHART_PATH:-}" ]]; then
  [[ -f "${N8N_CHART_PATH}/Chart.yaml" ]] \
    || { echo "N8N_CHART_PATH=${N8N_CHART_PATH} has no Chart.yaml" >&2; exit 1; }
  chart_dir="$N8N_CHART_PATH"
  echo "== Using local n8n chart at ${chart_dir} (N8N_CHART_PATH; pinned version ${chart_version} not pulled) =="
else
  chart_dir="$tmp/n8n"
  echo "== Pulling n8n chart ${chart_version} =="
  helm pull "oci://ghcr.io/n8n-io/n8n-helm-chart/n8n" --version "$chart_version" --untar --untardir "$tmp"
fi

# local.n8n_chart_default_image_current (locals.tf) treats a null n8n_image_tag
# on an upstream numbered chart from 1.12.0 as meeting every n8n floor the
# module checks (2.19, 2.29, 2.30, 2.39). Prove that premise for the pinned
# chart: its appVersion must be a concrete version, not a floating tag such as
# stable, and at least 2.39.0. No exact version is pinned here, so a chart
# bump needs no edit to this script.
app_version=$(awk '/^appVersion:/ { gsub(/["\047]/, "", $2); print $2 }' "$chart_dir/Chart.yaml")
if [[ ! "$app_version" =~ ^([0-9]+)\.([0-9]+)\.[0-9]+$ ]]; then
  echo "FAIL: chart ${chart_version} appVersion \"${app_version}\" is not a plain major.minor.patch version, so a null n8n_image_tag would run an unverifiable tag; revisit local.n8n_chart_default_image_current" >&2
  exit 1
fi
if (( BASH_REMATCH[1] < 2 || (BASH_REMATCH[1] == 2 && BASH_REMATCH[2] < 39) )); then
  echo "FAIL: chart ${chart_version} appVersion ${app_version} is below 2.39.0, the highest n8n floor local.n8n_chart_default_image_current vouches for" >&2
  exit 1
fi
echo "PASS: chart ${chart_version} appVersion ${app_version} is a concrete version at or above 2.39.0"

# Chart 1.16.0 skips the single-main PDB (n8n-hosting #228) and adds the
# task-runner liveness probe (#223); the assertions for both branch on this.
IFS=. read -r chart_major chart_minor _ <<< "${chart_version%%-*}"
if (( chart_major > 1 || (chart_major == 1 && chart_minor >= 16) )); then
  chart_at_least_1_16=true
else
  chart_at_least_1_16=false
fi

# Worker pools (early alpha) render only on a chart that carries
# queueMode.workerGroups, which no numbered release does yet; the official
# preview build is the only public chart that exercises worker-pools.tf's
# real output. Keep this in step with the version examples/worker-pools
# documents and the worker_pools runs in tests/chart-values.tftest.hcl pin.
# preview_chart_major is read from the literal version string, before any
# pull, so an unqualified build (chart major < 2) or an N8N_CHART_PATH run
# (testing one local, not-yet-published chart offline) never triggers an
# unused network fetch that could fail CI for no benefit.
preview_chart_version="1.11.0-preview.workerpools.1"
preview_chart_major="${preview_chart_version%%.*}"
if [[ -n "${N8N_CHART_PATH:-}" ]]; then
  worker_pools_renderable=false
  echo "SKIP: worker pools preview chart pull (N8N_CHART_PATH is set; a local-chart run does not exercise worker-pools.tf)"
elif (( preview_chart_major >= 2 )); then
  worker_pools_renderable=true
  echo "== Pulling n8n preview chart ${preview_chart_version} (worker pools) =="
  mkdir -p "$tmp/preview"
  helm pull "oci://ghcr.io/n8n-io/n8n-helm-chart/n8n" --version "$preview_chart_version" --untar --untardir "$tmp/preview"
else
  worker_pools_renderable=false
  echo "SKIP: worker pools against chart ${preview_chart_version} (chart major ${preview_chart_major} predates chart 2.0's env model; this module no longer sends the chart 1.x config.extraEnv shape it would need)"
fi

# Export each fixture's exact planned Helm values. Secret references keep the
# values known; only the secret_env fixture feeds synthetic marker strings
# into sensitive inputs, to prove they never reach the rendered chart.
echo "== Planning module Helm values with mocked providers =="
if ! terraform test -no-color -json -verbose \
  -filter=tests/chart-values.tftest.hcl > "$tmp/terraform-test.jsonl"; then
  jq -r 'select(.type == "diagnostic") | "\(.diagnostic.severity): \(.diagnostic.summary)\n\(.diagnostic.detail // "")"' \
    "$tmp/terraform-test.jsonl" >&2
  exit 1
fi

jq -e 'select(.type == "test_summary") | .test_summary.status == "pass"' \
  "$tmp/terraform-test.jsonl" >/dev/null || {
  jq -r 'select(.type == "diagnostic") | "\(.diagnostic.severity): \(.diagnostic.summary)\n\(.diagnostic.detail // "")"' \
    "$tmp/terraform-test.jsonl" >&2
  exit 1
}

export_values() {
  local run="$1"
  local out="$2"
  jq -er --arg run "$run" '
    select(.type == "test_plan" and ."@testrun" == $run)
    | .test_plan.resource_changes[]
    | select(.address == "helm_release.n8n" or .address == "helm_release.n8n[0]")
    | .change.after.values[0]
  ' "$tmp/terraform-test.jsonl" > "$out"
}

render() {
  local values_file="$1"
  local out_prefix="$2"
  local template="$3"
  local dir="${4:-$chart_dir}"
  helm template n8n "$dir" -f "$values_file" \
    --show-only "templates/${template}.yaml" > "$tmp/${out_prefix}-${template}.yaml"
  console <<< "jsonencode(yamldecode(file(\"$tmp/${out_prefix}-${template}.yaml\")))" > "$tmp/${out_prefix}-${template}.json"
}

# One env ConfigMap per component (decision 0012) renders as several YAML
# documents from one `--show-only templates/configmap.yaml` call: shared
# (fullname, no suffix), plus main/worker/webhookProcessor/taskRunner
# (fullname with a component suffix) for whichever of those this fixture's
# topology renders. render() assumes one document per file, so this splits
# the multi-document output on its "---" separators and names each resulting
# file by the component its own ConfigMap's name identifies, not by a fixed
# position: the set and order of components a fixture renders depends on
# its topology (queueMode, webhookProcessor.enabled, taskRunners.enabled).
render_configmaps() {
  local values_file="$1"
  local out_prefix="$2"
  local dir="${3:-$chart_dir}"
  local raw="$tmp/${out_prefix}-configmap-raw.yaml"
  helm template n8n "$dir" -f "$values_file" \
    --show-only templates/configmap.yaml > "$raw"
  local doc_dir="$tmp/${out_prefix}-configmap-docs"
  mkdir -p "$doc_dir"
  awk -v dir="$doc_dir" '
    BEGIN { n = 0; file = dir "/0.yaml" }
    /^---$/ { n++; file = dir "/" n ".yaml"; next }
    { print > file }
  ' "$raw"
  local f json name component
  for f in "$doc_dir"/*.yaml; do
    [[ -s "$f" ]] || continue
    json=$(console <<< "jsonencode(yamldecode(file(\"$f\")))")
    name=$(echo "$json" | jq -r '.metadata.name')
    # Explicit mapping, not a catch-all: the chart names the shared
    # ConfigMap after the release alone ("n8n", matching the "helm template
    # n8n" calls throughout this script) and every other component by
    # appending a suffix. A name this does not recognize must fail loudly
    # here, not silently overwrite the shared file or surface later as a
    # cryptic jq "Could not open file" on a component whose file was never
    # written.
    case "$name" in
      n8n) component=shared ;;
      *-main) component=main ;;
      *-worker) component=worker ;;
      *-webhook-processor) component=webhookProcessor ;;
      *-task-runner) component=taskRunner ;;
      *) echo "FAIL: render_configmaps got an unrecognized ConfigMap name '${name}' from ${out_prefix}; map it to a component" >&2; exit 1 ;;
    esac
    echo "$json" > "$tmp/${out_prefix}-configmap-${component}.json"
  done
}

echo "== Rendering default multi-main values fixture =="
export_values multi_main "$tmp/multi-main-values.json"

echo "== Rendering single-main values fixture (minimum 1, a higher configured maximum) =="
export_values single_main "$tmp/single-main-values.json"

echo "== Rendering PostgreSQL runtime-tuning values fixture (all four timing overrides) =="
export_values pg_runtime "$tmp/pg-runtime-values.json"

echo "== Rendering PostgreSQL TLS CA values fixture (verify-full + postgres_ssl_ca_pem) =="
export_values ssl_ca "$tmp/ssl-ca-values.json"

echo "== Rendering Bull worker timing values fixture (all three timing overrides) =="
export_values worker_timing "$tmp/worker-timing-values.json"

echo "== Rendering execution save-policy values fixture (independent success/error policies, both booleans changed) =="
export_values save_policy "$tmp/save-policy-values.json"
export_values save_policy_inverse "$tmp/save-policy-inverse-values.json"

echo "== Rendering application heap ceiling values fixture =="
export_values heap "$tmp/heap-values.json"

echo "== Rendering caller-managed task-runner launcher configuration values fixture =="
export_values task_runner_config "$tmp/task-runner-config-values.json"

echo "== Rendering pod DNS configuration values fixture (nameservers, searches, and an ndots/edns0 option pair) =="
export_values dns "$tmp/dns-values.json"

echo "== Rendering split editor/webhook URL values fixture (n8n_webhook_url override) =="
export_values split_url "$tmp/split-url-values.json"

echo "== Rendering worker-only environment values fixture (n8n_worker_extra_env) =="
export_values worker_extra_env "$tmp/worker-extra-env-values.json"

echo "== Rendering worker pools values fixtures (unauthenticated and authenticated Redis) =="
export_values worker_pools "$tmp/worker-pools-values.json"
export_values worker_pools_authenticated "$tmp/worker-pools-auth-values.json"

echo "== Rendering paused worker autoscaling values fixture (pause with a zero hold count) =="
export_values worker_pause "$tmp/worker-pause-values.json"

echo "== Rendering offline license activation values fixture (N8N_LICENSE_CERT) =="
export_values license_cert "$tmp/license-cert-values.json"

echo "== Rendering task-runner timeout and pruning-off values fixture (issue #97) =="
export_values runner_timeout_and_pruning "$tmp/runner-timeout-pruning-values.json"

echo "== Rendering worker concurrency values fixtures (issue #111) =="
export_values worker_concurrency "$tmp/worker-concurrency-values.json"
export_values production_limit "$tmp/production-limit-values.json"

echo "== Rendering credential-bearing environment values fixture (n8n-env-secret) =="
export_values secret_env "$tmp/secret-env-values.json"

for template in deployment-main deployment-worker deployment-webhook-processor hpa-main pdb scaledobject-worker; do
  render "$tmp/multi-main-values.json" multi-main "$template"
done
render_configmaps "$tmp/multi-main-values.json" multi-main

# pdb.yaml is omitted entirely once this is: one main pod, no HPA floor
# above 1 (chart decision 0004, unrelated to the env-map restructuring;
# landed alongside it). `helm template --show-only` errors when a named
# template renders nothing at all, so it is asserted on below against the
# full single-main render instead of through render().
for template in deployment-main hpa-main; do
  render "$tmp/single-main-values.json" single-main "$template"
done
helm template n8n "$chart_dir" -f "$tmp/single-main-values.json" > "$tmp/single-main-full.yaml"

# Env values the module sets through the chart's native config (database,
# executions, redis.worker, heap, URLs, ...) and through env.<component>
# maps land in ConfigMaps now, not in these three containers' own `env:`
# lists (decision 0012); render_configmaps replaces the deployment renders
# below for fixtures whose assertions are only about those values. A
# fixture that also has a deployment-level assertion (volumes, resources,
# strategy) still renders the deployment templates it needs.
render_configmaps "$tmp/pg-runtime-values.json" pg-runtime

for template in deployment-main deployment-worker deployment-webhook-processor; do
  render "$tmp/ssl-ca-values.json" ssl-ca "$template"
done
render_configmaps "$tmp/ssl-ca-values.json" ssl-ca

render_configmaps "$tmp/worker-timing-values.json" worker-timing

render_configmaps "$tmp/save-policy-values.json" save-policy
render_configmaps "$tmp/save-policy-inverse-values.json" save-policy-inverse

for template in deployment-main deployment-worker deployment-webhook-processor; do
  render "$tmp/heap-values.json" heap "$template"
done
render_configmaps "$tmp/heap-values.json" heap

for template in deployment-main deployment-worker deployment-webhook-processor; do
  render "$tmp/task-runner-config-values.json" task-runner-config "$template"
done

for template in deployment-main deployment-worker deployment-webhook-processor; do
  render "$tmp/dns-values.json" dns "$template"
done

render_configmaps "$tmp/split-url-values.json" split-url

render_configmaps "$tmp/worker-extra-env-values.json" worker-extra-env

render "$tmp/worker-pause-values.json" worker-pause scaledobject-worker

for template in deployment-main deployment-worker deployment-webhook-processor; do
  render "$tmp/license-cert-values.json" license-cert "$template"
done

render_configmaps "$tmp/runner-timeout-pruning-values.json" runner-timeout-pruning

for template in deployment-main deployment-worker deployment-webhook-processor; do
  render "$tmp/secret-env-values.json" secret-env "$template"
done
helm template n8n "$chart_dir" -f "$tmp/secret-env-values.json" > "$tmp/secret-env-full.yaml"

if [[ "$worker_pools_renderable" == true ]]; then
  # Against the preview chart: Helm's schema validation runs on every one of
  # these calls, so a values shape the workerGroups schema rejects (for example
  # an empty authenticationRef.name) fails here, not at apply.
  for template in deployment-worker-group scaledobject-worker-group scaledobject-worker deployment-main; do
    render "$tmp/worker-pools-values.json" worker-pools "$template" "$tmp/preview/n8n"
    render "$tmp/worker-pools-auth-values.json" worker-pools-auth "$template" "$tmp/preview/n8n"
  done
fi

main_min=$(console <<< 'var.n8n_main_hpa_min_replicas')
main_max=$(console <<< 'var.n8n_main_hpa_max_replicas')
main_cpu=$(console <<< 'var.n8n_main_hpa_cpu_threshold')
worker_min=$(console <<< 'var.n8n_worker_keda_min_replicas')
worker_max=$(console <<< 'var.n8n_worker_keda_max_replicas')
worker_jobs=$(console <<< 'var.n8n_worker_keda_jobs_per_replica')
webhook_min=$(console <<< 'var.n8n_webhook_hpa_min_replicas')
domain=$(console <<< 'var.n8n_domain')

echo "== Verify topology manifests (default multi-main) =="

jq -e --argjson n "$main_min" '.spec.replicas == $n' "$tmp/multi-main-deployment-main.json" >/dev/null \
  || { echo "FAIL: deployment-main.spec.replicas != n8n_main_hpa_min_replicas" >&2; exit 1; }

jq -e '(.spec | has("strategy")) | not' "$tmp/multi-main-deployment-main.json" >/dev/null \
  || { echo "FAIL: deployment-main unexpectedly overrides .spec.strategy in the default multi-main configuration" >&2; exit 1; }

for template in deployment-worker deployment-webhook-processor; do
  jq -e '(.spec | has("strategy")) | not' "$tmp/multi-main-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} unexpectedly overrides .spec.strategy" >&2; exit 1; }
done

# Chart >= 1.13.0 (#201) leaves spec.replicas off the worker Deployment once a
# KEDA ScaledObject renders for it, which this module's configuration always
# does; the ScaledObject's minReplicaCount (asserted below) is the floor.
jq -e '(.spec | has("replicas")) | not' "$tmp/multi-main-deployment-worker.json" >/dev/null \
  || { echo "FAIL: deployment-worker must leave .spec.replicas to KEDA (chart 1.13.0 omits it once the worker ScaledObject renders)" >&2; exit 1; }

jq -e --argjson n "$webhook_min" '.spec.replicas == $n' "$tmp/multi-main-deployment-webhook-processor.json" >/dev/null \
  || { echo "FAIL: deployment-webhook-processor.spec.replicas != n8n_webhook_hpa_min_replicas" >&2; exit 1; }

# The default fixture leaves n8n_image_tag null: the module must send no
# image.tag or taskRunners.image.tag, and the chart must fall back to its
# appVersion on every n8n container and on the worker's runner sidecar.
image_values=$(console <<< "jsonencode({ image = yamldecode(file(\"$tmp/multi-main-values.json\")).image, runners = yamldecode(file(\"$tmp/multi-main-values.json\")).taskRunners.image })")
jq -e '(.image | has("tag") | not) and (.runners | has("tag") | not)' <<< "$image_values" >/dev/null \
  || { echo "FAIL: the default fixture (n8n_image_tag null) must not send image.tag or taskRunners.image.tag, got ${image_values}" >&2; exit 1; }
for template in deployment-main deployment-worker deployment-webhook-processor; do
  jq -e --arg image "docker.n8n.io/n8nio/n8n:${app_version}" '
    [.spec.template.spec.containers[] | select(.name != "task-runner") | .image] | (length > 0 and all(. == $image))
  ' "$tmp/multi-main-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} must run docker.n8n.io/n8nio/n8n:${app_version} (the chart appVersion) with n8n_image_tag null" >&2; exit 1; }
done
jq -e --arg image "n8nio/runners:${app_version}" '
  [.spec.template.spec.containers[] | select(.name == "task-runner") | .image] == [$image]
' "$tmp/multi-main-deployment-worker.json" >/dev/null \
  || { echo "FAIL: the worker's task-runner sidecar must run n8nio/runners:${app_version} (the chart appVersion) with n8n_image_tag null" >&2; exit 1; }
echo "PASS: with n8n_image_tag null the n8n and runner images follow the chart appVersion ${app_version}"

jq -e --argjson mn "$main_min" --argjson mx "$main_max" --argjson cpu "$main_cpu" \
  '.spec.minReplicas == $mn and .spec.maxReplicas == $mx and (.spec.metrics[0].resource.target.averageUtilization == $cpu)' \
  "$tmp/multi-main-hpa-main.json" >/dev/null \
  || { echo "FAIL: hpa-main bounds/threshold do not match n8n_main_hpa_* variables" >&2; exit 1; }

jq -e '.spec.minAvailable == 1 and .spec.selector.matchLabels["app.kubernetes.io/component"] == "main"' \
  "$tmp/multi-main-pdb.json" >/dev/null \
  || { echo "FAIL: main PDB minAvailable/selector do not match multi-main (minAvailable = 1)" >&2; exit 1; }

jq -e --argjson mn "$worker_min" --argjson mx "$worker_max" --argjson jobs "$worker_jobs" '
  .spec.minReplicaCount == $mn
  and .spec.maxReplicaCount == $mx
  and ([.spec.triggers[].metadata.listName] | sort) == ["bull:jobs:active", "bull:jobs:wait"]
  and (.spec.triggers | all(.metadata.listLength == ($jobs | tostring)))
' "$tmp/multi-main-scaledobject-worker.json" >/dev/null \
  || { echo "FAIL: worker ScaledObject bounds/triggers do not match n8n_worker_keda_* variables" >&2; exit 1; }

# Default fixture: pause inputs at their defaults must add no annotations at
# all (the chart writes the key only when there is something to put in it),
# and pausedReplicaCount: null must pass the typed keda schema.
jq -e '(.metadata.annotations // {}) | to_entries | map(select(.key | startswith("autoscaling.keda.sh/paused"))) | length == 0' \
  "$tmp/multi-main-scaledobject-worker.json" >/dev/null \
  || { echo "FAIL: worker ScaledObject carries a KEDA pause annotation in the default fixture (n8n_worker_keda_pause false)" >&2; exit 1; }

jq -e '
  .metadata.annotations["autoscaling.keda.sh/paused"] == "true"
  and .metadata.annotations["autoscaling.keda.sh/paused-replicas"] == "0"
' "$tmp/worker-pause-scaledobject-worker.json" >/dev/null \
  || { echo "FAIL: worker ScaledObject must carry autoscaling.keda.sh/paused=true and paused-replicas=0 when n8n_worker_keda_pause is true with a zero hold count" >&2; exit 1; }

echo "PASS: deployment families, main HPA/PDB, and worker KEDA match the module's variables"

echo "== Verify topology manifests (single-main, minimum 1, configured maximum 20) =="

jq -e '.spec.replicas == 1' "$tmp/single-main-deployment-main.json" >/dev/null \
  || { echo "FAIL: single-main deployment-main.spec.replicas must be 1" >&2; exit 1; }

# Chart 2.0 renders rollingUpdate as a literal null key (previous chart
# lines omitted the key entirely for a Recreate strategy); both mean
# "no rolling-update configuration", so accept either shape.
jq -e '.spec.strategy.type == "Recreate" and ((.spec.strategy.rollingUpdate // null) == null)' \
  "$tmp/single-main-deployment-main.json" >/dev/null \
  || { echo "FAIL: single-main deployment-main must use Recreate without a rollingUpdate configuration" >&2; exit 1; }

jq -e '.spec.minReplicas == 1 and .spec.maxReplicas == 1' "$tmp/single-main-hpa-main.json" >/dev/null \
  || { echo "FAIL: single-main hpa-main must clamp to 1/1 regardless of the configured maximum of 20" >&2; exit 1; }

# Chart decision 0004: the main PDB renders only once main can run more
# than one pod (replicaCount or hpa.main.minReplicas above 1). Single-main
# clamps both to 1, so the chart now omits the PDB entirely rather than
# rendering minAvailable = 0; the module's pdb.minAvailable = 0 (for a
# chart that still gates only on pdb.enabled) never reaches a cluster.
# single-main-full.yaml is raw multi-document YAML (not one JSON object),
# so this checks the rendered text directly rather than through jq.
grep -q "^kind: PodDisruptionBudget$" "$tmp/single-main-full.yaml" \
  && { echo "FAIL: single-main must render no PodDisruptionBudget (chart decision 0004: one main pod, no HPA floor above 1)" >&2; exit 1; }

echo "PASS: single-main passes chart schema validation with one main, HPA 1/1, Recreate, and no PodDisruptionBudget"

echo "== Verify runtime manifests (execution save policy, URL naming) =="

# executions.data.* (chart-native) reaches the main and worker ConfigMaps;
# the chart omits it for the webhook-processor role, so env.webhookProcessor
# (module-set) carries the same four keys there. All three now land in a
# ConfigMap the container loads with envFrom, not its own env list
# (decision 0012).
for fixture in multi-main save-policy save-policy-inverse; do
  case "$fixture" in
    multi-main)          success=all  error=all  progress=false manual=true ;;
    save-policy)         success=none error=all  progress=true  manual=false ;;
    save-policy-inverse) success=all  error=none progress=false manual=true ;;
  esac
  for component in main worker webhookProcessor; do
    f="$tmp/${fixture}-configmap-${component}.json"
    [[ -e "$f" ]] \
      || { echo "FAIL: ${fixture} ${component} ConfigMap file missing (${f}); render_configmaps did not produce it" >&2; exit 1; }
    jq -e --arg success "$success" --arg error "$error" --arg progress "$progress" --arg manual "$manual" '
      .data.EXECUTIONS_DATA_SAVE_ON_SUCCESS == $success
      and .data.EXECUTIONS_DATA_SAVE_ON_ERROR == $error
      and .data.EXECUTIONS_DATA_SAVE_ON_PROGRESS == $progress
      and .data.EXECUTIONS_DATA_SAVE_MANUAL_EXECUTIONS == $manual
    ' "$f" >/dev/null \
      || { echo "FAIL: ${fixture} ${component} ConfigMap must carry the expected execution save-policy values" >&2; exit 1; }
  done
done

# N8N_WEBHOOK_URL and N8N_EDITOR_BASE_URL are chart-native as of chart 2.0
# (rendered from webhook.url/editor.url into the shared ConfigMap; the
# chart's Secret no longer carries N8N_HOST/N8N_PROTOCOL to build a fallback
# from), so one shared-ConfigMap check replaces the old per-container scan.
jq -e --arg url "https://${domain}" '
  .data.N8N_WEBHOOK_URL == $url
  and .data.N8N_EDITOR_BASE_URL == $url
  and (.data | has("WEBHOOK_URL") | not)
' "$tmp/multi-main-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the shared ConfigMap is missing the current N8N_WEBHOOK_URL/N8N_EDITOR_BASE_URL values, or unexpectedly carries the deprecated WEBHOOK_URL alias" >&2; exit 1; }

echo "PASS: execution save-policy values and current URL naming are correct in every applicable ConfigMap"

echo "== Verify split editor/webhook URL manifests (n8n_webhook_url override) =="

jq -e --arg editor "https://${domain}" '
  .data.N8N_EDITOR_BASE_URL == $editor
  and .data.N8N_WEBHOOK_URL == "https://hooks.test.example.com:8443/n8n/"
' "$tmp/split-url-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the shared ConfigMap must keep N8N_EDITOR_BASE_URL on n8n_domain and N8N_WEBHOOK_URL on the caller-supplied override" >&2; exit 1; }

echo "PASS: split editor/webhook URL override renders in the shared ConfigMap without a duplicate chart URL"

echo "== Verify PostgreSQL runtime-tuning manifests (connection/ping timing) =="

jq -e '
  .data.DB_POSTGRESDB_CONNECTION_TIMEOUT == "45000"
  and .data.DB_PING_TIMEOUT_MS == "15000"
  and .data.DB_PING_INTERVAL_SECONDS == "5"
  and .data.DB_PING_MAX_FAILURES_BEFORE_RECOVERY == "6"
' "$tmp/pg-runtime-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the shared ConfigMap is missing one or more PostgreSQL runtime-tuning values" >&2; exit 1; }

jq -e '
  (.data | has("DB_POSTGRESDB_CONNECTION_TIMEOUT") | not)
  and (.data | has("DB_PING_TIMEOUT_MS") | not)
' "$tmp/multi-main-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the default fixture (all four inputs null) unexpectedly renders PostgreSQL runtime-tuning values" >&2; exit 1; }

echo "PASS: PostgreSQL connection/ping timing renders in the shared ConfigMap and is omitted by default"

echo "== Verify PostgreSQL TLS CA manifests (DB_POSTGRESDB_SSL_ENABLED / DB_POSTGRESDB_SSL_CA) =="

# Chart 2.0 fixed the upstream bug this fixture used to catch
# (n8n-io/n8n-hosting#175): DB_POSTGRESDB_SSL_ENABLED is now chart-native,
# rendered directly from database.ssl.enabled into the shared ConfigMap, so
# the module's former config.extraEnv workaround for it is gone (locals.tf).
jq -e '.data.DB_POSTGRESDB_SSL_ENABLED == "true"' "$tmp/ssl-ca-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the shared ConfigMap must carry DB_POSTGRESDB_SSL_ENABLED=true when the effective ssl_mode is not disable" >&2; exit 1; }

# The CA is delivered through the chart-native database.ssl.ca value, so it
# lives in the chart's own shared ConfigMap: a Helm rollback restores it and
# the chart's checksum/config annotation rolls the pods when it changes. n8n
# reads DB_POSTGRESDB_SSL_CA as PEM content, so the ConfigMap must carry the
# certificate text itself (trimmed by the module), not a file path.
jq -e '.data.DB_POSTGRESDB_SSL_CA == "-----BEGIN CERTIFICATE-----\nMIIFake\n-----END CERTIFICATE-----"' \
  "$tmp/ssl-ca-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the shared ConfigMap must carry the trimmed PEM content as DB_POSTGRESDB_SSL_CA" >&2; exit 1; }

jq -e '.data | has("DB_POSTGRESDB_SSL_CA") | not' \
  "$tmp/multi-main-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the default fixture (no postgres_ssl_ca_pem) must not render DB_POSTGRESDB_SSL_CA" >&2; exit 1; }

for template in deployment-main deployment-worker deployment-webhook-processor; do
  jq -e '
    ([.spec.template.spec.containers[0].env[]? | select(.name == "DB_POSTGRESDB_SSL_CA_FILE")] | length == 0)
    and ([.spec.template.spec.volumes[]? | select(.name == "postgres-ssl-ca")] | length == 0)
  ' "$tmp/ssl-ca-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} must not carry a module-managed CA file, volume, or DB_POSTGRESDB_SSL_CA_FILE" >&2; exit 1; }

  # A CA change must roll the pods through the chart's own config checksum.
  jq -e '
    .spec.template.metadata.annotations["checksum/config"] // "" | test("^[0-9a-f]{64}$")
  ' "$tmp/ssl-ca-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} must carry the chart checksum/config pod annotation" >&2; exit 1; }
done

echo "PASS: DB_POSTGRESDB_SSL_ENABLED renders in the shared ConfigMap and postgres_ssl_ca_pem reaches n8n as PEM content there"

echo "== Verify Bull worker timing manifests (lock duration/renewal/stalled interval/graceful shutdown timeout) =="

jq -e '
  .data.QUEUE_WORKER_LOCK_DURATION == "90000"
  and .data.QUEUE_WORKER_LOCK_RENEW_TIME == "15000"
  and .data.QUEUE_WORKER_STALLED_INTERVAL == "45000"
  and .data.N8N_GRACEFUL_SHUTDOWN_TIMEOUT == "45"
' "$tmp/worker-timing-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the shared ConfigMap is missing one or more Bull worker timing overrides" >&2; exit 1; }

jq -e '
  .data.QUEUE_WORKER_LOCK_DURATION == "60000"
  and .data.QUEUE_WORKER_LOCK_RENEW_TIME == "10000"
  and .data.QUEUE_WORKER_STALLED_INTERVAL == "30000"
' "$tmp/multi-main-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the default fixture (all worker timing inputs null) must retain the chart's own pinned defaults (60000/10000/30000 ms) unchanged" >&2; exit 1; }

# check.graceful_shutdown_fits_grace_period compares against
# local.n8n_chart_default_graceful_shutdown_timeout when the input is null, so
# the rendered chart default must equal that local. A chart bump that moves
# the default fails here until the local is updated.
expected_shutdown_default=$(console <<< 'local.n8n_chart_default_graceful_shutdown_timeout')
jq -e --arg expected "$expected_shutdown_default" '.data.N8N_GRACEFUL_SHUTDOWN_TIMEOUT == $expected' \
  "$tmp/multi-main-configmap-shared.json" >/dev/null \
  || { echo "FAIL: chart ${chart_version} renders N8N_GRACEFUL_SHUTDOWN_TIMEOUT=$(jq -r '.data.N8N_GRACEFUL_SHUTDOWN_TIMEOUT' "$tmp/multi-main-configmap-shared.json") by default, but local.n8n_chart_default_graceful_shutdown_timeout is ${expected_shutdown_default}; update the local" >&2; exit 1; }

# QUEUE_WORKER_MAX_STALLED_COUNT: n8n has ignored it since n8n 2.0 (the
# chart's own UPGRADING.md says to remove it), and chart 2.0 stopped
# rendering it entirely, so there is no chart-native default left to
# protect from an accidental module override here.

echo "PASS: Bull worker timing overrides render exactly once in the shared ConfigMap, and the default fixture keeps the chart's own pinned defaults"

echo "== Verify application heap ceiling manifests (NODE_OPTIONS) =="

jq -e '.data.NODE_OPTIONS == "--max-old-space-size=768"' "$tmp/heap-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the shared ConfigMap must carry NODE_OPTIONS=--max-old-space-size=768 when n8n_node_max_old_space_size_mb is set" >&2; exit 1; }

for template in deployment-main deployment-worker deployment-webhook-processor; do
  jq -e '.spec.template.spec.containers[0].resources == '"$(jq -c '.spec.template.spec.containers[0].resources' "$tmp/multi-main-${template}.json")"'' \
    "$tmp/heap-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} container resource limits/requests must stay unchanged when the heap ceiling is set" >&2; exit 1; }
done

jq -e '.data | has("NODE_OPTIONS") | not' "$tmp/multi-main-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the default fixture (n8n_node_max_old_space_size_mb null) unexpectedly renders NODE_OPTIONS" >&2; exit 1; }

echo "PASS: the application heap ceiling renders exactly once in the shared ConfigMap without changing container resources, and is omitted by default"

echo "== Verify caller-managed task-runner launcher configuration manifests (customConfig mount) =="

# Chart 1.12.0 and later (n8n-hosting #179) render the task-runner sidecar on
# main only in standalone mode; this module always runs queue mode, so only
# the worker carries the sidecar and the launcher mount. Unaffected by
# decision 0012: this is a volume/volumeMount, not an environment value.
jq -e '
  (.spec.template.spec.containers | map(select(.name == "task-runner"))[0].volumeMounts | map(select(.name == "task-runner-config"))[0])
  == {"name": "task-runner-config", "mountPath": "/etc/n8n-task-runners.json", "subPath": "n8n-task-runners.json", "readOnly": true}
' "$tmp/task-runner-config-deployment-worker.json" >/dev/null \
  || { echo "FAIL: deployment-worker task-runner sidecar must mount the caller-managed ConfigMap key at /etc/n8n-task-runners.json using subPath" >&2; exit 1; }

jq -e '
  [.spec.template.spec.volumes[] | select(.name == "task-runner-config")][0].configMap.name == "n8n-task-runner-launcher"
' "$tmp/task-runner-config-deployment-worker.json" >/dev/null \
  || { echo "FAIL: deployment-worker pod volumes must reference the caller-supplied ConfigMap name for task-runner-config" >&2; exit 1; }

for template in deployment-main deployment-webhook-processor; do
  jq -e '
    ([.spec.template.spec.containers[] | select(.name == "task-runner")] | length == 0)
    and ([.spec.template.spec.volumes[]? | select(.name == "task-runner-config")] | length == 0)
  ' "$tmp/task-runner-config-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} must gain no task-runner sidecar or launcher mount (chart >= 1.12.0 renders the main sidecar only in standalone mode)" >&2; exit 1; }
done

for template in deployment-main deployment-worker deployment-webhook-processor; do
  jq -e '
    (.spec.template.spec.containers | map(select(.name == "task-runner"))[0].volumeMounts // []) | map(select(.name == "task-runner-config")) | length == 0
  ' "$tmp/multi-main-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} unexpectedly mounts a task-runner-config volume in the default fixture (n8n_task_runner_custom_config null)" >&2; exit 1; }
done

# Chart 1.16.0 (n8n-hosting #223) probes the launcher's /healthz on port 5680,
# or on N8N_RUNNERS_LAUNCHER_HEALTH_CHECK_PORT from taskRunners.extraEnv, which
# this module never sets. A caller-managed launcher file cannot move that port
# (the launcher reads it from the environment only), so both fixtures must
# carry the same probe.
if [[ "$chart_at_least_1_16" == true ]]; then
  for fixture in multi-main task-runner-config; do
    jq -e '
      [.spec.template.spec.containers[] | select(.name == "task-runner") | .livenessProbe.httpGet]
      == [{"path": "/healthz", "port": 5680}]
    ' "$tmp/${fixture}-deployment-worker.json" >/dev/null \
      || { echo "FAIL: ${fixture} worker task-runner sidecar must carry the chart's launcher liveness probe on /healthz:5680" >&2; exit 1; }
  done
  echo "PASS: the worker task-runner sidecar carries the chart's launcher liveness probe on /healthz:5680"
fi

echo "PASS: caller-managed task-runner launcher configuration mounts on the worker sidecar only, with an exact file path and subPath, and is omitted by default"

echo "== Verify pod DNS configuration manifests (dnsConfig) =="

for template in deployment-main deployment-worker deployment-webhook-processor; do
  jq -e '
    .spec.template.spec.dnsConfig == {
      "nameservers": ["10.0.0.10"],
      "searches": ["svc.cluster.local"],
      "options": [{"name": "ndots", "value": "1"}, {"name": "edns0"}]
    }
  ' "$tmp/dns-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} dnsConfig does not match the caller-supplied nameservers/searches/options, or carries a null field" >&2; exit 1; }
done

for template in deployment-main deployment-worker deployment-webhook-processor; do
  jq -e '(.spec.template.spec | has("dnsConfig")) | not' "$tmp/multi-main-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} unexpectedly renders a dnsConfig block in the default fixture (n8n_dns_config null)" >&2; exit 1; }
done

echo "PASS: pod DNS configuration is identical on all three pod families with no null fields, and is omitted by default"

echo "== Verify worker-only environment manifests (env.worker) =="

jq -e '.data.N8N_WORKER_ONLY_SETTING == "worker-only"' "$tmp/worker-extra-env-configmap-worker.json" >/dev/null \
  || { echo "FAIL: the worker ConfigMap must carry N8N_WORKER_ONLY_SETTING from n8n_worker_extra_env" >&2; exit 1; }

for component in shared main webhookProcessor; do
  f="$tmp/worker-extra-env-configmap-${component}.json"
  [[ -e "$f" ]] || continue
  jq -e '.data | has("N8N_WORKER_ONLY_SETTING") | not' "$f" >/dev/null \
    || { echo "FAIL: the ${component} ConfigMap must not receive n8n_worker_extra_env entries (worker-only)" >&2; exit 1; }
done

jq -e '.data | has("N8N_WORKER_ONLY_SETTING") | not' "$tmp/multi-main-configmap-worker.json" >/dev/null \
  || { echo "FAIL: the worker ConfigMap unexpectedly renders a worker-only entry in the default fixture (n8n_worker_extra_env empty)" >&2; exit 1; }

echo "PASS: n8n_worker_extra_env renders in the worker ConfigMap only, and is omitted by default"

if [[ "$worker_pools_renderable" == true ]]; then
  echo "== Verify worker pools manifests against the preview chart (${preview_chart_version}) =="

  # One pool Deployment, labelled and carrying N8N_WORKER_POOL_NAME, and the
  # mains carrying N8N_WORKER_POOLS_ENABLED.
  jq -e '
    .metadata.name == "n8n-worker-gpu"
    and .metadata.labels["n8n.io/worker-pool"] == "gpu"
    and .metadata.labels["app.kubernetes.io/component"] == "worker-group"
    and ([.spec.template.spec.containers[0].env[] | select(.name == "N8N_WORKER_POOL_NAME")] | length == 1 and .[0].value == "gpu")
    and ([.spec.template.spec.containers[0].env[] | select(.name == "N8N_WORKER_POOLS_ENABLED")] | length == 1 and .[0].value == "true")
  ' "$tmp/worker-pools-deployment-worker-group.json" >/dev/null \
    || { echo "FAIL: the preview chart must render one n8n-worker-gpu Deployment labelled worker-group/n8n.io/worker-pool=gpu with N8N_WORKER_POOL_NAME=gpu and N8N_WORKER_POOLS_ENABLED=true" >&2; exit 1; }

  jq -e '
    [.spec.template.spec.containers[0].env[] | select(.name == "N8N_WORKER_POOLS_ENABLED")] | length == 1 and .[0].value == "true"
  ' "$tmp/worker-pools-deployment-main.json" >/dev/null \
    || { echo "FAIL: main pods must carry N8N_WORKER_POOLS_ENABLED=true while pools are declared" >&2; exit 1; }

  # Pool ScaledObject on the unauthenticated external Redis path: the pool's
  # own queue, the module's threshold, enableTLS equal to what the default
  # worker's own triggers render (the fixture's external Redis keeps the
  # module default redis_external_tls_enabled = true, so "true" here), and no
  # authenticationRef on either scaler. The pool key must be omitted, not "":
  # the chart schema puts minLength 1 on it, and the helm template call above
  # would already have failed on an empty name.
  default_tls=$(jq -r '.spec.triggers[0].metadata.enableTLS' "$tmp/worker-pools-scaledobject-worker.json")
  [[ "$default_tls" == "true" || "$default_tls" == "false" ]] \
    || { echo "FAIL: default worker ScaledObject baseline must render enableTLS as \"true\" or \"false\", got '${default_tls}'" >&2; exit 1; }

  jq -e --argjson jobs "$worker_jobs" --arg tls "$default_tls" '
    .metadata.name == "n8n-worker-gpu"
    and .spec.scaleTargetRef.name == "n8n-worker-gpu"
    and .spec.minReplicaCount == 0 and .spec.maxReplicaCount == 3
    and ([.spec.triggers[].metadata.listName] | sort) == ["bull:jobs-gpu:active", "bull:jobs-gpu:wait"]
    and (.spec.triggers | all(.metadata.listLength == ($jobs | tostring)))
    and (.spec.triggers | all(.metadata.enableTLS == $tls))
    and (.spec.triggers | all(has("authenticationRef") | not))
    and (.spec.triggers | all(.metadata | has("passwordFromEnv") or has("username") | not))
  ' "$tmp/worker-pools-scaledobject-worker-group.json" >/dev/null \
    || { echo "FAIL: pool ScaledObject (unauthenticated Redis) must watch bull:jobs-gpu:{wait,active} with the module threshold, the default worker's enableTLS (${default_tls}), no authenticationRef, and no credential metadata" >&2; exit 1; }

  jq -e '.spec.triggers | all(.authenticationRef.name == "" or (has("authenticationRef") | not))' \
    "$tmp/worker-pools-scaledobject-worker.json" >/dev/null \
    || { echo "FAIL: default worker ScaledObject baseline (unauthenticated Redis) must render no effective authenticationRef" >&2; exit 1; }

  # Authenticated path: both scalers reference the module's TriggerAuthentication.
  jq -e '
    .spec.triggers | length == 2
    and all(.authenticationRef.name == "n8n-redis-keda-auth")
    and all(.metadata | has("passwordFromEnv") or has("username") | not)
  ' "$tmp/worker-pools-auth-scaledobject-worker-group.json" >/dev/null \
    || { echo "FAIL: pool ScaledObject (authenticated Redis) must reference TriggerAuthentication n8n-redis-keda-auth on every trigger and carry no credential metadata" >&2; exit 1; }

  jq -e '.spec.triggers | length == 2 and all(.authenticationRef.name == "n8n-redis-keda-auth")' \
    "$tmp/worker-pools-auth-scaledobject-worker.json" >/dev/null \
    || { echo "FAIL: default worker ScaledObject (authenticated Redis) must reference TriggerAuthentication n8n-redis-keda-auth" >&2; exit 1; }

  echo "PASS: worker pools render one labelled Deployment and one ScaledObject per pool on the preview chart, with the pool's queue, the module threshold, enableTLS, and the shared TriggerAuthentication matching the default worker's scaler"
fi

# Default fixture on the pinned numbered chart: no pool objects and no flag.
# Unconditional — this reads the pinned chart's own rendered manifests, not
# the preview chart, so it applies whether or not worker pools are renderable.
for template in deployment-main deployment-worker deployment-webhook-processor; do
  jq -e '[.spec.template.spec.containers[0].env[] | select(.name == "N8N_WORKER_POOLS_ENABLED")] | length == 0' \
    "$tmp/multi-main-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} unexpectedly renders N8N_WORKER_POOLS_ENABLED in the default fixture (no pools)" >&2; exit 1; }
done

echo "PASS: no pool objects or N8N_WORKER_POOLS_ENABLED render in the default fixture (no pools declared)"

echo "== Verify no deprecated n8n environment variable renders =="
# n8n deprecated N8N_AVAILABLE_BINARY_DATA_MODES and warns on every start.
# Scans every rendered manifest from every fixture: env entries on any
# container, and ConfigMap data keys. The *-values.json fixtures hold the
# Helm values YAML string, not JSON, so they are skipped; every other file
# must parse, because jq -e exits 1 for "not found" and >1 for an error, and
# treating an unparseable manifest as "not found" would pass silently.
scanned=0
for f in "$tmp"/*.json "$tmp"/preview/*.json; do
  [[ -e "$f" ]] || continue
  [[ "$f" == *-values.json ]] && continue
  rc=0
  jq -e '[.. | objects | select((.name? == "N8N_AVAILABLE_BINARY_DATA_MODES") or has("N8N_AVAILABLE_BINARY_DATA_MODES"))] | length > 0' "$f" >/dev/null || rc=$?
  if (( rc == 0 )); then
    echo "FAIL: N8N_AVAILABLE_BINARY_DATA_MODES is rendered in $(basename "$f"); n8n deprecated it and warns on every start" >&2
    exit 1
  elif (( rc > 1 )); then
    echo "FAIL: could not parse rendered manifest $(basename "$f") (jq exit ${rc}), so the deprecated-env scan cannot vouch for it" >&2
    exit 1
  fi
  scanned=$((scanned + 1))
done
(( scanned > 0 )) || { echo "FAIL: the deprecated-env scan found no rendered manifests to check" >&2; exit 1; }
echo "PASS: N8N_AVAILABLE_BINARY_DATA_MODES absent from all ${scanned} rendered manifests"

echo "== Self-test: duplicate managed environment-entry detector =="
# This does not scan module output; it proves the jq expression the checks
# above rely on actually flags a duplicate name, rather than being a
# vacuously true no-op.
# The second fixture is the shape a chart-rendered DB_POSTGRESDB_SSL_ENABLED
# plus a module-set one would take: the same name from two different sources.
duplicate_detector='[.spec.template.spec.containers[] | [.env[]?.name] | group_by(.) | map(select(length > 1)) | length] | add // 0'
for duplicate_fixture in \
  '{"spec":{"template":{"spec":{"containers":[{"env":[{"name":"N8N_WEBHOOK_URL","value":"a"},{"name":"N8N_WEBHOOK_URL","value":"b"}]}]}}}}' \
  '{"spec":{"template":{"spec":{"containers":[{"name":"n8n","env":[{"name":"DB_POSTGRESDB_SSL_ENABLED","valueFrom":{"configMapKeyRef":{"name":"n8n","key":"DB_POSTGRESDB_SSL_ENABLED"}}},{"name":"DB_POSTGRESDB_SSL_ENABLED","value":"true"}]}]}}}}'; do
  dup_count=$(echo "$duplicate_fixture" | jq "$duplicate_detector")
  if [[ "$dup_count" -eq 0 ]]; then
    echo "FAIL: the duplicate-entry detector did not flag an intentionally duplicated fixture" >&2
    exit 1
  fi
done

# Every container (sidecars included) of the default and TLS CA fixtures on
# the pinned chart, and of the preview chart's main and pool Deployments
# when worker pools are renderable there (see worker_pools_renderable above).
dup_manifests=(
  "$tmp"/multi-main-deployment-{main,worker,webhook-processor}.json
  "$tmp"/ssl-ca-deployment-{main,worker,webhook-processor}.json
)
[[ "$worker_pools_renderable" == true ]] && dup_manifests+=("$tmp"/worker-pools-deployment-{main,worker-group}.json)
for manifest in "${dup_manifests[@]}"; do
  dup_count=$(jq "$duplicate_detector" "$manifest")
  if [[ "$dup_count" -ne 0 ]]; then
    echo "FAIL: $(basename "$manifest") renders duplicate environment entry names" >&2
    exit 1
  fi
done
echo "PASS: duplicate-entry detector is effective, and no module-rendered container has a duplicate name"

echo "== Verify offline license activation (N8N_LICENSE_CERT) =="

for template in deployment-main deployment-worker deployment-webhook-processor; do
  jq -e '
    [.spec.template.spec.containers[0].env[] | select(.name == "N8N_LICENSE_CERT")] as $entries
    | ($entries | length) == 1
    and ($entries[0].valueFrom.secretKeyRef.name == "test-license-cert")
    and ($entries[0].valueFrom.secretKeyRef.key == "cert")
    and ($entries[0] | has("value") | not)
  ' "$tmp/license-cert-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} must render exactly one N8N_LICENSE_CERT entry sourced from a secretKeyRef, with no literal value" >&2; exit 1; }

  jq -e '
    [.spec.template.spec.containers[0].env[] | select(.name == "N8N_LICENSE_ACTIVATION_KEY")] | length == 0
  ' "$tmp/license-cert-${template}.json" >/dev/null \
    || { echo "FAIL: ${template} must not render N8N_LICENSE_ACTIVATION_KEY on the offline-certificate path" >&2; exit 1; }
done

echo "== Verify credential-bearing environment manifests (n8n-env-secret) =="

# Chart 2.0 writes literal env map values into ConfigMaps. The account key,
# OTLP headers and log-streaming destinations must instead reach every n8n
# container through a secretKeyRef to the module-owned n8n-env-secret, and
# the fixture's marker strings must appear nowhere in the rendered chart.
if grep -q 'chart-check-marker' "$tmp/secret-env-full.yaml"; then
  echo "FAIL: a credential-bearing value renders as a literal in the chart output (ConfigMap or container env)" >&2
  exit 1
fi
for template in deployment-main deployment-worker deployment-webhook-processor; do
  for name in N8N_EXTERNAL_STORAGE_AZURE_ACCOUNT_KEY N8N_OTEL_EXPORTER_OTLP_HEADERS N8N_LOG_STREAMING_DESTINATIONS; do
    jq -e --arg name "$name" '
      [.spec.template.spec.containers[0].env[] | select(.name == $name)] as $entries
      | ($entries | length) == 1
      and ($entries[0].valueFrom.secretKeyRef.name == "n8n-env-secret")
      and ($entries[0].valueFrom.secretKeyRef.key == $name)
      and ($entries[0].valueFrom.secretKeyRef.optional == true)
      and ($entries[0] | has("value") | not)
    ' "$tmp/secret-env-${template}.json" >/dev/null \
      || { echo "FAIL: ${template} must render exactly one ${name} entry sourced from an optional secretKeyRef to n8n-env-secret, with no literal value" >&2; exit 1; }
  done
done
echo "PASS: credential-bearing values reach main, worker and webhook-processor only through secretKeyRefs to n8n-env-secret"

echo "== Verify task-runner timeout and execution pruning manifests (issue #97) =="

# Default fixture (n8n_task_runner_timeout null, n8n_pruning_enabled true):
# N8N_RUNNERS_TASK_TIMEOUT must appear in neither the shared nor the
# task-runner ConfigMap, and EXECUTIONS_DATA_PRUNE (chart-computed from
# executions.pruning.enabled) must be "true" on both main and worker, where
# the chart renders the executions.* keys.
jq -e '.data | has("N8N_RUNNERS_TASK_TIMEOUT") | not' "$tmp/multi-main-configmap-shared.json" >/dev/null \
  || { echo "FAIL: the default fixture (n8n_task_runner_timeout null) unexpectedly renders N8N_RUNNERS_TASK_TIMEOUT in the shared ConfigMap" >&2; exit 1; }
jq -e '.data | has("N8N_RUNNERS_TASK_TIMEOUT") | not' "$tmp/multi-main-configmap-taskRunner.json" >/dev/null \
  || { echo "FAIL: the default fixture (n8n_task_runner_timeout null) unexpectedly renders N8N_RUNNERS_TASK_TIMEOUT in the task-runner ConfigMap" >&2; exit 1; }
for component in main worker; do
  jq -e '.data.EXECUTIONS_DATA_PRUNE == "true"' "$tmp/multi-main-configmap-${component}.json" >/dev/null \
    || { echo "FAIL: the default fixture (n8n_pruning_enabled true) must render EXECUTIONS_DATA_PRUNE=true in the ${component} ConfigMap" >&2; exit 1; }
done
echo "PASS: the default fixture omits N8N_RUNNERS_TASK_TIMEOUT and prunes by default"

# runner_timeout_and_pruning fixture (n8n_task_runner_timeout = 900,
# n8n_pruning_enabled = false): N8N_RUNNERS_TASK_TIMEOUT must reach both the
# shared ConfigMap (every n8n container) and the task-runner ConfigMap (the
# runner sidecar applies the limit too), and EXECUTIONS_DATA_PRUNE must flip
# to "false" on both main and worker -- the only way to turn pruning off now
# that chart 2.0 rejects it in n8n_extra_env.
jq -e '.data.N8N_RUNNERS_TASK_TIMEOUT == "900"' "$tmp/runner-timeout-pruning-configmap-shared.json" >/dev/null \
  || { echo "FAIL: n8n_task_runner_timeout=900 must render N8N_RUNNERS_TASK_TIMEOUT=900 in the shared ConfigMap" >&2; exit 1; }
jq -e '.data.N8N_RUNNERS_TASK_TIMEOUT == "900"' "$tmp/runner-timeout-pruning-configmap-taskRunner.json" >/dev/null \
  || { echo "FAIL: n8n_task_runner_timeout=900 must render N8N_RUNNERS_TASK_TIMEOUT=900 in the task-runner ConfigMap" >&2; exit 1; }
for component in main worker; do
  jq -e '.data.EXECUTIONS_DATA_PRUNE == "false"' "$tmp/runner-timeout-pruning-configmap-${component}.json" >/dev/null \
    || { echo "FAIL: n8n_pruning_enabled=false must render EXECUTIONS_DATA_PRUNE=false in the ${component} ConfigMap" >&2; exit 1; }
done
echo "PASS: n8n_task_runner_timeout reaches env.shared and env.taskRunner, and n8n_pruning_enabled=false renders EXECUTIONS_DATA_PRUNE=false"

echo "== Verify worker concurrency manifests (issue #111) =="

# The default fixture (n8n_worker_concurrency null, limit -1) renders neither
# a --concurrency flag nor N8N_CONCURRENCY_PRODUCTION_LIMIT, so n8n's own
# worker default applies.
jq -e '[.spec.template.spec.containers[] | select(.name == "n8n-worker") | .args[] | select(startswith("--concurrency"))] | length == 0' \
  "$tmp/multi-main-deployment-worker.json" >/dev/null \
  || { echo "FAIL: the default fixture must render no --concurrency flag on the worker" >&2; exit 1; }
jq -e '.data | has("N8N_CONCURRENCY_PRODUCTION_LIMIT") | not' "$tmp/multi-main-configmap-worker.json" >/dev/null \
  || { echo "FAIL: the default fixture (limit -1) must not render N8N_CONCURRENCY_PRODUCTION_LIMIT in the worker ConfigMap" >&2; exit 1; }

# n8n_worker_concurrency = 8 alone: the chart must accept it and render the
# flag, with no production limit anywhere.
render "$tmp/worker-concurrency-values.json" worker-concurrency deployment-worker
render_configmaps "$tmp/worker-concurrency-values.json" worker-concurrency
jq -e '[.spec.template.spec.containers[] | select(.name == "n8n-worker") | .args[]] | index("--concurrency=8") != null' \
  "$tmp/worker-concurrency-deployment-worker.json" >/dev/null \
  || { echo "FAIL: n8n_worker_concurrency=8 must render --concurrency=8 on the worker" >&2; exit 1; }
for component in shared worker; do
  jq -e '.data | has("N8N_CONCURRENCY_PRODUCTION_LIMIT") | not' "$tmp/worker-concurrency-configmap-${component}.json" >/dev/null \
    || { echo "FAIL: n8n_worker_concurrency=8 must not render N8N_CONCURRENCY_PRODUCTION_LIMIT in the ${component} ConfigMap" >&2; exit 1; }
done

# n8n_execution_concurrency_limit = 50 alone: the limit lands in the worker
# ConfigMap and no --concurrency flag renders.
render "$tmp/production-limit-values.json" production-limit deployment-worker
render_configmaps "$tmp/production-limit-values.json" production-limit
jq -e '.data.N8N_CONCURRENCY_PRODUCTION_LIMIT == "50"' "$tmp/production-limit-configmap-worker.json" >/dev/null \
  || { echo "FAIL: n8n_execution_concurrency_limit=50 must render N8N_CONCURRENCY_PRODUCTION_LIMIT=50 in the worker ConfigMap" >&2; exit 1; }
for component in shared main webhookProcessor taskRunner; do
  f="$tmp/production-limit-configmap-${component}.json"
  [[ -f "$f" ]] || continue
  jq -e '.data | has("N8N_CONCURRENCY_PRODUCTION_LIMIT") | not' "$f" >/dev/null \
    || { echo "FAIL: n8n_execution_concurrency_limit=50 is worker-only and must not render N8N_CONCURRENCY_PRODUCTION_LIMIT in the ${component} ConfigMap" >&2; exit 1; }
done
jq -e '[.spec.template.spec.containers[] | select(.name == "n8n-worker") | .args[] | select(startswith("--concurrency"))] | length == 0' \
  "$tmp/production-limit-deployment-worker.json" >/dev/null \
  || { echo "FAIL: n8n_execution_concurrency_limit=50 must render no --concurrency flag on the worker" >&2; exit 1; }

# The premise behind n8n_execution_concurrency_limit's cross-variable
# validation: the chart itself refuses both together. Layer the limit the
# module would never send alongside them over the worker_concurrency values,
# and require the chart's own error.
printf 'env:\n  worker:\n    N8N_CONCURRENCY_PRODUCTION_LIMIT: "50"\n' > "$tmp/worker-concurrency-conflict-overlay.yaml"
if helm template n8n "$chart_dir" -f "$tmp/worker-concurrency-values.json" -f "$tmp/worker-concurrency-conflict-overlay.yaml" > /dev/null 2> "$tmp/worker-concurrency-conflict.err"; then
  echo "FAIL: the chart accepted queueMode.workerConcurrency together with N8N_CONCURRENCY_PRODUCTION_LIMIT; revisit n8n_execution_concurrency_limit's validation" >&2
  exit 1
fi
grep -q 'workerConcurrency and N8N_CONCURRENCY_PRODUCTION_LIMIT' "$tmp/worker-concurrency-conflict.err" \
  || { echo "FAIL: the chart rejected the conflict fixture for an unexpected reason:" >&2; cat "$tmp/worker-concurrency-conflict.err" >&2; exit 1; }
echo "PASS: n8n_worker_concurrency renders --concurrency alone, n8n_execution_concurrency_limit renders the worker limit alone, the default renders neither, and the chart rejects both together"

echo
echo "PASS: check-n8n-chart.sh (chart ${chart_version})"
