# Copyright n8n GmbH 2025
# SPDX-License-Identifier: MIT

# ── create_kubernetes_resources ───────────────────────────────────────────────
# Skipped in infrastructure-only mode, where the module makes no call to the
# Kubernetes API and a cluster operator installs KEDA and n8n. Every other
# resource that mode skips already carried a count. These six were
# unconditional, so their addresses gain an [0]. Terraform already moves a
# singleton to [0] on its own when count is added; these blocks make that
# move explicit, so a reader of the plan sees it is intended and nobody
# mistakes it for a destroy and recreate of the n8n release, the task-runner
# token and its Secret, the credential-bearing env Secret, the post-install
# settle gate, or the KEDA TriggerAuthentication. See
# https://developer.hashicorp.com/terraform/language/modules/develop/refactoring
# ("Enabling count or for_each for a resource").
moved {
  from = helm_release.n8n
  to   = helm_release.n8n[0]
}

moved {
  from = random_password.n8n_task_runners_token
  to   = random_password.n8n_task_runners_token[0]
}

moved {
  from = kubernetes_secret.n8n_task_runners
  to   = kubernetes_secret.n8n_task_runners[0]
}

moved {
  from = kubernetes_secret_v1.n8n_env
  to   = kubernetes_secret_v1.n8n_env[0]
}

moved {
  from = time_sleep.n8n_helm_settle
  to   = time_sleep.n8n_helm_settle[0]
}

moved {
  from = kubectl_manifest.keda_trigger_authentication
  to   = kubectl_manifest.keda_trigger_authentication[0]
}
