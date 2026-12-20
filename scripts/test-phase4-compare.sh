#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
AGENT_FN="${AGENT_FUNCTION_NAME:-agentic-lab-dev-agent}"
RUN_ID="$(date +%s)"

invoke_turn() {
  local backend="$1"
  local label="$2"
  local actor="$3"
  local session="$4"
  local prompt="$5"
  local out_file="/tmp/p4_${backend}_${label}.json"

  aws lambda invoke \
    --region "$REGION" \
    --cli-read-timeout 150 \
    --function-name "$AGENT_FN" \
    --cli-binary-format raw-in-base64-out \
    --payload "$(python3 -c 'import json,sys; print(json.dumps({"memory_backend": sys.argv[1], "actor_id": sys.argv[2], "session_id": sys.argv[3], "prompt": sys.argv[4]}))' "$backend" "$actor" "$session" "$prompt")" \
    "$out_file" >/dev/null

  python3 - "$backend" "$label" "$out_file" <<'PY'
import json, sys
backend, label, path = sys.argv[1], sys.argv[2], sys.argv[3]
data = json.load(open(path))
u = (data.get("metrics") or {}).get("accumulated_usage") or {}
print(f"[{backend:9s} | {label:14s}] latency={data.get('latency_ms')}ms  cycles={data.get('metrics',{}).get('total_cycles')}  in={u.get('inputTokens')}  out={u.get('outputTokens')}  total={u.get('totalTokens')}")
print("  answer:", (data.get("answer") or "").replace("\n", " ")[:180])
PY
}

for BACKEND in s3 agentcore; do
  SESS="seattle-${BACKEND}-${RUN_ID}"
  echo ""
  echo "================ BACKEND: ${BACKEND} (session=${SESS}) ================"
  invoke_turn "$BACKEND" "turn1_alice" "alice" "$SESS" "Hi! My total travel budget is \$1200 and I am planning a 3-night trip to Seattle."
  invoke_turn "$BACKEND" "turn2_alice" "alice" "$SESS" "My flights cost \$350 and my hotel is \$180 per night. How much of my budget remains?"
  invoke_turn "$BACKEND" "turn3_alice" "alice" "$SESS" "Also list the Seattle attractions from the Gateway for this trip."
  invoke_turn "$BACKEND" "isolation_bob" "bob" "$SESS" "What is my travel budget and destination?"
done
