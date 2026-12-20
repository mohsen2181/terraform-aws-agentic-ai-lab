#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
FUNCTION=$(terraform -chdir=terraform output -json functions | python3 -c 'import json,sys; print(json.load(sys.stdin)["agent"])')
for prompt in 'What is the FlexLab cancellation fee 80 hours before departure?' 'What is the FlexLab pet travel policy?' 'My corporate flight costs USD 550 and my hotel is USD 170 per night before taxes for three nights. My budget is USD 1500. Check flight approval and hotel policy, and calculate remaining budget excluding taxes.'; do
  payload=$(python3 -c 'import json,sys; print(json.dumps({"prompt":sys.argv[1]}))' "$prompt")
  out=$(mktemp)
  meta=$(aws lambda invoke --region "${AWS_REGION:-us-east-1}" --function-name "$FUNCTION" --cli-binary-format raw-in-base64-out --cli-read-timeout 150 --payload "$payload" "$out")
  echo "$prompt"
  cat "$out"; echo
  rm -f "$out"
  python3 -c 'import json,sys; assert not json.loads(sys.argv[1]).get("FunctionError"), sys.argv[1]' "$meta"
done
