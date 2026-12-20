#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
ATTRACTIONS_FN="agentic-lab-dev-agentcore-attractions"
RUN_ID="$(date +%s)"

invoke_attr() {
  local label="$1"
  local payload="$2"
  local out="/tmp/p6_${label}.json"
  echo "=== ${label} ==="
  aws lambda invoke \
    --region "$REGION" \
    --function-name "$ATTRACTIONS_FN" \
    --cli-binary-format raw-in-base64-out \
    --payload "$payload" \
    "$out" >/dev/null
  cat "$out"; echo ""
}

invoke_attr "1_list_before" '{"tool":"list_attractions"}'
invoke_attr "2_unconfirmed" "{\"tool\":\"reserve_ticket\",\"actor_id\":\"alice\",\"attraction_slug\":\"space-needle\",\"quantity\":2,\"idempotency_key\":\"k-${RUN_ID}\",\"confirmed\":false}"
invoke_attr "3_reserve_alice" "{\"tool\":\"reserve_ticket\",\"actor_id\":\"alice\",\"attraction_slug\":\"space-needle\",\"quantity\":2,\"idempotency_key\":\"k-${RUN_ID}\",\"confirmed\":true}"
invoke_attr "4_idempotent_replay" "{\"tool\":\"reserve_ticket\",\"actor_id\":\"alice\",\"attraction_slug\":\"space-needle\",\"quantity\":2,\"idempotency_key\":\"k-${RUN_ID}\",\"confirmed\":true}"

RES_ID="$(python3 -c 'import json; print(json.load(open("/tmp/p6_3_reserve_alice.json"))["reservation_id"])')"
invoke_attr "5_bob_cancel_denied" "{\"tool\":\"cancel_ticket\",\"actor_id\":\"bob\",\"reservation_id\":\"${RES_ID}\"}"
invoke_attr "6_alice_cancel_ok" "{\"tool\":\"cancel_ticket\",\"actor_id\":\"alice\",\"reservation_id\":\"${RES_ID}\"}"
invoke_attr "7_alice_cancel_dup" "{\"tool\":\"cancel_ticket\",\"actor_id\":\"alice\",\"reservation_id\":\"${RES_ID}\"}"
invoke_attr "8_list_after" '{"tool":"list_attractions"}'
