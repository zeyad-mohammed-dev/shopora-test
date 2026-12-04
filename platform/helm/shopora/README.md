# Shopora Helm chart

Deploys the full Shopora platform to EKS in namespace `shopora`:

- **13 microservices** (Deployments + Services; HPAs for the 5 busiest)
- **3 databases** — MongoDB, PostgreSQL, Redis — as **StatefulSets + PVCs**
  in-cluster (no RDS/ElastiCache, per the project decision)
- **1 ConfigMap** (`shopora-config`) with every inter-service address
- **1 Secret** (`shopora-secrets`, created out of band — see below)
- **1 ALB Ingress** → frontend (nginx does all path routing)

```
ALB ──> frontend:8080 (nginx)
            ├── /                       -> Angular SPA
            ├── /api/                   -> gateway:8080
            ├── /api/payments/webhook   -> paymentservice:8080  (exact, before /api/)
            └── /uploads/               -> gateway:8080 -> productcatalogservice
```

## Files

```
platform/helm/shopora/
├── Chart.yaml
├── values.yaml            # defaults (non-secret); image.registry/tag empty
├── values-dev.yaml        # env overrides (registry, tag, S3 bucket, IRSA ARN) — from terraform output
├── secrets.example.env    # template for the shopora-secrets Secret (create once, out of band)
└── templates/
    ├── _helpers.tpl        configmap  secret  serviceaccount
    ├── mongo.yaml  postgres.yaml  redis.yaml   (StatefulSet + headless Service + PVC)
    ├── deployment.yaml  service.yaml  hpa.yaml  (loop over the 13 services)
    ├── ingress.yaml        (ALB -> frontend)
    └── NOTES.txt
```

Sync waves (ArgoCD orders them): config/secret/SA `-2` → DBs `-1`
→ apps/services/HPA `0` → ingress `1`. So databases are healthy before any app starts.

## Deploy

### Option A — ArgoCD (recommended; see `platform/gitops/`)

ArgoCD points at `platform/helm/shopora` with `valueFiles: [values.yaml, values-dev.yaml]`.
Push to main → ArgoCD syncs. The CI `update-manifests` job bumps `image.tag` in
`values-dev.yaml` and opens a PR; ArgoCD picks it up on merge.

### Option B — manual helm install

```bash
# 1. fill values-dev.yaml from terraform outputs (registry, S3_BUCKET, IRSA ARN)
# 2. create the namespace and the secret FIRST (the chart does not create the Namespace;
#    ArgoCD creates it with CreateNamespace=true, for a manual install we do it here)
kubectl create namespace shopora
cp platform/helm/shopora/secrets.example.env platform/helm/shopora/secrets.env   # edit it
kubectl create secret generic shopora-secrets \
  --from-env-file=platform/helm/shopora/secrets.env -n shopora
# 3. install (needs the gp3 StorageClass + EBS CSI driver: see runbooks/cluster-bootstrap.sh)
helm install shopora ./platform/helm/shopora \
  -f platform/helm/shopora/values.yaml \
  -f platform/helm/shopora/values-dev.yaml -n shopora
```

## Secrets handling

Secrets are NOT in git. `values.yaml` has `secrets.create: false`, so the chart
expects a pre-created `shopora-secrets` Secret (created from `secrets.example.env`).
This is ArgoCD-friendly and keeps credentials out of the repo. For production you
would swap this for External Secrets Operator backed by AWS Secrets Manager.

## Per-service facts (source: the existing k8s manifests + source code)

| service | port | probe | DB | metrics | HPA |
|---|---|---|---|---|---|
| frontend | 8080 | http `/` | – | – | 1–3 |
| gateway | 8080 | http `/health` | redis | yes | 1–4 |
| authservice | 8080 | http `/health` | mongo+redis | yes | 1–3 |
| ordersservice | 8080 | http `/health` | postgres | yes | 1–3 |
| productcatalogservice | 8080+grpc 3550 | http `/health` | mongo+redis+s3 | yes | 1–3 |
| searchservice | 8080 | http `/health` | mongo+redis | yes | – |
| paymentservice | 8080+grpc 50051 | http `/health` | redis | yes | – |
| cartservice | 7070 | tcp | redis | – | – |
| checkoutservice | 5050 | tcp | – | – | – |
| currencyservice | 7000 | tcp | – | – | – |
| emailservice | 8080 | tcp | – | – | – |
| recommendationservice | 8080 | tcp | – | – | – |
| shippingservice | 50051 | tcp | – | – | – |

`productcatalogservice` uses IRSA (a ServiceAccount annotated with the S3 role ARN
from `terraform output catalog_s3_role_arn`) — no AWS keys in env, zero code change
(the service already uses the AWS SDK default credential chain).
