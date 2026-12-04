# ADR 0004 — Databases as in-cluster StatefulSets (not RDS)

- **Status:** Accepted
- **Date:** 2026-12

## Context
Shopora uses MongoDB, PostgreSQL and Redis. We must host them somewhere for the
cluster to be self-contained and reproducible end-to-end.

## Alternatives
- **A. Managed RDS / DocumentDB / ElastiCache.** Production-grade, automated
  backups, HA. Rejected for this scope: higher monthly cost (managed DBs bill
  even while the demo is idle), longer provision time, and it splits "the shop"
  across AWS services so the demo is no longer self-contained in one cluster.
  (There is no cross-account networking here — RDS would sit in the same
  account/VPC — so networking is not the deciding factor; cost and demo
  self-containedness are.)
- **B. Databases as normal Deployments with emptyDir.** Rejected: no
  persistence — data is lost on every pod restart.
- **C. Databases as StatefulSets + PersistentVolumeClaims inside EKS.** Chosen.

## Decision
Run MongoDB 7, PostgreSQL 16 and Redis 7 as **StatefulSets** with **PVCs**
(sizes 5Gi / 2Gi / 1Gi) inside the `shopora` namespace, provisioned by the Helm
chart. The volumes are EBS disks created by the EBS CSI driver (Terraform add-on) using
the `gp3` StorageClass. ArgoCD sync waves start the databases (wave -1) before the
application services (wave 0).

## Consequences
- (+) Whole shop — app + data — lives in one cluster; fully reproducible.
- (+) Cheap and fast for a demo; no managed-service networking to wire up.
- (-) Stateful data in-cluster: no automated backups, and a cluster destroy
  loses the data. **Explicit, accepted trade-off for the demo scope.** For
  production we would move to managed services + External Secrets.
- (?) The original DEPI spec mentioned RDS under Terraform. Confirm against the
  current spec that in-cluster StatefulSet DBs (still persistent via PVCs and
  reachable as the same data services) satisfy the requirement before the defense.
