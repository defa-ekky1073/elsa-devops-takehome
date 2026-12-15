#!/usr/bin/env bash
# Run every numbered script in order, inside the toolbox container.
# Usable from the host (it re-execs into the container) or inside the toolbox.
set -euo pipefail
if [ ! -f /.dockerenv ]; then
  exec docker exec -t elsa-toolbox bash /workspace/scripts/run-all.sh
fi
cd /workspace/scripts
for s in 20-deploy.sh 25-reclaim-drill.sh 30-troubleshoot.sh; do
  echo; echo "================ $s ================"
  bash "$s"
done
echo; echo "ALL DONE"
