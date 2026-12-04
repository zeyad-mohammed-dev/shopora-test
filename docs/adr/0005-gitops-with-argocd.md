# ADR 0005 — GitOps deployment with ArgoCD

- **Status:** Accepted
- **Date:** 2026-12

## Context
The previous deploy was `kubectl apply` from a self-hosted runner, with the live
cluster state detached from git. Rollback meant `kubectl rollout undo`, which
does not survive if a later sync re-applies the new image.

## Alternatives
- **A. `kubectl apply` from CI.** Rejected: live state drifts from git; rollback
  is manual and not durable.
- **B. Flux.** Viable GitOps tool, comparable to ArgoCD.
- **C. ArgoCD with app-of-apps + auto-sync + selfHeal.** Chosen.

## Decision
ArgoCD runs inside the cluster. A root Application (`platform/gitops/app-of-apps.yaml`,
the "app-of-apps") points at `platform/gitops/apps/` and recursively applies every
child Application. The Shopora child renders `platform/helm/shopora` with
`values.yaml` + `values-dev.yaml`. Sync policy is `automated.prune + selfHeal`, so
the cluster continuously converges to git. Sync waves order creation:
`config/secret/SA → DBs → services/HPA → ingress`.

## Consequences
- (+) Deploy = push to main; rollback = revert `image.tag` in git (durable,
  because selfHeal re-syncs to whatever git says).
- (+) Drift is auto-corrected; the cluster is always declaratively defined.
- (-) A plain `kubectl rollout undo` is reverted by selfHeal — the correct
  rollback is a git revert (`runbooks/gitops-rollback.sh`), or pause sync first
  for an emergency undo.
