# RUNBOOK — Shopora على EKS من الصفر للعرض

> دليل تنفيذي خطوة بخطوة: من فك الـ zip لحد ما المتجر يشتغل على ALB عام،
> وبعدها إزاي تعرضه، وأخيراً إزاي تدمر كل حاجة عشان متدفعش.
> كل أمر وكل قيمة وكل placeholder هنا مأخوذ من الملفات الفعلية في الـ repo
> (terraform / helm / platform/gitops / CI / scripts) — مش مفبرك.
>
> اللغة: الشرح بالعامية المصرية، الأوامر والمسارات والأسماء التقنية بالإنجليزي زي ما هي.

---

## جدول المحتويات

0. [قبل ما تبدأ — المتطلبات والتكلفة](#0-قبل-ما-تبدأ--المتطلبات-والتكلفة)
1. [فك الـ zip وجهّز الـ repo](#1-فك ال-zip-وجهز-ال-repo)
2. [أنشئ bucket الـ Terraform state](#2-أنشئ-bucket-ال-terraform-state-مرة-واحدة)
3. [املأ terraform.tfvars](#3-املأ-terraformtfvars)
4. [terraform apply — ابنِ البنية التحتية](#4-terraform-apply--ابن-البنية-التحتية-15-20-دقيقة)
5. [وجّه kubectl للـ cluster](#5-وجّه-kubectl-لل-cluster)
6. [املأ values-dev.yaml من الـ outputs](#6-املأ-values-devyaml-من-ال-outputs)
7. [عدّل روابط ArgoCD](#7-عدّل-روابط-argocd-find-replace)
8. [جهّز GitHub variables + secrets](#8-جهز-github-variables--secrets)
9. [ادفع الكود لـ main (يشغّل CI)](#9-ادفع-الكود-ل-main-يشغل-ci)
10. [cluster-bootstrap.sh — جهّز الـ cluster](#10-cluster-bootstrapsh--جهز-ال-cluster-مرة-واحدة)
11. [أنشئ shopora-secrets](#11-أنشئ-shopora-secrets-out-of-band)
12. [انتظر CI يخلّص ويحدّث image.tag](#12-انتظر-ci-يخلص-ويحدّث-imagetag-15-دقيقة)
13. [تابع الـ deploy لحد ما يخلّص](#13-تابع-ال-deploy-لحد-ما-يخلص)
14. [خد الـ public URL (ALB DNS)](#14-خد-ال-public-url-alb-dns)
15. [حدّث PUBLIC_URL (مهم لصفحة الدفع)](#15-حدّث-public_url-مهم-لصفحة-الدفع)
16. [smoke test](#16-smoke-test)
17. [العرض (Demo) — إيه اللي تظهره](#17-العرض-demo--إيه-اللي-تظهره)
18. [Day-2 — rollback](#18-day-2--rollback)
19. [التدمير (بعد العرض)](#19-التدمير-بعد-العرض)
20. [Troubleshooting](#20-troubleshooting)
21. [جدول الـ placeholders (مرجع سريع)](#21-جدول-ال-placeholders-مرجع-سريع)

---

## 0. قبل ما تبدأ — المتطلبات والتكلفة

### الأدوات اللازمة (على جهازك)

| الأداة | الإصدار | ليه | تأكد |
|---|---|---|---|
| **AWS CLI v2** | ≥ 2.x | ينشئ state bucket، يشغّل terraform، يعرّض kubeconfig | `aws --version` |
| **terraform** | **≥ 1.10** | الـ state locking بيستخدم native S3 lockfile (محتاج 1.10+) | `terraform version` |
| **kubectl** | ≥ 1.35 | يتعامل مع الـ cluster | `kubectl version --client` |
| **helm** | v3 | bootstrap بيستخدمه لتثبيت الـ controllers | `helm version` |
| **docker** | أي | لو هتبني صور يدويًا (الـ CI بيبنيها أوتوماتيك) | `docker --version` |
| **git** | أي | الـ repo + الـ GitOps rollback | `git --version` |
| **gh CLI** (اختياري) | أي | عشان تحط GitHub vars/secrets من السطر | `gh --version` |
| **yq** (اختياري) | أي | gitops-rollback.sh بيستخدمه (لو مش موجود بيـfallback لـ python) | `yq --version` |
| **curl** | أي | smoke test | `curl --version` |

تثبيت سريع (Ubuntu/Debian):
```bash
# aws cli
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o /tmp/aws.zip && unzip -q /tmp/aws.zip -d /tmp && sudo /tmp/aws/install
# terraform 1.10
TERRAFORM_VER=1.10.5
curl -fsSL "https://releases.hashicorp.com/terraform/${TERRAFORM_VER}/terraform_${TERRAFORM_VER}_linux_amd64.zip" -o /tmp/tf.zip && unzip -q /tmp/tf.zip -d /tmp && sudo mv /tmp/terraform /usr/local/bin/
# kubectl
curl -fsSL "https://dl.k8s.io/release/$(curl -sL https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl" -o /tmp/kubectl && sudo install -o root -g root -m 0755 /tmp/kubectl /usr/local/bin/kubectl
# helm
curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
```

### حساب AWS
محتاج AWS account فيه صلاحيات تخلق: VPC + subnets + NAT gateway + EKS cluster + ECR repos + S3 buckets + IAM roles/providers. يعني تقريبًا admin أو `AdministratorAccess` (للـ demo كده تمام). لو شغّال بـ IAM user، اعمل access key و:
```bash
aws configure   # AWS Access Key ID + Secret + region=us-east-1 + output=json
aws sts get-caller-identity   # يتطبع Account ID — هتستخدمه في الـ ECR prefix
```

### حساب GitHub
repo على GitHub (public أو private). هتنشئه فارغ في خطوة 1.

### حساب AWS Free plan (اقرأها قبل ما تبني أي حاجة)

لو حسابك على الـ **Free plan** (الحسابات الجديدة بعد يوليو 2025):

- بتاخد **$100 credit** (ممكن تكسب لحد $100 تانيين بأنشطة زي "اعمل AWS Budget") لمدة **6 شهور**. مفيش فاتورة، بس لما الـ credit يخلص أو الـ 6 شهور يعدّوا **الحساب بيتقفل** وبتخسر الـ resources. يعني كل ساعة شغّالة بتاكل من رصيدك، ومش بتتحاسب كاش.
- الخدمات اللي المشروع بيستخدمها (EKS و EC2 و EBS و ECR و ELB و S3) AWS بتقول إنها متاحة على الـ Free plan (ECS كمان متاح بس مش مستخدم). **مفيهاش "مجاني"، كلها بتتخصم من الـ credit.** تأكد من قايمة الخدمات المتاحة لحسابك في صفحة AWS Free Tier.
- الـ EC2 على الـ Free plan محدود بأنواع معينة (`t3.small` و `t8i.micro` و `t8i.small` و `c7i-flex.large` و `m7i-flex.large` عندك). **اخترنا `m7i-flex.large` × 2**: 2 vCPU و8 GiB لكل node. باقي الأنواع ماينفعوش: الـ node بيشيل عدد pods محدود (عشان الـ IPs بتاعة الـ pods بتيجي من الـ network interfaces): `t3.small` و`t8i.small` بيشيلوا 11 pod و`*.micro` 4، و`c7i-flex.large` بيشيل 29 بس ذاكرته 4 GiB. إحنا محتاجين حوالي 40–50 pod (13 service و3 databases و ArgoCD و monitoring وإضافات الـ cluster)، و`m7i-flex.large` بيشيل 29 pod، يعني 58 على الـ 2 nodes.
- **الـ vCPU quota:** الحساب الجديد غالبًا عنده quota صغيرة (حوالي 5 vCPUs لـ Standard instances). 2 nodes × 2 vCPU = 4، يعني داخلين بالعافية. عشان كده `max_size = 2`. اتأكد من الرقم عندك بالـ preflight تحت.
- الـ **NAT Gateway** والـ **ALB** والـ **EKS control plane** والـ **IPv4 العامة** مش مجانيين، وبيتخصموا من الـ credit.

**تقدير التكلفة** (تقريبي، من الأسعار اللي بعتّها وأسعار AWS المعتادة، اتأكد من Billing):

| البند | تقريبًا في اليوم |
|---|---|
| EKS control plane (~$0.10/ساعة) | ~$2.4 |
| 2× m7i-flex.large (~$0.096/ساعة للواحد) | ~$4.6 |
| NAT Gateway (~$0.045/ساعة + data) | ~$1.1 |
| ALB + عناوين IPv4 عامة | ~$1.1 |
| أقراص EBS (nodes + PVCs) | ~$0.15 |
| **الإجمالي** | **~$9–10/يوم (~$0.4/ساعة)** |

يعني الـ $100 بتكفي حوالي **10 أيام** شغّالة بشكل متواصل، والـ $200 حوالي 20 يوم. **ماتسيبش الـ cluster شغّال بالليل.** الخطة العملية: ابنِ الـ stack قبل التسليم/التجربة بيوم، جرّب، وادمّر (خطوة 19) على طول. بناء كامل بياخد حوالي 30–40 دقيقة، وساعتين تجربة بيكلّفوا أقل من $1. وكمان اعمل **AWS Budget** (من Billing → Budgets، ومفيد كمان كنشاط بيدّيك credit إضافي) عشان يبعتلك تنبيه.

قبل `terraform apply` شغّل الفحص ده (بيقرا بس، مابيعملش حاجة):

```bash
./runbooks/preflight-free-tier.sh us-east-1     # اكتب الـ region بتاعك
```
بيتأكد إن `m7i-flex.large` مؤهل في الـ region بتاعك، وإنه موجود في الـ Availability Zones اللي في `availability_zones`، وإن الـ vCPU quota تكفي، وإن إصدار k8s لسه متاح. أي `[WARN]` لازم تظبطه الأول (لو النوع مش متاح في الـ region بتاعك غيّر `node_instance_types` أو الـ region).

> ⚠️ الـ region الافتراضي `us-east-1`. لو غيّرته، غيّر `aws_region` و `availability_zones` في `terraform.tfvars` **و** الـ `region` في backend بتاع `versions.tf` **و** المتغير `AWS_REGION` في GitHub. الـ bootstrap بيقرا الـ region من `terraform output aws_region`.

---

## 1. فك الـ zip وجهّز الـ repo

```bash
# 1. فك الـ zip في أي مكان (مثلاً ~/projects)
unzip shopora-complete.zip        # هيطلع مجلد Shopora/
cd Shopora

# 2. شوف البنية
ls -la
# لازم تشوف: infrastructure/  platform/  runbooks/  docs/  .github/  src/  compose.yaml  README.md  ...

# 3. اعمل git repo
git init -b main
git add .
git commit -m "initial: Shopora on EKS (app + DevOps)"
```

**على GitHub:** اعمل repo فارغ جديد اسمه `Shopora` (أو أي اسم، بس افتكر الـ owner/name). **ما تدفعش push كمان** — فيه تعديلات لازم تعملها الأول (خطوات 2–7)، ولو دخلت دلوقتي CI هيشتغل قبل ما الـ GitHub vars تكون موجودة ويفشل.

سجّل الـ owner/name بتاعك (هتستخدمه كذا مرة):
```bash
GH_REPO="your-github-user/Shopora"   # ← بدّلها بقيمتك الحقيقية
```

---

## 2. أنشئ bucket الـ Terraform state (مرة واحدة)

Terraform ما يقدرش يخلق الـ bucket اللي بيخزّن الـ state بتاعه (chicken-and-egg). فخلقه يدوي مرة واحدة:

```bash
# اسم globally-unique (حط أي حاجة مميزة ليك)
BUCKET="shopora-tfstate-$(aws sts get-caller-identity --query Account --output text)-dev"

aws s3api create-bucket --bucket "$BUCKET" --region us-east-1
aws s3api put-bucket-versioning --bucket "$BUCKET" \
  --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket "$BUCKET" \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
aws s3api put-public-access-block --bucket "$BUCKET" \
  --public-access-block-configuration BlockPublicAcls=true,BlockPublicPolicy=true,IgnorePublicAcls=true,RestrictPublicBuckets=true

echo "state bucket = $BUCKET"   # سجّلها
```

حط اسم الـ bucket في `infrastructure/versions.tf` (السطر `bucket =`):

```bash
# افتح infrastructure/versions.tf وغيّر:
#   bucket = "shopora-tfstate"          ← القيمة الافتراضية
# إلى:
#   bucket = "<اسم الـ bucket اللي عملته فوق>"
```
مثلاً:
```diff
   backend "s3" {
-    bucket       = "shopora-tfstate"
+    bucket       = "shopora-tfstate-123456789012-dev"
     key          = "shopora/dev/terraform.tfstate"
     region       = "us-east-1"
     encrypt      = true
     use_lockfile = true
   }
```
> مفيش DynamoDB — Terraform ≥ 1.10 بيـlock الـ state نيتيف عبر S3 conditional writes (`use_lockfile = true`).

---

## 3. املأ terraform.tfvars

فيه **قيمتين مطلوبين**: `github_org_repo` (الـ repo اللي مسموح له يـassume الـ OIDC roles) و`cluster_admin_arns` (مين يقدر يعمل `kubectl` على الـ cluster). الباقي كله defaults كويسة للـ demo.

```bash
cd infrastructure
cp terraform.tfvars.example terraform.tfvars
```

افتح `terraform.tfvars` وعدّل سطر واحد:
```diff
- github_org_repo = "your-github-user/Shopora"
+ github_org_repo = "your-github-user/Shopora"   # ← حط owner/name الحقيقي بتاعك
```

جيب الـ ARN بتاعك وحطه:
```bash
aws sts get-caller-identity --query Arn --output text
# مثلاً arn:aws:iam::123456789012:user/zeyad
```
```hcl
cluster_admin_arns = ["arn:aws:iam::123456789012:user/zeyad"]
```
> ⚠️ من غير `cluster_admin_arns` مفيش حد هيقدر يستخدم kubectl على الـ cluster، عشان كده Terraform بيرفض يكمّل لو فاضية. الملف `terraform.tfvars` متجاهل في git (فيه الـ ARNs بتاعتك).

> ⚠️ القيمة دي لازم تطابق الـ repo اللي هتعمله على GitHub **بالظبط** (case-sensitive)، لأنها بتـscope الـ IAM role بحيث ما يقدرش يـassumeه غير repo بتاعك.

ماتقلّلش `desired_size` عن 2: الـ pods (حوالي 40–50) مش هتدخل على node واحدة (الحد 29 pod للـ `m7i-flex.large`). وماتغيّرش النوع لـ `t3.small` أو `*.micro` (Terraform نفسه بيرفض الأنواع الصغيرة).

---

## 4. terraform apply — ابنِ البنية التحتية (15–20 دقيقة)

```bash
cd infrastructure
terraform init          # بياخد الـ providers + يـconfigure الـ S3 backend
terraform validate      # لازم: "Success! The configuration is valid."
terraform plan          # اقرا الـ plan (~50-60 resource)
terraform apply         # اكتب yes. المفروض: "Apply complete! ..."
```

### إيه اللي اتخلق
- **VPC** `10.0.0.0/16` + 3 public subnets (us-east-1a/b/c) + 3 private subnets + IGW + 1 NAT gateway + route tables
- **EKS cluster** اسمه **`shopora-dev`** (k8s 1.36)، public + private API endpoint، OIDC provider (لـ IRSA)
- **Managed node group**: 2× **m7i-flex.large** (min 1 / max 2)، AMI AL2023، في الـ private subnets
- **EKS add-ons**: vpc-cni, kube-proxy, coredns, و**aws-ebs-csi-driver** (من غيره الـ PVCs بتاعة الـ databases مش بتتعمل)
- **13 ECR repos**: `shopora/<service>` لكل service (immutable tags + scan-on-push + lifecycle بيمسح untagged بس)
- **S3 bucket** لصور المنتجات: `shopora-dev-images-<hex>` (public-read لـ `products/*` و `categories/*`، versioning on)
- **IAM roles** (5): `github-ecr` (OIDC، من main بس، يعمل push للـ ECR وبس)، `github-terraform` (OIDC، من main أو الـ Environment `deploy`)، `catalog-s3` (IRSA للـ productcatalogservice)، `alb-controller` (IRSA لـ AWS Load Balancer Controller، بالـ policy الرسمية من AWS)، `ebs-csi` (IRSA للـ EBS CSI driver)
- **GitHub OIDC provider** (مستقل عن بتاع الـ cluster)

### اقرأ الـ outputs (محتاجها في الخطوات الجاية)
```bash
terraform output
```
الـ outputs المهمة (اسمها بالظبط):
| الـ output | هتستخدمه فين |
|---|---|
| `eks_cluster_name` | خطوة 5 (kubeconfig) — القيمة `shopora-dev` |
| `ecr_repository_urls` | خطوة 6 (image.registry) + خطوة 8 (ECR_REGISTRY) |
| `images_bucket_name` | خطوة 6 (config.S3_BUCKET) + خطوة 11 (S3_PUBLIC_BASE_URL) |
| `catalog_s3_role_arn` | خطوة 6 (IRSA annotation) |
| `github_ecr_role_arn` | خطوة 8 (AWS_ROLE_ARN) |
| `github_terraform_role_arn` | خطوة 8 (AWS_TF_ROLE_ARN) |
| `configure_kubectl` | خطوة 5 (أمر جاهز) |

احفظهم في متغيرات عشان تستخدمها:
```bash
CLUSTER=$(terraform output -raw eks_cluster_name)
ECR_PREFIX=$(terraform output -raw ecr_repository_urls | grep -oE '"[a-z0-9.-]+\.dkr\.ecr\.[a-z0-9-]+\.amazonaws\.com/shopora"' | head -1 | tr -d '"')
# أو أبسط: خد أي URL واشيل الـ /<service> من الآخر:
terraform output -raw ecr_repository_urls   # map كامل، شوف الـ prefix
S3_BUCKET=$(terraform output -raw images_bucket_name)
CATALOG_ROLE=$(terraform output -raw catalog_s3_role_arn)
GH_ECR_ROLE=$(terraform output -raw github_ecr_role_arn)
GH_TF_ROLE=$(terraform output -raw github_terraform_role_arn)
echo "cluster=$CLUSTER  ecr_prefix=$ECR_PREFIX  bucket=$S3_BUCKET"
echo "catalog_role=$CATALOG_ROLE  ecr_role=$GH_ECR_ROLE  tf_role=$GH_TF_ROLE"
```
الـ ECR prefix هيبقى شكل: `123456789012.dkr.ecr.us-east-1.amazonaws.com/shopora` (الـ account ID هو بتاعك).

---

## 5. وجّه kubectl للـ cluster

```bash
terraform output -raw configure_kubectl | sh
# أو يدوي:
# aws eks update-kubeconfig --region us-east-1 --name shopora-dev

kubectl get nodes    # لازم تشوف 2 nodes، Status=Ready
```

---

## 6. املأ values-dev.yaml من الـ outputs

افتح `platform/helm/shopora/values-dev.yaml` وعدّل 3 قيم (كلها من `terraform output`، مش secret، آمن تـcommitها):

```yaml
image:
  registry: "123456789012.dkr.ecr.us-east-1.amazonaws.com/shopora"  # ← الـ ECR prefix من خطوة 4
  tag: "initial"   # سيبها "initial" — الـ CI هيعمله update للـ SHA الحقيقي في خطوة 12

config:
  PUBLIC_URL: ""   # هتملأها بعد ما ALB DNS يظهر (خطوة 15)؛ "" تمام للـ mock payments
  S3_BUCKET: "shopora-dev-images-abc12345"   # ← terraform output images_bucket_name
  S3_REGION: us-east-1

irsa:
  catalogAnnotations:
    "eks.amazonaws.com/role-arn": "arn:aws:iam::123456789012:role/shopora-catalog-s3"  # ← terraform output catalog_s3_role_arn
```

> الـ `registry` لازم يكون **الـ prefix بس** (لحد `/shopora` بدون اسم الـ service) — الـ Helm template بيـconcat: `registry/<service>:tag`. مثال نهائي للصورة: `123456789012.dkr.ecr.us-east-1.amazonaws.com/shopora/gateway:a1b2c3d`.

---

## 7. عدّل روابط ArgoCD (find-replace)

الـ ArgoCD بـpull الـ manifests من git، فلازم الروابط تكون بتاعتك. في ملفين:

- `platform/gitops/app-of-apps.yaml`
- `platform/gitops/apps/shopora.yaml`

بدّل `OWNER/Shopora` بـ owner/name الحقيقي:
```bash
# لو عاوز تعملها بـ sed:
sed -i 's|OWNER/Shopora|your-github-user/Shopora|g' platform/gitops/app-of-apps.yaml platform/gitops/apps/shopora.yaml

# تحقق:
grep -n 'repoURL' platform/gitops/app-of-apps.yaml platform/gitops/apps/shopora.yaml
# لازم النتيجة: https://github.com/your-github-user/Shopora.git
```

> ملاحظة: `cluster-bootstrap.sh` بيتأكد إن مفيش `OWNER/Shopora` باقي، ولو لقى هيوقف ويعمل exit — فمهم الخطوة دي قبل الـ bootstrap.

---

## 8. جهّز GitHub variables + secrets

روح على GitHub: **Settings → Secrets and variables → Actions**.

### Variables (مش secret)
| الـ Variable | القيمة | مصدرها |
|---|---|---|
| `AWS_ROLE_ARN` | `arn:aws:iam::<account>:role/shopora-github-ecr` | `terraform output github_ecr_role_arn` (push للـ ECR بس) |
| `AWS_TF_ROLE_ARN` | `arn:aws:iam::<account>:role/shopora-github-terraform` | `terraform output github_terraform_role_arn` (للـ infra pipeline) |
| `TF_CLUSTER_ADMIN_ARNS` | `["arn:aws:iam::<account>:user/<اسمك>"]` (JSON list) | نفس قيمة `cluster_admin_arns` (للـ infra pipeline بس) |
| `AWS_REGION` | `us-east-1` | ثابت |
| `ECR_REGISTRY` | `123456789012.dkr.ecr.us-east-1.amazonaws.com/shopora` | نفس الـ prefix من خطوة 6 |
| `ENABLE_SONAR` | `true` | بس لو عندك SonarCloud account (سيبها فاضية/مش موجودة لو لأ) |

### Secrets
| الـ Secret | الاستخدام |
|---|---|
| `PAT_TOKEN` | GitHub Personal Access Token بصلاحيات `repo` + `pull-requests:write` (الـ CI بيستخدمه يفتح+يدمج PR الـ image tag في خطوة 12) |
| `SONAR_TOKEN` | بس لو `ENABLE_SONAR=true` |

**إزاي تعمل PAT_TOKEN:** GitHub → Settings → Developer settings → Personal access tokens → Tokens (classic) → Generate new token → علّم `repo` (و`workflow` لو حبيت). انسخ الـ token (هيظهر مرة واحدة).

### عبر gh CLI (أسرع)
```bash
gh variable set AWS_ROLE_ARN      --body "$GH_ECR_ROLE"
gh variable set AWS_TF_ROLE_ARN   --body "$GH_TF_ROLE"
gh variable set AWS_REGION     --body "us-east-1"
gh variable set ECR_REGISTRY   --body "$ECR_PREFIX"
# JSON list بنفس الـ ARN اللي حطيته في cluster_admin_arns (للـ infra pipeline)
gh variable set TF_CLUSTER_ADMIN_ARNS --body '["arn:aws:iam::<account>:user/<اسمك>"]'
gh secret set PAT_TOKEN        < pat_token.txt   # أو هيدخللك تكتبه
```

### الـ Environment بتاع الـ infra pipeline (مرة واحدة)
**Settings → Environments → New environment** واسمها `deploy`، وضيف نفسك في **Required reviewers**. الـ job بتاع `terraform apply` بيستنى موافقتك قبل ما يشتغل. (الـ role بتاع Terraform بيثق في `main` وفي الـ Environment ده بس، يعني مفيش branch تاني يقدر يستخدمه.)

### إعداد مهم في إعدادات الـ repo
روح **Settings → Actions → General**:
1. **Workflow permissions → "Read and write permissions"** (أو سيبها read-only — الـ jobs فيها `permissions:` explicit فبتـoverride).
2. ✅ علّم **"Allow GitHub Actions to create and approve pull requests"** (ده لازم يكون ON عشان الـ update-manifests job يقدر يفتح PR).

> مفيش long-lived AWS keys في GitHub إطلاقًا — الـ CI بيتوثق عبر OIDC (keyless). الـ roles القديمة `GHCR_*` و `SHOPORA_SECRETS_ENV` بتوع الـ k3s مش محتاجينها.

---

## 9. ادفع الكود لـ main (يشغّل CI)

دلوقت بعد ما خلّصت التعديلات (versions.tf, tfvars, values-dev.yaml, platform/gitops/*.yaml):

```bash
cd /path/to/Shopora
git add -A
git commit -m "configure: state bucket, tfvars, values-dev, argo repo urls"

# اربط الـ remote وادفع
git remote add origin https://github.com/your-github-user/Shopora.git
git push -u origin main
```

الـ push ده هيشغّل **`release-pipeline.yml`** على GitHub Actions. الـ pipeline بيعمل:
1. **test** — unit tests للـ 6 services الـ Node (مع sidecars: redis + mongo + postgres)
2. **validate** — `docker compose config` + helm template + kubeconform على الـ manifests + shellcheck على الـ scripts
3. **trivy-config** — scan للـ Dockerfiles لكل service (report, لا يفشل)
4. **gitleaks** — scan للـ secrets في الـ history
5. **sonar** (اختياري لو `ENABLE_SONAR=true`)
6. **build-scan-push** — بني الـ 13 image، Trivy image scan (يفشل لو في CRITICAL)، push لـ ECR بـ tag = أول 7 chars من الـ commit SHA (**keyless OIDC**)
7. **update-manifests** — بيـyq `.image.tag = "<sha>"` في `values-dev.yaml`، يفتح PR، ويدمجه أوتوماتيك

خلّي الـ CI شغال في الخلفية وكمّل خطوة 10 بالتوازي. (هترجع تتابعه في خطوة 12.)

> ملاحظة: الـ pipeline بيتجاهل أي push بيغيّر ملفات جوه `platform/` و`infrastructure/` و`runbooks/` و`docs/` أو ملفات `.md` بس. ده مقصود: PR الـ image tag والـ rollback و`set-public-url.sh` بيعدّلوا `platform/helm/shopora/values-dev.yaml`، ولو الـ pipeline اشتغل عليهم هيبني كل حاجة من تاني (loop لا نهائي) ويكتب فوق الـ rollback. كمان لو عملت re-run لنفس الـ commit، الصور اللي موجودة في ECR بتتخطى (الـ tags immutable).

> لو الـ CI فشل في build-scan-push بسبب "not authorized to perform sts:AssumeRoleWithWebIdentity" → راجع إن `AWS_ROLE_ARN` صح، وإن `github_org_repo` في tfvars يطابق الـ repo بالظبط (لو فيه فرق حتى في case الـ role مش هيتـassume). ولو الـ repo private اتأكد إن الـ PAT عنده `repo`.

---

## 10. cluster-bootstrap.sh — جهّز الـ cluster (مرة واحدة)

```bash
cd /path/to/Shopora
./runbooks/cluster-bootstrap.sh
```

الـ script بيعمل (بالترتيب):
0. **الـ storage:** بيستنى الـ EBS CSI add-on ويعمل StorageClass اسمه `gp3` (من غيره الـ PVCs مش هتتعمل ومفيش database هتشتغل). وبيرفض يكمّل لو لسه فيه placeholders (`OWNER/Shopora` أو `ACCOUNT`/`XXXX`)
1. بيقرأ `terraform output` (cluster name, vpc id, alb controller role arn)
2. بيـadd الـ helm repos (eks, metrics-server, argo, prometheus-community)
3. **AWS Load Balancer Controller** — بيخلق ServiceAccount في `kube-system` مع annotation الـ IRSA role، ويثبّت الـ controller بإصدار الـ chart `3.7.0` (متثبّت عشان يطابق ملف الـ IAM policy الرسمي؛ تقدر تغيّره بـ `ALB_CHART_VERSION=...`، وساعتها نزّل الـ policy الجديدة من نفس الإصدار)
4. **metrics-server** (عشان الـ HPAs تقرا CPU)
5. **ArgoCD** (namespace `argocd`)
6. **kube-prometheus-stack** (namespace `monitoring`) + Grafana (ClusterIP، **مش مفتوح للإنترنت**) + الـ project ServiceMonitor/alerts/dashboard. لو مديتش `GRAFANA_PASSWORD` بيطلّع باسورد عشوائي ويطبعه مرة واحدة في الآخر، **احفظه**
7. بيـapply `platform/gitops/app-of-apps.yaml` (app-of-apps) → ArgoCD يبدأ يـdeploy Shopora

> لو نسيته في خطوة 7 وسيبت `OWNER/Shopora`، الـ script هيـprint error ويعمل `exit 1`. عدّل الملفين، commit، وادفع، بعدها شغل الـ bootstrap تاني.

بعد ما يخلّص، الـ script بيطبع:
- ArgoCD admin password (من `argocd-initial-admin-secret`)
- باسورد Grafana (لو اتولّد)
- أوامر port-forward و get ingress

**متوقع دلوقتي:** ArgoCD هيحاول يـsync الـ Helm chart بـ `image.tag = "initial"` → الـ pods هتكون **`ImagePullBackOff`/`ErrImagePull`** لأن صورة `initial` مش موجودة في ECR لسه. **ده طبيعي** — الصور الحقيقية بيتعملها build في الـ CI (خطوة 12). أول ما الـ CI يحدّث الـ tag لـ SHA حقيقي، ArgoCD هيـre-sync والـ pods تشتغل. متفزعش من الـ ImagePullBackOff في المرحلة دي.

تأكد الـ controllers شغالة:
```bash
kubectl -n kube-system get deploy aws-load-balancer-controller   # Available
kubectl -n kube-system get deploy metrics-server                  # Available
kubectl -n argocd get pods                                        # Running
kubectl -n monitoring get pods                                    # Running (kube-prometheus-stack)
kubectl get applications -n argocd                                 # root-app + shopora
```

---

## 11. أنشئ shopora-secrets (out of band)

الـ secrets مش بتتعمل من Helm/ArgoCD (عشان تفضل بره git). بتعملها مرة واحدة بـ kubectl.

```bash
cd /path/to/Shopora

# 1. انسخ الـ template
cp platform/helm/shopora/secrets.example.env secrets.env

# 2. املأ secrets.env (القيم الحقيقية). أهم حاجة:
```

محتويات `secrets.env` والقيم اللي تحطها:
```bash
# inter-service auth + JWT — gateway و authservice لازم يشاركوا نفس JWT_SECRET
JWT_SECRET=<سلسلة عشوائية طويلة ≥ 32 char>     # مثال: openssl rand -hex 32
INTERNAL_API_KEY=<سلسلة عشوائية تانية>

# أول admin account (authservice بيعمله على boot)
ADMIN_NAME=Admin
ADMIN_EMAIL=admin@shopora.com
ADMIN_PASSWORD=ChangeMe123          # ← غيّرها لـ demo

# PostgreSQL (in-cluster). مهم: الباسورد هنا = الباسورد في DATABASE_URL
POSTGRES_PASSWORD=shopora-dev-pw-2026
DATABASE_URL=postgresql://shopora:shopora-dev-pw-2026@postgres:5432/orders   # ← نفس الباسورد

# صور المنتجات S3 — حط اسم الـ bucket من terraform output images_bucket_name
S3_PUBLIC_BASE_URL=https://shopora-dev-images-abc12345.s3.us-east-1.amazonaws.com

# SMTP — سيبه فاضي في dev -> OTP بيتطبع في logs بتاعة authservice بدل إيميل
SMTP_HOST=
SMTP_PORT=587
SMTP_USER=
SMTP_PASS=
MAIL_FROM=Shopora <no-reply@shopora.com>

# Stripe — فاضي للـ mock (PAYMENT_PROVIDER=mock في values.yaml)
STRIPE_SECRET_KEY=
STRIPE_WEBHOOK_SECRET=
```

```bash
# 3. تأكد namespace shopora موجود (ArgoCD بيعمله، بس نتأكد idempotent)
kubectl create namespace shopora --dry-run=client -o yaml | kubectl apply -f -

# 4. أنشئ الـ Secret
kubectl create secret generic shopora-secrets \
  --from-env-file=secrets.env -n shopora

# 5. تحقق
kubectl get secret shopora-secrets -n shopora -o jsonpath='{.data}' | head

# 6. امسح secrets.env من الجهاز (أو سيبه بره git — هو في .gitignore)
rm secrets.env
```

> ⚠️ `POSTGRES_PASSWORD` و `DATABASE_URL` **لازم** يستخدموا نفس الباسورد، وإلا الـ ordersservice مش هيقدر يتصل بالـ postgres. الـ template جاي بنفس القيمة `shopora-dev-pw-2026` — لو غيرتها، غيّرها في الاتنين.

---

## 12. انتظر CI يخلّص ويحدّث image.tag (15 دقيقة)

على GitHub → تبويب **Actions**، تابع الـ workflow "Release pipeline":
- `test`, `validate`, `trivy-config`, `gitleaks` بتعدي بسرعة
- `build-scan-push` — بيـbuild الـ 13 image بالتوازي (~10-15 دقيقة)
- `update-manifests` — بعد ما الـ build يخلّص، بيفتح PR عنوانه `ci: update image.tag to <sha>` ويدمجه أوتوماتيك

أول ما الـ PR يتدمج في main:
- ArgoCD بيكتشف التغيير في git (polling كل ~3 دقايق)
- بيعمل re-sync للـ Helm chart بـ `image.tag = <sha>` الحقيقي
- الـ pods تعمل RollingUpdate (`maxUnavailable: 0`) وتبدأ تسحب الصور الحقيقية من ECR

تقدر تتابع من السطر:
```bash
# شوف آخر commit على الـ tag
git fetch && git log origin/main -1 -- platform/helm/shopora/values-dev.yaml

# أو بص على ArgoCD
kubectl get applications -n argocd
```

---

## 13. تابع الـ deploy لحد ما يخلّص

```bash
# حالة ArgoCD (shopora لازم OutOfSync→Synced, Healthy)
kubectl get applications -n argocd

# الـ pods (كلهم لازم يكونوا Running)
kubectl get pods -n shopora
# 13 Deployments + 3 StatefulSets (mongo/postgres/redis) = حوالي 16-18 pod

# تابع live
kubectl get pods -n shopora -w

# الـ StatefulSets (الـ DBs)
kubectl get sts,pvc -n shopora
```

ترتيب الـ sync waves في ArgoCD بيضمن إن الـ DBs تشتغل قبل الـ apps:
`config/secret/SA(-2) → DBs(-1) → services/HPA(0) → ingress(1)`. (الـ namespace بيتعمل من ArgoCD `CreateNamespace` ومن bootstrap، مش من الـ chart.)

لما كل الـ pods تكون `Running` والـ `READY` column full (مثلاً `1/1`)، كمّل خطوة 14.

---

## 14. خد الـ public URL (ALB DNS)

```bash
kubectl get ingress -n shopora
# الناتج:
# NAME      CLASS   HOSTS   ADDRESS                                     PORTS   AGE
# shopora   alb     *       k8s-shopora-xxxxxx-xxxxxxxx.us-east-1.elb.amazonaws.com   80      ...
```

الـ ADDRESS هو الـ ALB DNS. ممكن ياخد دقيقة-دقيقتين لحد ما يظهر (الـ Load Balancer Controller بيعمل provisioning). لو فاضي، استنى وشغّل تاني.

```bash
ALB=$(kubectl get ingress shopora -n shopora -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
echo "http://$ALB"
```

افتح الـ URL في المتصفح — لازم تلاقي واجهة Shopora (Angular SPA).

---

## 15. حدّث PUBLIC_URL (مهم لصفحة الدفع)

الـ `paymentservice` بيبني لينكات الدفع (حتى في الـ mock) من `FRONTEND_URL`، والـ chart بتاخده من `config.PUBLIC_URL`. لو فاضي، اللينك بيبقى `http://localhost:4200` والعميل بعد ما يدوس "ادفع" بيتحوّل على localhost. وعنوان الـ ALB مش معروف غير بعد أول deploy، فبعد ما خطوة 14 تطلّع العنوان:

```bash
./runbooks/set-public-url.sh        # بيقرا عنوان الـ Ingress، يعدّل values-dev.yaml، commit + push
# أو لو عندك دومين:  ./runbooks/set-public-url.sh https://shop.example.com
```
ArgoCD بيعمل re-sync لوحده، والـ pipeline **مش** بيشتغل (الملف جوه `platform/`). بعدها جرّب checkout كامل من المتصفح.

---

## 16. smoke test

```bash
./runbooks/post-deploy-check.sh "http://$ALB"
```

الـ script بيعمل retry لمدة دقيقتين، بعدها بيفحص:
| الفحص | الـ endpoint | المتوقع |
|---|---|---|
| الواجهة | `/` | يحتوي `<app-root>` |
| gateway + catalog | `/api/categories` | `"success":true` |
| gateway + catalog list | `/api/products` | `"success":true` |
| search service | `/api/search?q=test` | `"success":true` |

نتيجة ناجحة:
```
OK    website (index.html)
OK    gateway + catalog
OK    gateway + catalog (list)
OK    search service
Smoke test passed.
```
> لو فحص فشل → راجع [Troubleshooting](#20-troubleshooting). ممكن الـ catalog DB محتاج seeding، أو الـ gateway لسه مش جاهز.

---

## 17. العرض (Demo) — إيه اللي تظهره

ده لو عاوز تعمل presentation. في حاجات تظهرها:

### أ) المتجر نفسه (ALB URL)
- افتح `http://$ALB` → واجهة Shopora
- جرّب: تصفح المنتجات، سلة، checkout (mock payment هيكتمل على طول)
- لو عملت حساب admin (`ADMIN_EMAIL`/`ADMIN_PASSWORD` من secrets) → لو فيه لوحة admin

### ب) ArgoCD UI (GitOps)
```bash
kubectl -n argocd port-forward svc/argocd-server 8080:443
# افتح https://localhost:8080 (تجاهل تحذير الشهادة)
# login: admin / <كلمة سر argocd-initial-admin-secret>
```
كلمة السر:
```bash
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d
```
اعرض: الـ **app-of-apps** (root-app → shopora)، حالة الـ sync (Synced/Healthy)، الـ sync waves، الـ resources (41 resource)، الـ live manifest diff.

### ج) Grafana (Monitoring)
```bash
kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
# افتح http://localhost:3000   (user: admin، والباسورد اللي الـ bootstrap طبعه أو GRAFANA_PASSWORD)
```
Grafana عمدًا مش مفتوح للإنترنت (ClusterIP).

اعرض:
- Dashboard **"Shopora overview"** (بيتحمل أوتوماتيك من الـ ConfigMap في `platform/observability/dashboard.yaml`، 13 panel)
- **Alerts** (5 alerts: ServiceDown, HighErrorRate, SlowResponses, PodRestartingOften, AutoscalerAtMaximum) في Prometheus → Alerts
- الـ targets في Status → Targets (الـ 6 services الـ Node بتاع /metrics)

### د) CI pipeline → deploy أوتوماتيك (أقوى نقطة في العرض)
اعمل تغيير صغير وادفعه، وشوف الـ flow كله:
```bash
# مثلا: عدّل نص صغير في الـ frontend أو سطر في README
git commit --allow-empty -m "demo: trigger CI -> ArgoCD roll"
git push
```
على GitHub Actions: شوف الـ build-scan-push يبني + scan + push، بعدها update-manifests يفتح+يدمج PR بالـ tag الجديد. بعدها على ArgoCD (أو `kubectl get pods -n shopora -w`) شوف الـ RollingUpdate بيحصل بالصورة الجديدة. ده "deploy = git push".

### هـ) HPA autoscaling
الـ chart فيها 5 HPAs (frontend, gateway, authservice, ordersservice, productcatalogservice) بـ target CPU 60%.
```bash
kubectl get hpa -n shopora
# ولّد load على الـ gateway:
kubectl -n shopora run loadgen --rm -it --restart=Never --image=busybox -- \
  /bin/sh -c "while true; do wget -q -O- http://gateway:8080/api/products > /dev/null; done"
# في terminal تاني:
kubectl get hpa -n shopora -w      # شوف REPLICAS تكتر (حد max)
```
اعرض الـ pods بتكتر وتقل مع الـ load.

---

## 18. Day-2 — rollback

الـ rollback الصح مع ArgoCD (selfHeal) هو **GitOps rollback**: ترجع `image.tag` في git لـ SHA قديم، تدفع، ArgoCD يعمل sync للرجوع.

```bash
# شوف آخر image.tag values اتعملها commit
./runbooks/gitops-rollback.sh --list

# ارجع لـ tag قديم (الـ SHA)
./runbooks/gitops-rollback.sh a1b2c3d      # بيـset image.tag=a1b2c3d، commit، push → ArgoCD sync

# طوارئ فقط: kubectl rollout undo (لازم توقف ArgoCD sync الأول عشان ميرجعهش)
./runbooks/gitops-rollback.sh --kubectl
```

> ملاحظة عن `--kubectl`: لأن ArgoCD شغّال selfHeal، أي `kubectl rollout undo` هيترجعه تاني. الـ script بيقولك إزاي توقف الـ auto-sync الأول:
> ```bash
> kubectl patch application shopora -n argocd --type=json \
>   -p='[{"op":"replace","path":"/spec/syncPolicy/automated","value":null}]'
> ```

---

## 19. التدمير (بعد العرض)

**ادمّر كل حاجة عشان متدفعش.**

**الترتيب مهم.** الـ ALB وأقراص EBS اللي Kubernetes عملها لنفسه مش من Terraform، فلو عملت `terraform destroy` على طول هيعلّق على الـ VPC وأقراص EBS هتفضل تحاسبك. ومفيش destroy في الـ GitHub pipeline عن قصد (كان هيمسح الـ role اللي شغال بيه).

```bash
# 1. نضّف اللي Kubernetes عمله (ArgoCD apps، الـ Ingress فالـ ALB، الـ namespaces فأقراص EBS، monitoring)
./runbooks/pre-destroy.sh          # بيسألك تأكيد، وفي الآخر بيطبع قايمتين لازم يبقوا فاضيين

# 2. بعدين Terraform (من جهازك)
cd infrastructure
terraform destroy                  # اكتب yes. EKS + VPC + ECR + S3 bucket + IAM roles
```

بعدها (لو عاوز clean slate كامل):
```bash
# احذف bucket الـ state (اللي عملته في خطوة 2)
aws s3api delete-bucket --bucket "shopora-tfstate-..." --region us-east-1
# (لو فيه versions، امسحهم الأول:)
# aws s3 rm s3://shopora-tfstate-... --recursive

# الـ ECR repos بيتدمّروا مع terraform destroy (force_delete=true في الـ module)
# الـ S3 images bucket كمان بيتدمّر (force_destroy=true في الـ module) حتى لو فيه صور.
```

> ⚠️ **تحذير:** الـ PVCs بتاعة mongo/postgres/redis (بيانات المتجر) هتضيع مع الـ destroy لأنها في الـ cluster. لو عندك بيانات مهمة، اعمل dump قبل التدمير. للـ demo ده عادي.

تأكد إن مفيش حاجة باقية:
```bash
aws eks list-clusters --region us-east-1     # مايلزمش shopora-dev
aws ec2 describe-vpcs --region us-east-1 --filters Name=tag:Project,Values=shopora   # فاضي
aws ecr describe-repositories --region us-east-1 --query 'repositories[].repositoryName'   # مايلزمش shopora/*
```

---

## 20. Troubleshooting

| المشكلة | السبب | الحل |
|---|---|---|
| **Pods `ImagePullBackOff` بعد الـ bootstrap** | متوقع — الصور لسه متعملهاش (tag=initial) | استنى CI يخلّص (خطوة 12) ويحدّث الـ tag. لو فضل بعد CI خلّص: `kubectl describe pod <name> -n shopora` وشوف الـ image name صح |
| **CI: `not authorized to perform sts:AssumeRoleWithWebIdentity`** | OIDC trust mismatch | الـ roles بتثق في branch `main` بس (مش PR branches)، والـ Terraform role كمان في الـ Environment `deploy`؛ `github_org_repo` في tfvars يطابق repo بالظبط (case)؛ `AWS_ROLE_ARN` صح؛ الـ repo owner/name مكتوب صح |
| **CI: build job يفشل على Trivy CRITICAL** | فيه CVE critical في صورة | ابدّل الـ base image / اعمل `apt upgrade`، أو أضف الـ CVE لـ `.trivyignore` (مؤقت) |
| **`update-manifests` ما فتحش PR** | PAT مش كافي أو الإعداد | PAT فيه `repo` + `pull-requests:write`؛ وفعّل "Allow GitHub Actions to create and approve pull requests" في إعدادات الـ repo |
| **Pods `Pending`** | resources/nodes مش كفاية | `kubectl describe pod <name> -n shopora` → Events. ممكن ترفع `desired_size` أو `node_instance_types` في tfvars و `terraform apply` |
| **ALB DNS ميظهرش في ingress** | ALB controller مش شغال | `kubectl -n kube-system get deploy aws-load-balancer-controller`؛ `kubectl -n kube-system logs deploy/aws-load-balancer-controller`؛ تأكد الـ IRSA role اتعمل (terraform output alb_controller_role_arn) |
| **ArgoCD: shopora `Degraded`/`OutOfSync`** | خطأ في الـ manifest أو الـ secret ناقص | `kubectl describe application shopora -n argocd`؛ `kubectl get events -n shopora --sort-by=.lastTimestamp`؛ تأكد `shopora-secrets` موجود: `kubectl get secret shopora-secrets -n shopora` |
| **smoke test فشل على `/api/categories`** | gateway مش جاهز أو catalog DB فاضي | `kubectl logs -n shopora deploy/gateway`; `kubectl get sts -n shopora` (mongo شغال؟); الـ catalog بيقرا من `mongo:27017/shopora-catalog` — ممكن محتاج seeding من الـ app |
| **`terraform init` error على الـ backend** | اسم bucket غلط أو مش موجود | اسم الـ bucket في `versions.tf` يطابق اللي عملته في خطوة 2، والـ region صح |
| **Grafana مابيتفتحش** | Grafana مش public (ClusterIP) | `kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80` وافتح `http://localhost:3000` |
| **PVCs `Pending` (mongo/postgres/redis ما بيشتغلوش)** | الـ EBS CSI driver أو StorageClass `gp3` مش موجودين | `aws eks describe-addon --cluster-name shopora-dev --addon-name aws-ebs-csi-driver`؛ `kubectl get storageclass`؛ شغّل `cluster-bootstrap.sh` تاني (بيعمل الـ StorageClass) |
| **`terraform destroy` معلّق على الـ VPC أو الـ subnets** | الـ ALB/الأقراص لسه موجودة | شغّل `./runbooks/pre-destroy.sh` الأول وبعدين `terraform destroy` تاني |
| **صفحة الدفع بتحوّل على `localhost:4200`** | `PUBLIC_URL`/`FRONTEND_URL` فاضي | `./runbooks/set-public-url.sh` (خطوة 15) |
| **`pods restarting` (CrashLoopBackOff)** | غالبًا missing env/secret أو DB مش شغال | `kubectl logs <pod> -n shopora`; `kubectl get sts -n shopora` (mongo/postgres/redis Ready؟); تأكد `shopora-secrets` فيه كل القيم |

---

## 21. جدول الـ placeholders (مرجع سريع)

| الـ placeholder | فين | تحطّ إيه | متى |
|---|---|---|---|
| `shopora-tfstate` | `infrastructure/versions.tf` (`backend "s3" { bucket = }`) | اسم bucket الـ state بتاعك (globally unique) | خطوة 2 |
| `your-github-user/Shopora` | `infrastructure/terraform.tfvars` (`github_org_repo`) | GitHub owner/repo الحقيقي | خطوة 3 |
| `OWNER/Shopora` | `platform/gitops/app-of-apps.yaml` + `platform/gitops/apps/shopora.yaml` | GitHub owner/repo الحقيقي | خطوة 7 |
| `ACCOUNT.dkr.ecr...amazonaws.com/shopora` | `platform/helm/shopora/values-dev.yaml` (`image.registry`) | الـ ECR prefix من `terraform output ecr_repository_urls` | خطوة 6 |
| `shopora-dev-images-XXXX` | `platform/helm/shopora/values-dev.yaml` (`config.S3_BUCKET`) | `terraform output images_bucket_name` | خطوة 6 |
| IRSA role ARN | `platform/helm/shopora/values-dev.yaml` (`irsa.catalogAnnotations`) | `terraform output catalog_s3_role_arn` | خطوة 6 |
| `AWS_ROLE_ARN` | GitHub repo variable | `terraform output github_ecr_role_arn` | خطوة 8 |
| `AWS_TF_ROLE_ARN` | GitHub repo variable | `terraform output github_terraform_role_arn` | خطوة 8 |
| `TF_CLUSTER_ADMIN_ARNS` | GitHub repo variable | JSON list بالـ ARN بتاعك (نفس `cluster_admin_arns`) | خطوة 8 |
| `cluster_admin_arns` | `infrastructure/terraform.tfvars` | `aws sts get-caller-identity --query Arn` | خطوة 3 |
| `ECR_REGISTRY` | GitHub repo variable | نفس الـ ECR prefix | خطوة 8 |
| `PAT_TOKEN` | GitHub repo secret | GitHub PAT (`repo` + `pull-requests:write`) | خطوة 8 |
| قيم `secrets.env` | نسخة من `platform/helm/shopora/secrets.example.env` | JWT/DB/SMTP/Stripe الحقيقية | خطوة 11 |
| `PUBLIC_URL` (ALB DNS) | `platform/helm/shopora/values-dev.yaml` | `./runbooks/set-public-url.sh` بعد خطوة 14 | خطوة 15 |

كل حاجة تانية عندها defaults شغالة. اللي اتفحص فعلًا: `helm lint` ✔ (40 resource)، `shellcheck` ✔ على الـ scripts، `actionlint` ✔ على الـ workflows، `tofu fmt -check` ✔ والـ HCL بيتparse. **لسه لازم تشغّل `terraform validate` و`terraform plan` على حسابك** قبل `apply` (ماتجرّبوش على AWS).
---

## خريطة سريعة للترتيب

```
[0 أدوات] → [1 unzip+git] → [2 state bucket] → [3 tfvars] → [4 terraform apply]
   → [5 kubeconfig] → [6 values-dev] → [7 argo URLs] → [8 GitHub vars/secrets]
   → [9 push main (CI يشتغل)] → [10 cluster-bootstrap] → [11 shopora-secrets]
   → [12 انتظر CI يحدّث tag] → [13 pods Running] → [14 ALB DNS] → [16 smoke test]
   → [17 العرض] → [19 دمّر]
```

كل ما تخلص خطوة، اعمل check إن الناتج زي ما متوقع قبل ما تكمّل. لو وقفت في أي حاجة، راجع [Troubleshooting](#20-troubleshooting).
