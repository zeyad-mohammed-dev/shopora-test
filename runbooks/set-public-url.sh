#!/usr/bin/env bash
# ==============================================================================
# set-public-url.sh — put the ALB address into config.PUBLIC_URL (GitOps way).
#
# paymentservice builds the checkout / mock-pay links from FRONTEND_URL, which the
# chart takes from config.PUBLIC_URL. The ALB address only exists AFTER the first
# deploy, so run this once when `kubectl get ingress -n shopora` shows an address.
#
#   ./runbooks/set-public-url.sh                 # reads the address from the Ingress
#   ./runbooks/set-public-url.sh http://my.domain   # or give it yourself
#
# It edits platform/helm/shopora/values-dev.yaml, commits and pushes. The release
# pipeline ignores platform/**, so this does not rebuild any image. ArgoCD syncs it.
# ==============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VALUES="$ROOT/platform/helm/shopora/values-dev.yaml"
NS=shopora

URL="${1:-}"
if [ -z "$URL" ]; then
  HOST="$(kubectl -n "$NS" get ingress shopora -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
  if [ -z "$HOST" ]; then
    echo "The Ingress has no address yet. Wait a minute and run again (kubectl get ingress -n $NS)." >&2
    exit 1
  fi
  URL="http://$HOST"
fi
URL="${URL%/}"

echo "Setting config.PUBLIC_URL = $URL"
python3 "$ROOT/runbooks/lib/set_yaml_value.py" "$VALUES" config PUBLIC_URL "$URL"

cd "$ROOT"
if git diff --quiet -- "$VALUES"; then
  echo "Already set, nothing to commit."
  exit 0
fi
git add "$VALUES"
git commit -m "config: set PUBLIC_URL to $URL"
git pull --rebase --quiet || true
git push
echo "Pushed. ArgoCD will sync it; then paymentservice uses $URL for its links."
