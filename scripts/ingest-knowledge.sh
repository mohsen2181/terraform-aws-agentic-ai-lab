#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../terraform"
export AWS_PAGER=""
region=${AWS_REGION:-us-east-1}
kb=$(terraform output -raw knowledge_base_id)
ds=$(terraform output -raw knowledge_data_source_id)
job=$(aws bedrock-agent start-ingestion-job --region "$region" --knowledge-base-id "$kb" --data-source-id "$ds" --query ingestionJob.ingestionJobId --output text)
for i in $(seq 1 60); do
  result=$(aws bedrock-agent get-ingestion-job --region "$region" --knowledge-base-id "$kb" --data-source-id "$ds" --ingestion-job-id "$job")
  status=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["ingestionJob"]["status"])' <<< "$result")
  echo "$status"
  case "$status" in
    COMPLETE) echo "$result"; python3 -c 'import json,sys; sys.exit(int(json.load(sys.stdin)["ingestionJob"]["statistics"].get("numberOfDocumentsFailed",0)>0))' <<< "$result"; exit $?;;
    FAILED|STOPPED) echo "$result"; exit 1;;
  esac
  sleep 10
done
echo "Polling timed out; inspect job $job" >&2
exit 1
