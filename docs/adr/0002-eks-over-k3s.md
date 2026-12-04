# ADR 0002 — EKS over k3s for the production cluster

- **Status:** Accepted
- **Date:** 2026-12

## Context
The previous deployment ran Shopora on a single EC2 instance with k3s. That is
fine for a quick demo but has a single point of failure (one node, one etcd,
one process), no managed control plane, and no native AWS integration for IAM
federation (IRSA) or the Load Balancer Controller.

## Alternatives
- **A. Keep k3s on one EC2.** Cheapest, but no HA, no IRSA, manual etcd.
- **B. Self-managed k8s on multiple EC2 (kubeadm).** Full control, but we would
  own etcd, the control plane, upgrades and certificates — heavy for a student
  project and exactly the operational burden Kubernetes managed services exist
  to remove.
- **C. Amazon EKS (managed control plane) + managed node group.** Chosen.

## Decision
Use **EKS** (k8s 1.36; 1.30 can no longer be created, check `aws eks describe-cluster-versions`)
with a managed node group of 2× m7i-flex.large (the largest Free-plan eligible type with
8 GiB and 29 pods per node) across 3 AZs. The control plane is managed by
AWS; we only manage the worker nodes. vpc-cni, kube-proxy, coredns and the EBS CSI driver
are EKS-managed add-ons.

## Consequences
- (+) Managed, HA control plane; multi-AZ nodes; native IRSA and ALB support.
- (+) Manifests stay portable — standard Kubernetes, not EKS-specific.
- (-) Control-plane cost (~$0.10/h) on top of the nodes; acceptable for the demo.
- (-) Slightly slower `terraform apply` (~15–20 min) the first time.
- (-) EKS gives no storage and no ingress out of the box: the EBS CSI driver (Terraform) and
  the AWS Load Balancer Controller (bootstrap script) must be installed by us.
