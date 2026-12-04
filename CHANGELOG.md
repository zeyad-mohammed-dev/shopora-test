# Changelog

## v3 (final): audit fixes + AWS Free plan sizing

This version starts from the v2 audit (EKS migration with CI tests) and fixes everything
found in the two review rounds, then adapts the stack to an AWS **Free plan** account.

### What was verified (and how)

| Check | Result |
|---|---|
| `helm lint` + `helm template` (Helm 4.3.2) | passes, 40 resources render, `FRONTEND_URL` and `storageClassName: gp3` present |
| `shellcheck` (default severity) on all `runbooks/*.sh` | clean |
| `actionlint` on both workflows | clean |
| `tofu fmt -check` + HCL parse of all `.tf` files | clean |
| Terraform reference scan (variables, resources, module inputs/outputs) | nothing undefined |
| Every argument passed to `terraform-aws-modules/eks` v20.37.2 | all exist in that module (checked against its source) |
| ALB IAM policy | byte-identical to the official policy of controller v3.7.0; chart `3.7.0` exists |
| kubeconform schema for k8s 1.36.0 | exists upstream |
| `.gitignore` | verified with `git check-ignore` |
| `set_yaml_value.py` (used by rollback and set-public-url) | tested |

**Not verified** (no AWS access here): `terraform validate/plan/apply`, the Go/.NET/Python
CI test jobs, ArgoCD/EKS runtime behaviour. Run `terraform validate` and `plan` before the first `apply`.

### Fixes

1. **OIDC trust vs GitHub Environment.** The role trusted only `ref:refs/heads/main`, but jobs
   with `environment:` get a different subject, so `terraform apply` could never assume the role.
   Now two roles: `github-ecr` (push to our ECR repos only, main only) and `github-terraform`
   (main, plus the `deploy` Environment where `apply` waits for approval).
2. **Pipeline could not plan/apply.** `github_org_repo` had no value in CI (tfvars is git-ignored).
   The workflow now passes `TF_VAR_github_org_repo` and `TF_VAR_cluster_admin_arns`.
3. **No `destroy` in the pipeline** (it deleted its own role, and a `terraform state rm` workaround
   left orphan IAM objects). Destroy is local: `runbooks/pre-destroy.sh` then `terraform destroy`.
4. **Cluster admin access.** `enable_cluster_creator_admin_permissions` plus an explicit entry for the
   same role produce two access entries for one principal (the module merges both). Now the creator
   flag is off and admins are an explicit list: `cluster_admin_arns` (required).
5. **Grafana password.** The bootstrap used to exit when `GRAFANA_PASSWORD` was unset while the RUNBOOK
   did not set it; it now generates a random one and prints it once.
6. **Payment links.** RUNBOOK said `PUBLIC_URL` was optional, but `FRONTEND_URL` (taken from it) is used
   even for the mock payment page. New `runbooks/set-public-url.sh`; RUNBOOK step 15 rewritten.
7. **Helm README option B** failed (`helm install -n shopora` needs the namespace; the chart also created
   it). `templates/namespace.yaml` removed; ArgoCD uses `CreateNamespace=true`.
8. **Destroy flow:** `runbooks/pre-destroy.sh` (stops ArgoCD, deletes Ingress/namespaces/LoadBalancer
   services, checks for leftover EBS volumes and load balancers using the correct tag).
9. **Docs corrected:** HPA count (5, README said 4), Grafana (ClusterIP, no `admin/admin`), k8s version in
   ADR 0002 and RUNBOOK, ADR 0006 (matches the real trust policy), broken links to `DEVOPS_GUIDE.md` /
   `ci-cd.yml`, `BlockPublicAcls` typo, claims of validation that were not true.
10. `actionlint` SC2086 in the shellcheck step; unused `GO_VERSION` env removed.

Kept from v2 (verified): EBS CSI add-on + `gp3`, k8s 1.36, official ALB policy, chart pin 3.7.0,
`FRONTEND_URL` in the ConfigMap, `paths-ignore` for `platform/**` etc., S3 `force_destroy` and
`depends_on`, ECR "already exists" check, `.gitignore`, Go/.NET/Python test jobs, build on PRs.

### AWS Free plan

- Node type changed from `t3.large` (not available on the Free plan) to **`m7i-flex.large`** x 2
  (2 vCPU, 8 GiB, 29 pods per node, Free-tier eligible). `t3.small`, `t8i.small` (11 pods) and
  `*.micro` (4 pods) cannot hold the ~40-50 pods; Terraform rejects `*.nano/micro/small/medium`.
- `max_size` is 2: a new account usually has a 5 vCPU quota for Standard instances (2 nodes use 4).
- ArgoCD without dex/notifications and ALB controller with 1 replica: fewer pods per node.
- New `runbooks/preflight-free-tier.sh` (read-only): checks eligibility of the instance type, the AZs
  that offer it, the vCPU quota and the EKS version before `terraform apply`.
- Cost: about **$9-10 per day** while running (EKS ~2.4, nodes ~4.6, NAT ~1.1, ALB/IPv4 ~1.1, EBS ~0.15).
  On the Free plan the account is **closed** when the credit runs out, so destroy after every session.
