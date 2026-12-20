#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
AGENT_FN="${AGENT_FUNCTION_NAME:-agentic-lab-dev-agent}"
SESSION_ID="seattle-demo-$(date +%s)"
SESSIONS_BUCKET="$(terraform -chdir=terraform output -raw phase4_sessions_bucket_name)"

invoke_turn() {
  local label="$1"
  local actor="$2"
  local session="$3"
  local prompt="$4"
  local out_file="/tmp/phase4a_${label}.json"

  echo "=== ${label} (actor=${actor}, session=${session}) ==="
  aws lambda invoke \
    --region "$REGION" \
    --cli-read-timeout 150 \
    --function-name "$AGENT_FN" \
    --cli-binary-format raw-in-base64-out \
    --payload "$(python3 -c 'import json,sys; print(json.dumps({"actor_id": sys.argv[1], "session_id": sys.argv[2], "prompt": sys.argv[3]}))' "$actor" "$session" "$prompt")" \
    "$out_file" >/dev/null
  python3 -m json.tool "$out_file"
  echo ""
}

invoke_turn "turn1_alice" "alice" "$SESSION_ID" "Hi! My total travel budget is \$1200 and I am planning a 3-night trip to Seattle."
invoke_turn "turn2_alice" "alice" "$SESSION_ID" "My flights cost \$350 and my hotel is \$180 per night. How much of my budget remains?"
invoke_turn "turn3_alice" "alice" "$SESSION_ID" "Also list the Seattle attractions from the Gateway for this trip."
invoke_turn "isolation_bob" "bob" "$SESSION_ID" "What is my travel budget and destination?"

echo "=== S3 session objects created ==="
aws s3 ls "s3://${SESSIONS_BUCKET}/agent-sessions/" --recursive
