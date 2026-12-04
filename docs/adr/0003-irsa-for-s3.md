# ADR 0003 — IRSA for productcatalogservice S3 access

- **Status:** Accepted
- **Date:** 2026-12

## Context
`productcatalogservice` reads and writes product/category images to an S3
bucket. Pods need AWS credentials to do that. The previous k3s setup used the EC2
instance role, so every pod on that server inherited the same S3 access.

## Alternatives
- **A. Attach S3 rights to the node role.** Rejected: every pod on the node
  inherits S3 access — violates least privilege.
- **B. Static AWS keys injected as env vars.** Rejected: long-lived, never
  rotate, must be distributed and rotated by hand, a leak risk.
- **C. IAM Roles for Service Accounts (IRSA).** Chosen.

## Decision
Create a dedicated IAM role (`shopora-catalog-s3`) with a trust policy scoped to
the EKS OIDC provider and the service account
`system:serviceaccount:shopora:productcatalogservice`. Annotate that
ServiceAccount with the role ARN. The EKS OIDC webhook injects short-lived,
scoped STS credentials into the pod.

## Consequences
- (+) Scoped: only the catalog pod can touch the images bucket.
- (+) Short-lived, auto-rotating credentials — no keys to leak or rotate.
- (+) **Zero code change** — the service already uses the AWS SDK default
  credential chain, which picks up IRSA automatically.
- (-) One extra IAM role + trust policy to reason about (documented in
  `infrastructure/irsa.tf`).
