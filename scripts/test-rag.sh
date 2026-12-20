#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../terraform"
export AWS_PAGER=""
aws bedrock-agent-runtime retrieve --region "${AWS_REGION:-us-east-1}" --knowledge-base-id "$(terraform output -raw knowledge_base_id)" --retrieval-query '{"text":"What is the cancellation fee 80 hours before departure for FlexLab tickets?"}' --retrieval-configuration '{"vectorSearchConfiguration":{"numberOfResults":3}}' --output json
