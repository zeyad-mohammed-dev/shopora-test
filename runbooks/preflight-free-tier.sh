#!/usr/bin/env bash
# ==============================================================================
# preflight-free-tier.sh — run BEFORE `terraform apply`, especially on an AWS
# Free plan account.
#
# Checks (read-only, nothing is created):
#   1. which AWS identity / account you are using
#   2. that the node instance type is Free-tier eligible in your region
#   3. that the instance type is offered in the Availability Zones you configured
#   4. your EC2 vCPU quota (2 nodes of 2 vCPU need 4 vCPUs)
#   5. that the Kubernetes version is still offered by EKS
#
# Usage:
#   ./runbooks/preflight-free-tier.sh [region]
#   NODE_TYPE=m7i-flex.large CLUSTER_VERSION=1.36 ./runbooks/preflight-free-tier.sh us-east-1
# ==============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TFVARS="$ROOT/infrastructure/terraform.tfvars"

# region: argument > AWS_REGION > terraform.tfvars > us-east-1
REGION="${1:-${AWS_REGION:-}}"
if [ -z "$REGION" ] && [ -f "$TFVARS" ]; then
  REGION="$(sed -nE 's/^[[:space:]]*aws_region[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$TFVARS" | head -1)"
fi
REGION="${REGION:-us-east-1}"
NODE_TYPE="${NODE_TYPE:-m7i-flex.large}"
CLUSTER_VERSION="${CLUSTER_VERSION:-1.36}"
NODES="${NODES:-2}"
VCPUS_PER_NODE="${VCPUS_PER_NODE:-2}"

command -v aws >/dev/null 2>&1 || { echo "ERROR: aws CLI is not installed." >&2; exit 1; }

WARN=0
ok()   { echo "  [OK]   $*"; }
warn() { echo "  [WARN] $*"; WARN=$((WARN + 1)); }

echo "region=$REGION  node type=$NODE_TYPE  nodes=$NODES  k8s=$CLUSTER_VERSION"
echo

echo "== 1. identity =="
if aws sts get-caller-identity --query '[Account,Arn]' --output text 2>/dev/null; then
  ok "credentials work"
else
  warn "aws sts get-caller-identity failed: run 'aws configure' first"
fi

echo "== 2. is $NODE_TYPE Free-tier eligible in $REGION? =="
ELIGIBLE="$(aws ec2 describe-instance-types --region "$REGION" \
  --filters Name=free-tier-eligible,Values=true \
  --query 'InstanceTypes[].InstanceType' --output text 2>/dev/null | tr '\t' '\n' | sort)"
if [ -z "$ELIGIBLE" ]; then
  warn "could not list Free-tier eligible types (no permission, or not a Free plan account); check the EC2 console"
else
  echo "  eligible here: $(echo "$ELIGIBLE" | tr '\n' ' ')"
  # FIX (SC2337): here-string instead of `echo "$ELIGIBLE" | grep -qx`
  if grep -qx "$NODE_TYPE" <<<"$ELIGIBLE"; then ok "$NODE_TYPE is eligible"; else warn "$NODE_TYPE is NOT in the eligible list: change node_instance_types in terraform.tfvars"; fi
fi

echo "== 3. Availability Zones that offer $NODE_TYPE =="
AZS="$(aws ec2 describe-instance-type-offerings --region "$REGION" --location-type availability-zone \
  --filters "Name=instance-type,Values=$NODE_TYPE" \
  --query 'InstanceTypeOfferings[].Location' --output text 2>/dev/null | tr '\t' '\n' | sort)"
if [ -z "$AZS" ]; then
  warn "$NODE_TYPE is not offered in $REGION (try another region or instance type)"
else
  echo "  offered in: $(echo "$AZS" | tr '\n' ' ')"
  echo "  your terraform.tfvars / variables.tf 'availability_zones' must be inside this list"
  ok "instance type exists in this region"
fi

echo "== 4. EC2 vCPU quota (needs $((NODES * VCPUS_PER_NODE)) vCPUs) =="
QUOTA="$(aws service-quotas list-service-quotas --service-code ec2 --region "$REGION" \
  --query "Quotas[?contains(QuotaName, 'Running On-Demand Standard')].Value | [0]" --output text 2>/dev/null)"
if [ -z "$QUOTA" ] || [ "$QUOTA" = "None" ]; then
  warn "could not read the quota; check Service Quotas -> EC2 -> 'Running On-Demand Standard instances'"
else
  echo "  Running On-Demand Standard instances (vCPUs): $QUOTA"
  if awk -v q="$QUOTA" -v n="$((NODES * VCPUS_PER_NODE))" 'BEGIN{exit !(q+0 >= n)}'; then
    ok "enough vCPUs for $NODES nodes"
  else
    warn "quota $QUOTA < $((NODES * VCPUS_PER_NODE)): request an increase in Service Quotas, or use fewer nodes"
  fi
fi

echo "== 5. Kubernetes $CLUSTER_VERSION offered by EKS? =="
STATUS="$(aws eks describe-cluster-versions --region "$REGION" \
  --query "clusterVersions[?clusterVersion=='$CLUSTER_VERSION'].status | [0]" --output text 2>/dev/null)"
if [ -z "$STATUS" ] || [ "$STATUS" = "None" ]; then
  warn "version $CLUSTER_VERSION not found. Available: $(aws eks describe-cluster-versions --region "$REGION" --query 'clusterVersions[].clusterVersion' --output text 2>/dev/null)"
else
  echo "  $CLUSTER_VERSION status: $STATUS"
  if [ "$STATUS" = "STANDARD_SUPPORT" ]; then
    ok "standard support"
  else
    warn "not in standard support (extended support costs extra)"
  fi
fi

echo
echo "Reminder: on the Free plan this stack burns roughly \$9-10 per day. Set an AWS Budget,"
echo "and run ./runbooks/pre-destroy.sh + terraform destroy as soon as the demo is over."
if [ "$WARN" -gt 0 ]; then
  echo "$WARN warning(s): fix them before terraform apply."
  exit 1
fi
echo "All checks passed."
