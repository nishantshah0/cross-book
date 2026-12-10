#!/usr/bin/env bash
# Places real orders against the CrossBook service running on ECS and checks the
# results. Usage: infra/smoke-test.sh [output-file]   (needs aws, curl, python3)
set -euo pipefail
OUT=${1:-/dev/null}
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac
cd "$(dirname "$0")"
REGION=$(terraform output -raw region)
CLUSTER=$(terraform output -raw ecs_cluster)
SERVICE=$(terraform output -raw ecs_service)

TASK=$(aws ecs list-tasks --region "$REGION" --cluster "$CLUSTER" --service-name "$SERVICE" \
  --desired-status RUNNING --query 'taskArns[0]' --output text)
ENI=$(aws ecs describe-tasks --region "$REGION" --cluster "$CLUSTER" --tasks "$TASK" \
  --query "tasks[0].attachments[0].details[?name=='networkInterfaceId'].value" --output text)
IP=$(aws ec2 describe-network-interfaces --region "$REGION" --network-interface-ids "$ENI" \
  --query 'NetworkInterfaces[0].Association.PublicIp' --output text)
BASE="http://$IP:8080"

json() { python3 -c "import sys,json; d=json.load(sys.stdin); print($1)"; }
step() { printf '\n== %s\n' "$*"; }
call() { # method path [body] [extra curl args...]
  local m=$1 p=$2 b=${3:-}; shift 3 2>/dev/null || shift $#
  if [ -n "$b" ]; then
    curl -fsS -X "$m" "$BASE$p" -H 'Content-Type: application/json' "$@" -d "$b"
  else
    curl -fsS -X "$m" "$BASE$p" "$@"
  fi
}

{
echo "CrossBook smoke test against AWS, $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "region=$REGION cluster=$CLUSTER service=$SERVICE"
echo "task=${TASK##*/}"
echo "task definition=$(aws ecs describe-tasks --region "$REGION" --cluster "$CLUSTER" --tasks "$TASK" --query 'tasks[0].taskDefinitionArn' --output text | sed 's#.*/##')"

step "Health"
call GET /actuator/health; echo

step "Open two practice accounts"
TS=$(date +%s)
A=$(call POST /api/accounts "{\"username\":\"smoke_a_$TS\"}" | json 'd["id"]')
B=$(call POST /api/accounts "{\"username\":\"smoke_b_$TS\"}" | json 'd["id"]')
echo "accounts: $A $B"

step "Market buy 5 AAPL from the house (account $A)"
call POST "/api/accounts/$A/orders" '{"symbol":"AAPL","side":"BUY","quantity":5}' | json '(d["status"], d["filledQuantity"])'

step "Same limit order sent twice with one Idempotency-Key returns the same order"
KEY="smoke-$(date +%s)"
O1=$(call POST "/api/accounts/$B/orders" '{"symbol":"MSFT","side":"BUY","type":"LIMIT","quantity":3,"limitPrice":1.00}' -H "Idempotency-Key: $KEY" | json 'd["id"]')
O2=$(call POST "/api/accounts/$B/orders" '{"symbol":"MSFT","side":"BUY","type":"LIMIT","quantity":3,"limitPrice":1.00}' -H "Idempotency-Key: $KEY" | json 'd["id"]')
echo "first=$O1 retry=$O2"; [ "$O1" = "$O2" ] || { echo "FAIL: retry created a second order"; exit 1; }
echo "open orders for $B: $(call GET "/api/accounts/$B/orders?status=OPEN" | json 'len(d)')"

step "Cancel it"
call DELETE "/api/accounts/$B/orders/$O1" | json 'd["status"]'

step "Portfolio of $A"
call GET "/api/accounts/$A/portfolio" | json '{k: d[k] for k in d if not isinstance(d[k], list)}'

step "Ledger audit: no cash or shares created or destroyed"
LEDGER=$(call GET /api/ledger); echo "$LEDGER"
[ "$(echo "$LEDGER" | json 'd["balanced"]')" = True ] || { echo "FAIL: ledger does not balance"; exit 1; }

step "Order book AAPL"
call GET /api/book/AAPL | json '{k: v for k, v in d.items() if k not in ("bids", "asks")}'

printf '\nPASS\n'
} 2>&1 | tee "$OUT"
exit "${PIPESTATUS[0]}"
