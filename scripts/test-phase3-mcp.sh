#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
AGENT_FN="${AGENT_FUNCTION_NAME:-agentic-lab-dev-agent}"

run_case() {
  local label="$1"
  local prompt="$2"
  local out_file="/tmp/phase3_${label}.json"
  echo "=== ${label} ==="
  aws lambda invoke \
    --region "$REGION" \
    --cli-read-timeout 150 \
    --function-name "$AGENT_FN" \
    --cli-binary-format raw-in-base64-out \
    --payload "$(python3 -c 'import json,sys; print(json.dumps({"prompt": sys.argv[1]}))' "$prompt")" \
    "$out_file" >/dev/null
  python3 -m json.tool "$out_file"
  echo ""
}

run_case "mcp_attractions" "List the Seattle attractions using the Gateway."
run_case "combined_rag_budget_mcp" "What is the corporate hotel allowance per night (cite the policy file), if my budget is \$1000, flights are \$300, and I stay 3 nights at the max corporate rate how much remains, and list Seattle attractions from the Gateway?"
run_case "rag_abstention" "What is FlexLab policy on submarine rentals?"
