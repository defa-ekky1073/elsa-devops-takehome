#!/usr/bin/env bash
# Part 3: apply the broken manifest, then the fixed one, then run the verifier.
set -euo pipefail

# Allow running from the host too ("run scripts one by one"): re-exec inside the toolbox.
if [ ! -f /.dockerenv ]; then exec docker exec -t elsa-toolbox bash "/workspace/scripts/$(basename "$0")" "$@"; fi

cd /workspace
kubectl apply -f troubleshoot/broken-app.yaml >/dev/null
echo ">> applying fixes (troubleshoot/fixed-app.yaml)"
kubectl apply -f troubleshoot/fixed-app.yaml
sh troubleshoot/verify.sh
