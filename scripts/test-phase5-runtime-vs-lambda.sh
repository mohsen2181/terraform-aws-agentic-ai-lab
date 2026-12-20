#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
AGENT_FN="${AGENT_FUNCTION_NAME:-agentic-lab-dev-agent}"
RUNTIME_ARN="$(terraform -chdir=terraform output -raw phase5_runtime_arn)"
RUN_ID="$(date +%s)"
# AgentCore Runtime requires runtimeSessionId >= 33 characters
RUNTIME_SESS="phase5-runtime-session-demo-${RUN_ID}-0001"

PROMPT_1="What is the corporate hotel allowance per night (cite the policy file) and list Seattle attractions from the Gateway?"
PROMPT_2="If my budget is \$1000, flights are \$300, and I stay 3 nights at \$180/night, how much remains?"

echo "=== 1. AWS LAMBDA (Cold/Run 1 & Warm/Run 2) ==="
for i in 1 2; do
  P=$([ "$i" -eq 1 ] && echo "$PROMPT_1" || echo "$PROMPT_2")
  OUT="/tmp/p5_lambda_${i}.json"
  T0=$(date +%s%3N)
  aws lambda invoke \
    --region "$REGION" \
    --cli-read-timeout 150 \
    --function-name "$AGENT_FN" \
    --cli-binary-format raw-in-base64-out \
    --payload "$(python3 -c 'import json,sys; print(json.dumps({"prompt": sys.argv[1]}))' "$P")" \
    "$OUT" >/dev/null
  T1=$(date +%s%3N)
  WALL=$((T1 - T0))
  python3 - "$i" "$WALL" "$OUT" <<'PY'
import json, sys
i, wall, path = sys.argv[1], sys.argv[2], sys.argv[3]
d = json.load(open(path))
u = (d.get("metrics") or {}).get("accumulated_usage") or {}
print(f"[Lambda  run {i}] wall={wall}ms  handler={d.get('latency_ms')}ms  cycles={d.get('metrics',{}).get('total_cycles')}  tokens={u.get('totalTokens')}")
print("  answer:", (d.get("answer") or "").replace("\n", " ")[:160])
PY
done

echo ""
echo "=== 2. AGENTCORE RUNTIME (Cold/Run 1 & Warm/Run 2, session=${RUNTIME_SESS}) ==="
for i in 1 2; do
  P=$([ "$i" -eq 1 ] && echo "$PROMPT_1" || echo "$PROMPT_2")
  OUT="/tmp/p5_runtime_${i}.json"
  T0=$(date +%s%3N)
  aws bedrock-agentcore invoke-agent-runtime \
    --region "$REGION" \
    --agent-runtime-arn "$RUNTIME_ARN" \
    --runtime-session-id "$RUNTIME_SESS" \
    --content-type "application/json" \
    --accept "application/json" \
    --cli-binary-format raw-in-base64-out \
    --payload "$(python3 -c 'import json,sys; print(json.dumps({"prompt": sys.argv[1]}))' "$P")" \
    "$OUT" >/dev/null
  T1=$(date +%s%3N)
  WALL=$((T1 - T0))
  python3 - "$i" "$WALL" "$OUT" <<'PY'
import json, sys
i, wall, path = sys.argv[1], sys.argv[2], sys.argv[3]
d = json.load(open(path))
u = (d.get("metrics") or {}).get("accumulated_usage") or {}
print(f"[Runtime run {i}] wall={wall}ms  handler={d.get('latency_ms')}ms  cycles={d.get('metrics',{}).get('total_cycles')}  tokens={u.get('totalTokens')}")
print("  answer:", (d.get("answer") or "").replace("\n", " ")[:160])
PY
done
