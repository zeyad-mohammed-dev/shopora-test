# Shopora — Architecture & DevOps

This upgrades Shopora from **k3s on a single EC2** to a **production-grade EKS +
GitOps** setup, while keeping the whole shop self-contained (app + the 3
databases live in the cluster). It is the result of analysing another team's
Online-Boutique DevOps repo and adopting its strongest patterns — **without
copying their files**, because Shopora's services, ports, env vars and routing
are different.

Every architectural decision is formalised as an ADR in `docs/adr/` ; the
step-by-step execution guide is `runbooks/RUNBOOK.md`.

---

## Platform lifecycle layers

The repo is organised by **platform lifecycle layer**, not by tool. Each layer
is independently versioned and reasoned about. This is deliberately different
from the typical "one folder per tool" layout (`terraform/`, `helm/`,
`monitoring/`…) and makes the delivery pipeline explicit:

```
┌──────────────────────────────────────────────────────────────────────┐
│  src/                    the application — 13 microservices          │ ← unchanged
├──────────────────────────────────────────────────────────────────────┤
│  infrastructure/         LAYER 1 — what AWS builds (Terraform)        │
│    VPC · EKS · ECR · S3 · IAM (OIDC + IRSA)                          │
├──────────────────────────────────────────────────────────────────────┤
│  platform/               LAYER 2 — what runs on the cluster          │
│    ├─ helm/shopora/        the 13 services + 3 DBs (one chart)       │
│    ├─ gitops/              ArgoCD app-of-apps (deploy = push)        │
│    └─ observability/       Prometheus + Grafana + alerts             │
├──────────────────────────────────────────────────────────────────────┤
│  .github/workflows/      LAYER 3 — delivery (CI, keyless OIDC)        │
│    release-pipeline.yml · infrastructure-pipeline.yml                │
├──────────────────────────────────────────────────────────────────────┤
│  runbooks/               LAYER 4 — operations (human runbooks)        │
│    cluster-bootstrap · post-deploy-check · gitops-rollback · RUNBOOK │
├──────────────────────────────────────────────────────────────────────┤
│  docs/                   decisions (ARCHITECTURE.md + ADRs)           │
└──────────────────────────────────────────────────────────────────────┘
```

Flow: a push to `main` → **LAYER 3** builds & pushes images to ECR and opens a
tag-PR → **LAYER 2** (ArgoCD) syncs the new tag into the cluster → **LAYER 1**
already provisioned the AWS underneath → **LAYER 4** is how a human bootstraps,
verifies and rolls back.

---

## What changed at a glance

| | Before (k3s) | After (EKS) |
|---|---|---|
| Cluster | 1 EC2 + k3s | **EKS** managed, 2× m7i-flex.large (Free-plan eligible), multi-AZ |
| Infra | flat Terraform, **local state** | modular Terraform, **S3 state + native lock** |
| CI auth | static GHCR token | **GitHub OIDC** (keyless) |
| Registry | GHCR | **ECR** (immutable tags, scan-on-push) |
| Deploy | kubectl + self-hosted runner | **ArgoCD GitOps** (app-of-apps, auto-sync) |
| Manifests | 13 raw YAML + envsubst | **one Helm chart** (parameterised) |
| Ingress | NodePort 30080 | **AWS ALB** (Load Balancer Controller + IRSA) |
| DBs | in-cluster | **in-cluster** (StatefulSet + PVC) — *unchanged by design* |
| S3 access | node role / keys | **IRSA** (zero code change) |
| Security | — | **Trivy + Gitleaks + SonarQube** |
| Monitoring | Prometheus + Grafana (kept) | same, on EKS (Grafana reached with port-forward, not public) |
| Rollback | kubectl undo | **GitOps rollback** (revert image tag in git) |

---

## Deliverable tree

```
Shopora/                              (repo root — drop these folders in)
├── src/                              the application — UNCHANGED (13 microservices)
├── compose.yaml                      local dev compose — unchanged
│
├── infrastructure/                   LAYER 1 — AWS infrastructure
│   ├── versions.tf providers.tf variables.tf outputs.tf main.tf
│   ├── github-oidc.tf irsa.tf terraform.tfvars.example
│   ├── README.md                        (bootstrap + apply + cost + defense notes)
│   └── modules/
│       ├── network/                     VPC, subnets, IGW, NAT, route tables
│       ├── cluster/                     EKS control plane + managed node group + add-ons
│       ├── registry/                    one ECR repo per service (immutable, scan-on-push)
│       └── storage/                     product-images S3 bucket + public-read policy
│
├── platform/                         LAYER 2 — the Kubernetes platform
│   ├── helm/shopora/                    one chart: 13 services + 3 DBs  (helm lint ✔, 40 resources)
│   │   ├── Chart.yaml values.yaml values-dev.yaml secrets.example.env
│   │   ├── README.md                       (per-service facts table)
│   │   └── templates/                      (_helpers, namespace, configmap, secret,
│   │                                         serviceaccount, mongo, postgres, redis,
│   │                                         deployment, service, hpa, ingress, NOTES)
│   ├── gitops/                          ArgoCD (app-of-apps, auto-sync, selfHeal)
│   │   ├── app-of-apps.yaml                (root Application)
│   │   └── apps/shopora.yaml                (the Shopora Helm Application)
│   └── observability/                   Prometheus + Grafana
│       ├── values.yaml                     (kube-prometheus-stack; Grafana ClusterIP)
│       ├── servicemonitor.yaml             (scrapes the 6 Node /metrics services)
│       ├── alerts.yaml                     (5 alerts)
│       └── dashboard.yaml                  (13-panel "Shopora overview")
│
├── .github/workflows/                LAYER 3 — delivery  (YAML-valid ✔)
│   ├── release-pipeline.yml             (test + Trivy + Gitleaks + Sonar + build/push ECR + update-manifests)
│   └── infrastructure-pipeline.yml      (terraform plan / apply behind an approval, via OIDC)
│
├── runbooks/                         LAYER 4 — operations
│   ├── cluster-bootstrap.sh             (one-time: gp3 storage + ALB controller + metrics-server + ArgoCD + observability + app-of-apps)
│   ├── post-deploy-check.sh             (curl checks against the ALB URL)
│   ├── gitops-rollback.sh               (GitOps rollback: revert image.tag in git)
│   └── RUNBOOK.md                       (step-by-step: zero → live demo → teardown)
│
├── docs/                             decisions
│   ├── ARCHITECTURE.md                  (this file)
│   └── adr/                             (6 architecture decision records)
│       ├── 0001-record-architecture.md
│       ├── 0002-eks-over-k3s.md
│       ├── 0003-irsa-for-s3.md
│       ├── 0004-statefulset-dbs-over-rds.md
│       ├── 0005-gitops-with-argocd.md
│       └── 0006-oidc-keyless-ci.md
│
├── .gitignore .dockerignore .trivyignore   (root)
└── README.md                         (the app front page — unchanged)
```

---

## End-to-end delivery flow

```
  developer push to main
        │
        ▼
 GitHub Actions (release-pipeline.yml)
   ├─ test (6 Node services, redis/mongo/postgres sidecars)
   ├─ validate (compose config + kubeconform on helm-rendered + shellcheck)
   ├─ trivy Dockerfile scan + gitleaks
   ├─ build → trivy image scan (block on CRITICAL) → push to ECR   [OIDC, keyless]
   └─ update-manifests: yq .image.tag=<sha> in values-dev.yaml → open+merge PR
        │
        ▼  (PR merged into main)
 ArgoCD (in EKS) detects the git change
   └─ syncs platform/helm/shopora → new image tag → RollingUpdate (maxUnavailable 0)
        │
        ▼
 EKS cluster (namespace shopora)
   ├─ 13 Deployments + 5 HPAs + ALB Ingress
   └─ 3 StatefulSets (mongo/postgres/redis) + PVCs
        │
        ▼
 AWS ALB (provisioned by the Load Balancer Controller) → frontend nginx → /api → gateway → services
```

ArgoCD sync waves order it: `config/secret/SA(-2) → DBs(-1) →
apps/services/HPA(0) → ingress(1)`. So databases are healthy before any app starts.

---

## Integration into your repo

Drop the folders in over the existing ones:

| Deliverable | → in your repo |
|---|---|
| `infrastructure/` | replaces the old `terraform/` (delete the old one) |
| `platform/helm/shopora/` | new (the old `k8s/` raw manifests can stay for reference or be removed) |
| `platform/gitops/` | new |
| `.github/workflows/release-pipeline.yml`, `infrastructure-pipeline.yml` | replace the old `ci-cd.yml` |
| `platform/observability/` | replaces the old `monitoring/` |
| `runbooks/cluster-bootstrap.sh`, `post-deploy-check.sh`, `gitops-rollback.sh`, `set-public-url.sh`, `pre-destroy.sh` | replace/add in `runbooks/` |
| `docs/` | new (ARCHITECTURE.md + ADRs) |
| `.gitignore`, `.trivyignore` | root |

`src/` (the application) is **untouched** — the only code-adjacent change is
optional hygiene (see [Cleanup](#cleanup)).

---

## Pre-flight (one-time setup)

### 1. Terraform state bucket
Terraform can't create the bucket that stores its own state, so create it once:
```bash
BUCKET=shopora-tfstate-<your-handle>   # globally unique
aws s3api create-bucket --bucket "$BUCKET" --region us-east-1
aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket "$BUCKET" \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
aws s3api put-public-access-block --bucket "$BUCKET" \
  --public-access-block-configuration BlockPublicAcls=true,BlockPublicPolicy=true,IgnorePublicAcls=true,RestrictPublicBuckets=true
```
Then put the name in `infrastructure/versions.tf` (`backend "s3" { bucket = "..." }`).
No DynamoDB — Terraform ≥ 1.10 locks state natively via S3 (`use_lockfile = true`).

### 2. Terraform variables
```bash
cp infrastructure/terraform.tfvars.example infrastructure/terraform.tfvars
# edit: set the TWO required values
#   github_org_repo    = "your-github-user/Shopora"
#   cluster_admin_arns = ["arn:aws:iam::123456789012:user/you"]   # aws sts get-caller-identity --query Arn
```

### 3. GitHub repo variables + secrets
In **Settings → Secrets and variables → Actions**:

**Variables** (non-secret):
| Variable | Value |
|---|---|
| `AWS_ROLE_ARN` | `terraform output -raw github_ecr_role_arn` (push to ECR only) |
| `AWS_TF_ROLE_ARN` | `terraform output -raw github_terraform_role_arn` |
| `TF_CLUSTER_ADMIN_ARNS` | JSON list, e.g. `["arn:aws:iam::123456789012:user/you"]` (used by the infra pipeline) |
| `AWS_REGION` | `us-east-1` |
| `ECR_REGISTRY` | the ECR prefix from `terraform output ecr_repository_urls` (strip the `/<service>` suffix) |
| `ENABLE_SONAR` | `true` (only if you have a SonarCloud account) |

**Secrets**:
| Secret | Use |
|---|---|
| `PAT_TOKEN` | a GitHub PAT with `repo` + `pull-requests:write` (for the update-manifests PR + auto-merge) |
| `SONAR_TOKEN` | only if `ENABLE_SONAR=true` |

No long-lived AWS keys in GitHub. No `SHOPORA_SECRETS_ENV`, no `GHCR_*` (those were for the old k3s self-hosted deploy).

### 4. Edit the ArgoCD repo URLs (one find-replace)
In `platform/gitops/app-of-apps.yaml` and `platform/gitops/apps/shopora.yaml`, replace `OWNER/Shopora`
with your real GitHub owner/repo, then commit.

---

## Deploy order (the first time)

```bash
# 1. infrastructure (~15-20 min)
cd infrastructure
terraform init && terraform validate && terraform plan && terraform apply
terraform output                       # note the outputs
terraform output -raw configure_kubectl | sh   # point kubectl at EKS

# 2. fill values-dev.yaml from terraform outputs (non-secret), then commit + push
#    image.registry        <- ecr_repository_urls prefix
#    config.S3_BUCKET      <- images_bucket_name
#    irsa role ARN         <- catalog_s3_role_arn

# 3. one-time cluster bootstrap
./runbooks/cluster-bootstrap.sh
#    installs: ALB controller (IRSA), metrics-server, ArgoCD,
#              kube-prometheus-stack + the project ServiceMonitor/alerts/dashboard,
#              then applies app-of-apps

# 4. create the shopora-secrets Secret (out of band, NOT in git)
cp platform/helm/shopora/secrets.example.env secrets.env   # edit it (JWT, DB pw, ...)
kubectl create secret generic shopora-secrets \
  --from-env-file=secrets.env -n shopora

# 5. ArgoCD auto-syncs Shopora. Watch it:
kubectl get applications -n argocd
kubectl get pods -n shopora

# 6. get the public URL (the ALB DNS — may take a minute to appear)
kubectl get ingress -n shopora

# 7. set PUBLIC_URL to the ALB DNS (paymentservice uses it as FRONTEND_URL; without it the
#    checkout / mock-pay links point to http://localhost:4200). Commits + pushes, ArgoCD syncs:
./runbooks/set-public-url.sh

# 8. smoke test
./runbooks/post-deploy-check.sh http://<alb-dns>

# 9. Grafana
kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80   # http://localhost:3000
# login: admin / the password the bootstrap script printed (or your GRAFANA_PASSWORD)
```

After this, every `git push to main` → CI builds → opens+merges a tag PR →
ArgoCD rolls the new images. No manual deploys.

---

## Day-2 operations

**Roll back** (GitOps — the correct way with ArgoCD selfHeal):
```bash
./runbooks/gitops-rollback.sh --list            # see recent image.tag values
./runbooks/gitops-rollback.sh <short-sha>       # set tag, commit, push -> ArgoCD syncs the rollback
./runbooks/gitops-rollback.sh --kubectl         # emergency kubectl undo (pause ArgoCD sync first)
```

**Destroy everything** (do this when the demo is over):
```bash
# 1. remove what Kubernetes created for itself (ALB, EBS disks); terraform does not know them
./runbooks/pre-destroy.sh
# 2. then destroy (locally; the pipeline has no destroy on purpose)
cd infrastructure && terraform destroy
# then delete the state bucket + ECR repos if you want a full clean slate
```

---

## Cleanup (small source-repo hygiene)

1. **Remove the accidentally-committed Redis dump:**
   `git rm src/searchservice/dump.rdb` (the new `.gitignore` blocks `*.rdb` going forward).
2. **Replace the root `.gitignore`** with the new one (it covers the EKS
   artifacts: `infrastructure/.terraform/`, `*.tfstate*`, `secrets.env`, etc.).
3. **Per-service `.dockerignore` — already correct, no action needed.**
   Every deployed service already ships its own `.dockerignore` (verified
   byte-identical to the original: 13 of 15 `src/` services have one; only
   `adservice` + `loadgenerator` lack one, and they are legacy Online Boutique
   leftovers that are NOT deployed — no compose, no helm). Nothing is added or
   overwritten. The new root `.dockerignore` is the only new ignore file.
4. **`paymentservice/package.json` description** — already correct
   (`"Shopora payment service (Fawaterak test payments, REST + gRPC, Redis)"`); no change needed.

---

## Defense talking points

Each point below is formalised as an ADR in `docs/adr/` (Context / Alternatives /
Decision / Consequences).

- **Why EKS over k3s?** Managed control plane (no etcd to run), multi-AZ nodes,
  IRSA, cluster autoscaling, and manifests portable to any Kubernetes. *(ADR 0002)*
- **Why S3 state + lockfile, no DynamoDB?** Team-safe, survives machine loss;
  Terraform ≥ 1.10 locks natively via S3 conditional writes.
- **Why OIDC for GitHub?** No long-lived AWS keys in GitHub; the IAM role is
  assumable only from our repo (subject condition). Keyless. *(ADR 0006)*
- **Why IRSA for S3?** Scoped, short-lived credentials per pod instead of giving
  the whole node role S3 access. The catalog service needed **zero code change**
  — it already uses the AWS SDK default credential chain. *(ADR 0003)*
- **Why StatefulSets + PVC for the DBs (not RDS)?** Self-contained, reproducible,
  cheap for a demo; the whole shop lives in one cluster. Trade-off (stateful data
  in-cluster, no managed backups) is explicit and acceptable for the demo scope. *(ADR 0004)*
- **Why immutable ECR tags?** A commit SHA always maps to the exact same image, so
  rollback to any past SHA is always possible. The lifecycle policy only expires
  *untagged* images, on purpose.
- **Why Helm over raw manifests?** One parameterised chart for 13 services +
  3 DBs; per-env values files; ArgoCD renders it. Far less duplication than 13
  hand-written YAML files with envsubst.
- **Why ArgoCD?** The cluster converges to git (prune + selfHeal); deploy = push;
  rollback = revert in git. Sync waves guarantee DBs are up before apps. *(ADR 0005)*
- **Why is the ALB a single backend to frontend?** The frontend nginx already
  implements all path routing (incl. the Stripe webhook exact-match before
  `/api/`). Rebuilding those rules in the ALB would duplicate tested logic.
- **Why is the Secret created out of band?** Keeps secrets out of git and is
  ArgoCD-friendly (ArgoCD never touches it). For production you'd swap this for
  External Secrets Operator backed by AWS Secrets Manager.

---

## Assumptions / placeholders you must fill

| Placeholder | Where | Fill with |
|---|---|---|
| `shopora-tfstate` | `infrastructure/versions.tf` | your globally-unique S3 bucket name |
| `your-github-user/Shopora` | `infrastructure/terraform.tfvars.example` (`github_org_repo`) | your GitHub owner/repo |
| `OWNER/Shopora` | `platform/gitops/app-of-apps.yaml`, `platform/gitops/apps/shopora.yaml` | your GitHub owner/repo |
| `ACCOUNT.dkr.ecr...` / `shopora-dev-images-XXXX` / IRSA ARN | `platform/helm/shopora/values-dev.yaml` | from `terraform output` after apply |
| `secrets.env` values | copy of `platform/helm/shopora/secrets.example.env` | your real JWT/DB/SMTP/Stripe values |

Everything else has working defaults. The Terraform, Helm chart, and workflows
are checked with: `helm lint` ✔ (40 resources render), `shellcheck` ✔, `actionlint` ✔, `tofu fmt -check` ✔
and the HCL parses ✔. `terraform validate` / `plan` still have to be run against AWS by you.
