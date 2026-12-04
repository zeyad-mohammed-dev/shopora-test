# Shopora on EKS — Terraform (M1: infrastructure)

This folder replaces the old `terraform/` (single EC2 + k3s) with a **real EKS**
setup: a dedicated VPC, an EKS managed cluster, ECR, an S3 bucket for product
images, and keyless (OIDC) IAM for GitHub Actions + IRSA for in-cluster pods.

It is **M1** of the EKS migration. M2 (Helm + ArgoCD + CI) and M3 (monitoring +
smoke/rollback) build on top of the outputs here.

> **Decision for the databases:** MongoDB, PostgreSQL and Redis are **not** in
> Terraform. They run as **StatefulSets + PersistentVolumeClaims inside EKS**
> (defined in the Helm chart, M2), so the whole shop — app + data — is
> self-contained in the cluster. This matches the project requirement:
> *"all DB infra is normal containers with Persistent Volumes."*

---

## What this creates

```
            GitHub Actions (release-pipeline.yml / infrastructure-pipeline.yml)
                  │ assumes via OIDC (no static keys!)
                  ▼
   ┌──────────────────────────────────────────────────────────────┐
   │  AWS account (us-east-1)                                     │
   │                                                              │
   │  VPC 10.0.0.0/16  (module: network)                       │
   │   ├─ 3 public subnets  ── IGW ── internet   (ALB lives here) │
   │   ├─ 3 private subnets ── NAT ── internet   (nodes + DBs)    │
   │   └─ route tables                                            │
   │                                                              │
   │  EKS cluster  (module: cluster, terraform-aws-modules/eks v20)   │
   │   ├─ control plane k8s 1.36 + OIDC provider (for IRSA)       │
   │   ├─ add-ons: vpc-cni, kube-proxy, coredns, aws-ebs-csi-driver │
   │   └─ managed node group: 2 × m7i-flex.large (autoscale 1..2) │
   │                                                              │
   │  ECR  (module: registry) — 13 repos, immutable tags, scan-on-push │
   │  S3   (module: storage)  — product-images bucket (public read)    │
   │                                                              │
   │  IAM (github-oidc.tf, irsa.tf)                               │
   │   ├─ github-ecr role       (OIDC, main branch, ECR push only)│
   │   ├─ github-terraform role (OIDC, main / deploy environment) │
   │   ├─ catalog-s3 role      (IRSA for productcatalogservice)   │
   │   ├─ alb-controller role  (IRSA for the AWS LB Controller)   │
   │   └─ ebs-csi role          (IRSA for the EBS CSI add-on)     │
   └──────────────────────────────────────────────────────────────┘
```

---

## Prerequisites (on your machine)

- **Terraform >= 1.10** (required for native S3 state locking — `use_lockfile`).
  Install: <https://developer.hashicorp.com/terraform/install>
- **AWS CLI v2**, configured: `aws configure` (Access Key + Secret + region
  `us-east-1`). Verify: `aws sts get-caller-identity`.
- **kubectl** (used after the cluster is up).

---

## Step 1 — Bootstrap the state bucket (ONE TIME, manual)

Terraform cannot create the bucket that stores its own state, so create it once
by hand. Pick a **globally-unique** name and use it everywhere below.

```bash
BUCKET=shopora-tfstate           # <-- change to something unique to you
REGION=us-east-1

aws s3api create-bucket \
  --bucket "$BUCKET" --region "$REGION"

# versioning (recover overwritten state) + encryption + block public access
aws s3api put-bucket-versioning \
  --bucket "$BUCKET" \
  --versioning-configuration Status=Enabled

aws s3api put-bucket-encryption \
  --bucket "$BUCKET" \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

aws s3api put-public-access-block \
  --bucket "$BUCKET" \
  --public-access-block-configuration BlockPublicAcls=true,BlockPublicPolicy=true,IgnorePublicAcls=true,RestrictPublicBuckets=true
```

> **No DynamoDB lock table needed.** Terraform >= 1.10 locks state with S3
> conditional writes (`use_lockfile = true` in `versions.tf`). If a committee
> asks "where is your lock table?" — that is the answer.

Now put your bucket name into `versions.tf` (the `backend "s3"` block,
`bucket = "..."`).

---

## Step 2 — Configure your variables

```bash
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars` and set the **two required values**:

```hcl
github_org_repo    = "your-github-user/Shopora"   # owner/name of YOUR repo
cluster_admin_arns = ["arn:aws:iam::123456789012:user/your-iam-user"]   # who may run kubectl
```

Get your ARN with `aws sts get-caller-identity --query Arn --output text`. Without it nobody
could use `kubectl` on the cluster, so Terraform refuses to run when it is empty.
`terraform.tfvars` is git-ignored (it holds your own ARNs).

Everything else has a sensible default. Optional knobs (already in the file):
`nat_gateway_count` (1 = cheaper dev, 3 = HA), `node_instance_types`,
`desired/min/max_size`, `cluster_endpoint_public_access_cidrs` (restrict to your
IP for prod).

---

## Step 3 — Plan and apply

```bash
cd infrastructure

terraform init      # connects to the S3 backend + downloads providers
terraform validate  # static check
terraform plan      # review what will be created (~45 resources)
terraform apply     # ~15-20 minutes (EKS control plane + node group)
```

When it finishes, note the outputs — you will need them in M2:

```bash
terraform output                    # all outputs
terraform output -raw configure_kubectl | sh   # point kubectl at the cluster
terraform output ecr_repository_urls            # registry prefix for Helm values
terraform output github_ecr_role_arn            # GitHub variable AWS_ROLE_ARN (push to ECR)
terraform output github_terraform_role_arn      # GitHub variable AWS_TF_ROLE_ARN (infra pipeline)
terraform output catalog_s3_role_arn            # annotate the catalog ServiceAccount
terraform output alb_controller_role_arn        # used by the ALB controller Helm install
terraform output images_bucket_name             # S3_BUCKET env for the catalog service
```

---

## Step 4 — Wire GitHub (keyless CI)

In your GitHub repo **Settings → Secrets and variables → Actions → Variables**
(not secrets — these are non-sensitive):

| Variable | Value |
|---|---|
| `AWS_ROLE_ARN` | `terraform output -raw github_ecr_role_arn` |
| `AWS_TF_ROLE_ARN` | `terraform output -raw github_terraform_role_arn` |
| `TF_CLUSTER_ADMIN_ARNS` | JSON list, e.g. `["arn:aws:iam::123456789012:user/your-iam-user"]` |
| `AWS_REGION` | `us-east-1` |
| `ECR_REGISTRY` | the account ECR prefix, e.g. `478076836952.dkr.ecr.us-east-1.amazonaws.com/shopora` |

No long-lived AWS keys in GitHub. Both roles can only be assumed from the **main branch**
of your repo; the Terraform role also from the GitHub Environment `deploy`. Create that
Environment (Settings → Environments → New environment → `deploy`) and add yourself as a
required reviewer: the `apply` job of the infrastructure pipeline waits for your approval.
The **first** `terraform apply` is done from your laptop because the roles do not exist yet.

---

## How this maps into the Shopora repo

This folder (`infrastructure/`) replaces the old `terraform/` directory (delete the old one):

```
Shopora/
├── infrastructure/
│   ├── versions.tf  providers.tf  variables.tf  outputs.tf  main.tf
│   ├── github-oidc.tf  irsa.tf  iam_alb_controller.json  terraform.tfvars.example
│   └── modules/{network,registry,cluster,storage}/
├── src/                       ← unchanged (the application)
└── ...                        ← Helm + platform/gitops + .github/workflows come in M2/M3
```

`terraform.tfvars` and `terraform.tfstate*` are already in `.gitignore` of the
original project; keep them ignored.

---

## Cost note

This is designed for a **short-lived demo** (≈1 hour for the discussion). The
expensive parts while it runs:

- EKS control plane: ~$0.10/h
- 2 × m7i-flex.large nodes: ~$0.19/h
- 1 NAT Gateway: ~$0.045/h (+ a few cents data)
- ALB (created in M2): ~$0.025/h
- S3 + ECR: cents

So roughly **$0.40/hour (about $9–10 per day)**. On an AWS **Free plan** this comes out of your $100–200 credit and the account is closed when it runs out, so run `./runbooks/preflight-free-tier.sh` first and destroy as soon as the demo is over. **Always destroy when done, in this order:**

```bash
./runbooks/pre-destroy.sh                 # removes the ALB + EBS disks Kubernetes created (Terraform does not know them)
cd infrastructure && terraform destroy    # then EKS, VPC, ECR repos, S3 bucket, ...
```

Skipping the first line makes `terraform destroy` hang on the VPC and leaves EBS disks that keep costing money.

---

## What is NOT in M1 (comes next)

| Concern | Where |
|---|---|
| DBs (Mongo + Postgres + Redis) as StatefulSets + PVC | Helm chart, **M2** |
| All 13 Shopora services as Deployments/Services/HPA | Helm chart, **M2** |
| Ingress (`/` → frontend, `/api/*` → gateway) via ALB | Helm chart + ALB controller install, **M2** |
| AWS Load Balancer Controller install (uses the role from `irsa.tf`) | Helm, **M2** |
| ArgoCD GitOps (app-of-apps, auto-sync) | **M2** |
| CI: test + Trivy/Gitleaks/Sonar + build/push to ECR + tag PR | `.github/workflows`, **M2** |
| Prometheus + Grafana + alerts + dashboard (migrated from the old project) | **M3** |
| Smoke test + auto-rollback (migrated from the old project) | **M3** |

---

## Defense talking points (M1)

- **Why EKS and not k3s on one EC2?** Managed control plane, multi-AZ nodes,
  IRSA, cluster autoscaling, the manifests are portable, and EKS is the
  industry-standard managed Kubernetes.
- **Why is state in S3 + lockfile and not local?** Team-safe (locking), survives
  machine loss, and Terraform >= 1.10 does locking natively via S3 conditional
  writes — no DynamoDB.
- **Why OIDC for GitHub?** No long-lived AWS keys stored in GitHub; the IAM roles
  are assumable only from the main branch of our repo (exact subject condition), and
  the image-push role can do nothing except push to our ECR repos.
- **Why IRSA for S3?** The catalog pod gets scoped, short-lived credentials
  instead of giving the whole node role S3 access. The service needed **zero code
  change** because it already uses the AWS SDK default credential chain.
- **Why StatefulSets + PVC for the DBs (not RDS)?** Self-contained, reproducible,
  cheap for a demo, and the whole shop lives in one cluster. Trade-off (stateful
  data in-cluster, no managed backups) is acceptable for the demo scope and is
  called out explicitly.
- **Why immutable ECR tags?** A given commit SHA always maps to the exact same
  image, so rollback to any past SHA is always possible — the lifecycle policy
  only expires *untagged* images on purpose.
