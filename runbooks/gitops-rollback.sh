#!/usr/bin/env bash
# ==============================================================================
# gitops-rollback.sh — GitOps-aware rollback for Shopora on EKS.
#
# With ArgoCD auto-sync + selfHeal, a plain `kubectl rollout undo` does NOT stick
# (ArgoCD re-syncs to the image tag in git). So the correct rollback is a GIT
# rollback: set image.tag in platform/helm/shopora/values-dev.yaml to an older SHA,
# commit and push. ArgoCD syncs the rollback. (The release pipeline ignores
# platform/**, so this commit does not trigger a new build.)
#
# Usage:
#   ./runbooks/gitops-rollback.sh <short-sha>        # GitOps rollback to that image tag
#   ./runbooks/gitops-rollback.sh --list             # show recent image tags from git log
#   ./runbooks/gitops-rollback.sh --kubectl          # emergency: kubectl rollout undo
#                                                    #   (pause ArgoCD sync first, or it
#                                                    #    will revert the undo)
# ==============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VALUES="platform/helm/shopora/values-dev.yaml"
NS=shopora

cd "$ROOT"

case "${1:-}" in
  --list)
    echo "Recent image.tag values committed to $VALUES:"
    git log --oneline -10 -- "$VALUES"
    echo
    echo "Tags over time:"
    git log -p -10 -- "$VALUES" | grep -E '^\+.*tag:' || echo "(none found)"
    exit 0
    ;;

  --kubectl)
    echo "!! Emergency kubectl rollback (ArgoCD selfHeal will REVERT this unless sync is paused)."
    echo "   To pause ArgoCD sync for shopora first:"
    echo "     kubectl patch application shopora -n argocd --type=json -p='[{\"op\":\"replace\",\"path\":\"/spec/syncPolicy/automated\",\"value\":null}]'"
    echo
    rolled=0
    for name in $(kubectl -n "$NS" get deployments -o jsonpath='{.items[*].metadata.name}'); do
      if kubectl -n "$NS" rollout status "deployment/$name" --timeout=5s >/dev/null 2>&1; then
        continue
      fi
      echo "!! $name not ready -> undoing"
      kubectl -n "$NS" rollout undo "deployment/$name" && \
        kubectl -n "$NS" rollout status "deployment/$name" --timeout=180s
      rolled=$((rolled + 1))
    done
    echo "Rolled back $rolled service(s)."
    exit 0
    ;;

  *)
    SHA="${1:?usage: gitops-rollback.sh <short-sha> | --list | --kubectl}"
    ;;
esac

if ! [[ "$SHA" =~ ^[0-9a-f]{7,40}$ ]]; then
  echo "ERROR: '$SHA' does not look like a commit SHA (7-40 hex characters)." >&2
  exit 1
fi

# validate that the tag really exists in ECR (best-effort). Registry looks like
# ACCOUNT.dkr.ecr.REGION.amazonaws.com/shopora and the repos are shopora/<service>.
REG="$(grep -E '^\s*registry:' "$VALUES" | head -1 | sed -E 's/.*registry:[[:space:]]*"?([^"]+)"?[[:space:]]*$/\1/')"
if [ -n "$REG" ] && command -v aws >/dev/null 2>&1; then
  REGION="${REG#*.ecr.}"
  REGION="${REGION%%.*}"
  REPO="${REG#*/}/gateway"
  echo "Checking that tag $SHA exists in ECR ($REPO, $REGION) ..."
  if aws ecr describe-images --repository-name "$REPO" --image-ids "imageTag=$SHA" \
       --region "$REGION" >/dev/null 2>&1; then
    echo "  tag $SHA found in ECR"
  else
    echo "  WARNING: could not find tag $SHA in ECR (wrong SHA, or no AWS access). Continuing in 5s, Ctrl+C to stop."
    sleep 5
  fi
fi

echo "Setting image.tag = $SHA in $VALUES"
if command -v yq >/dev/null 2>&1; then
  yq -i ".image.tag = \"${SHA}\"" "$VALUES"
else
  python3 "$ROOT/runbooks/lib/set_yaml_value.py" "$VALUES" image tag "$SHA"
fi
grep -nE '^\s+tag:' "$VALUES" | head -1

git add "$VALUES"
git commit -m "rollback: image.tag -> $SHA"
git push

echo
echo "Committed and pushed. ArgoCD will sync the rollback shortly."
echo "Watch:  argocd app sync shopora   (or wait for auto-sync)"
echo "        kubectl -n $NS rollout status deployment/gateway"
echo "Verify: ./runbooks/post-deploy-check.sh http://<alb-dns>"
