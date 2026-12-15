#!/usr/bin/env bash
# Simulate a spot reclaim: drain one spot node while a curl loop hammers the
# service through the ingress; show rescheduling; uncordon. Idempotent.
set -euo pipefail

# Allow running from the host too ("run scripts one by one"): re-exec inside the toolbox.
if [ ! -f /.dockerenv ]; then exec docker exec -t elsa-toolbox bash "/workspace/scripts/$(basename "$0")" "$@"; fi

NS=quote-api
URL="http://k3d-elsa-serverlb/api/quote"
LOG=$(mktemp)

show() { kubectl -n $NS get pods --no-headers -o custom-columns='N:.metadata.name,S:.status.phase,NODE:.spec.nodeName' | awk '{printf "  %-32s %-9s %s\n", $1, $2, $3}'; }
cap() { kubectl get node "$1" -o jsonpath='{.metadata.labels.acme\.io/capacity}' 2>/dev/null || true; }

kubectl -n $NS rollout status deploy/quote-api --timeout=120s
echo ">> before drill:"; show

# Victim = the spot node currently hosting the most quote-api pods.
VICTIM=""
for n in $(kubectl -n $NS get pods -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | grep -v '^$' | sort | uniq -c | sort -rn | awk '{print $2}'); do
  if [ "$(cap "$n")" = spot ]; then VICTIM=$n; break; fi  # unscheduled pods have no node and are skipped
done
[ -n "$VICTIM" ] || VICTIM=$(kubectl get nodes -l acme.io/capacity=spot -o jsonpath='{.items[0].metadata.name}')
echo ">> draining spot node: $VICTIM"

( while true; do
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$URL" || echo 000)
    echo "$(date +%T) $code" >> "$LOG"; sleep 1
  done ) &
LOOP=$!
trap 'kill $LOOP 2>/dev/null || true; kubectl uncordon "$VICTIM" >/dev/null 2>&1 || true; rm -f "$LOG"' EXIT

sleep 3
kubectl drain "$VICTIM" --ignore-daemonsets --delete-emptydir-data --timeout=120s
echo ">> right after drain:"; show
kubectl -n $NS rollout status deploy/quote-api --timeout=120s
sleep 5
echo ">> after reschedule (nothing on $VICTIM; >=1 replica still on on-demand):"; show
echo ">> uncordoning $VICTIM"
kubectl uncordon "$VICTIM"

kill $LOOP 2>/dev/null || true
TOTAL=$(wc -l < "$LOG" | tr -d ' '); OK=$(grep -c ' 200$' "$LOG" || true)
echo ">> curl loop during drill: $OK / $TOTAL requests returned 200"
grep -v ' 200$' "$LOG" | head -5 || true
[ "$OK" -eq "$TOTAL" ] || { echo "WARNING: some requests failed during the drill"; exit 1; }
echo "DRILL PASS"
