# ADR 0006 — Keyless CI via GitHub OIDC

- **Status:** Accepted
- **Date:** 2026-12

## Context
The new EKS CI must push images to ECR and run Terraform against AWS, so it needs
AWS credentials. The previous k3s CI had **no AWS credentials at all**: it pushed
images to GitHub Container Registry (GHCR) using the built-in `GITHUB_TOKEN`, and
deployed to the k3s node via a self-hosted runner (Ansible-installed, labelled
`shopora-k8s`). Moving to AWS raises the question of how the CI authenticates.

## Alternatives
- **A. Long-lived IAM access keys in GitHub secrets.** Rejected: never expire,
  manual rotation, leak risk.
- **B. Keep the self-hosted runner approach (as the old k3s CI used).** Rejected
  for the new setup: we would operate a runner VM with a standing instance role
  (broad AWS access whenever it is up) and maintain the Ansible playbook + runner
  agent — exactly the operational burden the keyless approach removes.
- **C. GitHub Actions OIDC → IAM role (keyless).** Chosen.

## Decision
Create a GitHub OIDC identity provider in IAM and **two** roles:

- `shopora-github-ecr`: push to our 13 ECR repositories and nothing else; used by
  `release-pipeline.yml` (variable `AWS_ROLE_ARN`).
- `shopora-github-terraform`: PowerUserAccess + `iam:*` so Terraform can build the
  IRSA roles; used by `infrastructure-pipeline.yml` (variable `AWS_TF_ROLE_ARN`).

Both trust policies use exact subject matches, no wildcard. The ECR role trusts only
`repo:<owner>/<repo>:ref:refs/heads/main`. The Terraform role trusts that and also
`repo:<owner>/<repo>:environment:deploy`: a job that declares `environment: deploy`
gets this subject instead of the branch one, so the `apply` job (which waits for a
reviewer on that GitHub Environment) can still assume the role. Pull-request and
feature-branch workflows can assume neither. There is no `destroy` in the pipeline: it
would delete its own role, and the cluster must be emptied first (ALB, EBS disks) with
`runbooks/pre-destroy.sh`. No AWS keys are stored in GitHub at all.

## Consequences
- (+) No long-lived AWS keys anywhere; credentials are per-job and short-lived.
- (+) The everyday pipeline (build and push) has least privilege; the powerful role is
  reachable only from main or from the approval-gated Environment.
- (-) The Terraform role is still close to admin because Terraform must create IAM
  roles. Acceptable for a dev/demo account; for production, scope it down further.
- (-) The first `terraform apply` must be run from a laptop (the roles do not exist yet).
