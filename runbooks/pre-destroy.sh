#!/usr/bin/env bash
# ==============================================================================
# pre-destroy.sh — run this BEFORE `terraform destroy`.
#
# Terraform does not know about the things Kubernetes created for itself:
#   - the ALB (and its security groups / network interfaces) made from the Ingress
#   - the EBS disks made for the PersistentVolumeClaims
#   - any Service of type LoadBalancer
# If they are still there, `terraform destroy` hangs on the VPC and the disks keep
# costing money. This script removes them the clean way, in the right order.
#
#   ./runbooks/pre-destroy.sh          # asks for confirmation
#   ./runbooks/pre-destroy.sh --yes    # no question
# ==============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TF_DIR="$ROOT/infrastructure"

if [ "${1:-}" != "--yes" ]; then
  read -r -p "This deletes the Shopora data (databases) and the load balancers. Continue? [y/N] " ans
  [ "$ans" = "y" ] || [ "$ans" = "Y" ] || { echo "aborted"; exit 1; }
fi

REGION="$(terraform -chdir="$TF_DIR" output -raw aws_region 2>/dev/null || echo "${AWS_REGION:-us-east-1}")"

echo "== 1. stop ArgoCD from recreating things =="
kubectl -n argocd delete application root-app shopora --ignore-not-found --wait=false

echo "== 2. delete the Ingress (the controller deletes the ALB before the Ingress disappears) =="
kubectl -n shopora delete ingress --all --ignore-not-found --wait --timeout=10m

echo "== 3. delete the shopora namespace (PVCs -> the EBS disks are deleted) =="
kubectl delete namespace shopora --ignore-not-found --wait --timeout=10m

echo "== 4. delete monitoring + ArgoCD =="
helm uninstall kube-prometheus-stack -n monitoring 2>/dev/null || true
kubectl delete namespace monitoring --ignore-not-found --wait --timeout=10m
helm uninstall argocd -n argocd 2>/dev/null || true
kubectl delete namespace argocd --ignore-not-found --wait --timeout=10m

echo "== 5. any Service of type LoadBalancer left anywhere? =="
kubectl get svc -A --field-selector spec.type=LoadBalancer --no-headers 2>/dev/null \
  -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name | while read -r ns name; do
  echo "  deleting $ns/$name"
  kubectl -n "$ns" delete svc "$name" --wait --timeout=5m
done

echo "== 6. leftovers check (both lists must be empty) =="
echo "-- EBS volumes created for PVCs:"
aws ec2 describe-volumes --region "$REGION" \
  --filters Name=tag-key,Values=kubernetes.io/created-for/pvc/name \
  --query 'Volumes[].VolumeId' --output text
echo "-- load balancers created by Kubernetes:"
aws elbv2 describe-load-balancers --region "$REGION" \
  --query "LoadBalancers[?starts_with(LoadBalancerName, 'k8s-')].LoadBalancerArn" --output text

echo
echo "If both lists are empty:  cd infrastructure && terraform destroy"
