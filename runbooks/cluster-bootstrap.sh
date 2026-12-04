#!/usr/bin/env bash
# ==============================================================================
# cluster-bootstrap.sh — one-time cluster bootstrap AFTER `terraform apply`.
#
# Installs what the cluster cannot GitOps itself:
#   0. storage: waits for the EBS CSI add-on (Terraform) + creates the gp3 StorageClass
#   1. AWS Load Balancer Controller (IRSA -> terraform alb_controller_role_arn)
#   2. metrics-server (so the HPAs can read CPU)
#   3. ArgoCD
#   4. monitoring (kube-prometheus-stack + project ServiceMonitor/alerts/dashboard)
#   5. the root-app (app-of-apps) -> ArgoCD then deploys Shopora
#
# Prerequisites:
#   - terraform apply finished (infrastructure/)
#   - kubectl points at the cluster:  aws eks update-kubeconfig --region <region> --name <cluster>
#   - terraform, aws, kubectl, helm, openssl installed
#   - the placeholders are filled: OWNER/Shopora in platform/gitops/*.yaml and
#     ACCOUNT / XXXX in platform/helm/shopora/values-dev.yaml
#
# Usage:
#   ./runbooks/cluster-bootstrap.sh [terraform-dir]
#
# Optional environment variables:
#   GRAFANA_PASSWORD     Grafana admin password (random one is generated and printed if unset)
#   ALB_CHART_VERSION    aws-load-balancer-controller chart version (default 3.7.0, matches the IAM policy file)
#   ARGOCD_CHART_VERSION / METRICS_SERVER_CHART_VERSION / PROM_STACK_CHART_VERSION   same idea
# ==============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TF_DIR="${1:-$ROOT/infrastructure}"

for tool in terraform aws kubectl helm openssl; do
  command -v "$tool" >/dev/null 2>&1 || { echo "ERROR: '$tool' is not installed." >&2; exit 1; }
done

# ---- preflight: placeholders must be replaced ---------------------------------
if grep -q 'OWNER/Shopora' "$ROOT/platform/gitops/app-of-apps.yaml" "$ROOT/platform/gitops/apps/shopora.yaml"; then
  echo "ERROR: platform/gitops/app-of-apps.yaml or apps/shopora.yaml still has the OWNER/Shopora placeholder." >&2
  echo "       Edit both with your real repo URL, commit, push, then re-run." >&2
  exit 1
fi
# FIX (SC2337): process substitution instead of `grep -vE ... | grep -qE`
if grep -qE 'ACCOUNT|XXXX' <(grep -vE '^[[:space:]]*#' "$ROOT/platform/helm/shopora/values-dev.yaml"); then
  echo "ERROR: platform/helm/shopora/values-dev.yaml still has ACCOUNT / XXXX placeholders (fill them from terraform output)." >&2
  exit 1
fi

echo "== reading terraform outputs =="
CLUSTER=$(terraform -chdir="$TF_DIR" output -raw eks_cluster_name)
VPC_ID=$(terraform -chdir="$TF_DIR" output -raw vpc_id)
REGION=$(terraform -chdir="$TF_DIR" output -raw aws_region)
ALB_ROLE=$(terraform -chdir="$TF_DIR" output -raw alb_controller_role_arn)
echo "  cluster=$CLUSTER  region=$REGION  vpc=$VPC_ID"
echo "  alb role=$ALB_ROLE"
echo

# helm "--version X" only when the variable is set
chart_version() { [ -n "${1:-}" ] && echo "--version $1" || true; }

echo "== adding helm repos =="
helm repo add eks https://aws.github.io/eks-charts
helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/
helm repo add argo https://argoproj.github.io/argo-helm
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
echo

echo "== 0. storage: EBS CSI driver + gp3 StorageClass =="
# Without the EBS CSI driver every PVC stays Pending and MongoDB/PostgreSQL/Redis never start.
aws eks wait addon-active --cluster-name "$CLUSTER" --addon-name aws-ebs-csi-driver --region "$REGION"
kubectl apply -f "$ROOT/platform/storage/gp3-storageclass.yaml"
# only one default StorageClass allowed: take the default flag away from the old gp2
kubectl patch storageclass gp2 -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"false"}}}' 2>/dev/null || true
kubectl get storageclass
echo

echo "== 1. AWS Load Balancer Controller (IRSA) =="
kubectl -n kube-system get sa aws-load-balancer-controller >/dev/null 2>&1 || \
  kubectl -n kube-system create serviceaccount aws-load-balancer-controller
kubectl -n kube-system annotate serviceaccount aws-load-balancer-controller \
  eks.amazonaws.com/role-arn="$ALB_ROLE" --overwrite

# The chart version is PINNED (since controller v3.0 the chart version equals the controller
# version) and must match infrastructure/iam_alb_controller.json, which is the official policy
# of that release. When you bump it, re-download the policy from the same tag.
ALB_CHART_VERSION="${ALB_CHART_VERSION:-3.7.0}"
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system --version "$ALB_CHART_VERSION" \
  --set replicaCount=1 \
  --set clusterName="$CLUSTER" \
  --set serviceAccount.create=false \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set region="$REGION" \
  --set vpcId="$VPC_ID" \
  --wait --timeout 5m

echo "== 2. metrics-server (for HPAs) =="
# shellcheck disable=SC2046
helm upgrade --install metrics-server metrics-server/metrics-server \
  -n kube-system $(chart_version "${METRICS_SERVER_CHART_VERSION:-}") \
  --set args="{--kubelet-preferred-address-types=InternalIP}" \
  --wait --timeout 5m

echo "== 3. ArgoCD =="
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
# shellcheck disable=SC2046
# dex (SSO) and notifications are not needed (we log in with the admin user): 2 pods less per cluster.
# A node only holds ~29 pods on m7i-flex.large, so the demo stays well inside the limit.
helm upgrade --install argocd argo/argo-cd -n argocd \
  $(chart_version "${ARGOCD_CHART_VERSION:-}") \
  --set dex.enabled=false --set notifications.enabled=false \
  --wait --timeout 10m

echo "== 4. monitoring (kube-prometheus-stack + project rules/dashboard) =="
kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
MON_DIR="$ROOT/platform/observability"
GRAFANA_PW="${GRAFANA_PASSWORD:-}"
if [ -z "$GRAFANA_PW" ]; then
  GRAFANA_PW="$(openssl rand -base64 18 | tr -d '/+=')"
  echo "  generated a Grafana admin password (shown once at the end)"
  GENERATED_PW=1
fi
# shellcheck disable=SC2046
helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack \
  -n monitoring $(chart_version "${PROM_STACK_CHART_VERSION:-}") \
  -f "$MON_DIR/values.yaml" \
  --set grafana.adminPassword="$GRAFANA_PW" \
  --wait --timeout 15m
kubectl apply -f "$MON_DIR/servicemonitor.yaml"
kubectl apply -f "$MON_DIR/alerts.yaml"
kubectl apply -f "$MON_DIR/dashboard.yaml"

echo "== 5. namespace + secret check, then the root-app (app-of-apps) =="
kubectl create namespace shopora --dry-run=client -o yaml | kubectl apply -f -
SECRET_OK=1
kubectl -n shopora get secret shopora-secrets >/dev/null 2>&1 || SECRET_OK=0
if [ "$SECRET_OK" = 0 ]; then
  echo "  WARNING: secret shopora-secrets does not exist yet. The databases and services wait for it."
  echo "           Create it now (RUNBOOK step 11):"
  echo "             kubectl create secret generic shopora-secrets --from-env-file=secrets.env -n shopora"
fi
kubectl apply -f "$ROOT/platform/gitops/app-of-apps.yaml" -n argocd

echo
echo "== bootstrap done =="
echo "ArgoCD admin password:"
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" 2>/dev/null | base64 -d 2>/dev/null || \
  echo "(retrieve later: kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)"
echo
if [ "${GENERATED_PW:-0}" = 1 ]; then
  echo "Grafana admin password (save it, it is not stored anywhere): $GRAFANA_PW"
fi
echo "ArgoCD UI:   kubectl -n argocd port-forward svc/argocd-server 8080:443   -> https://localhost:8080"
echo "Grafana UI:  kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80   -> http://localhost:3000 (user: admin)"
echo "Watch sync:  kubectl get applications -n argocd"
echo "Public URL:  kubectl get ingress -n shopora   (wait for the ALB address, then ./runbooks/set-public-url.sh)"
