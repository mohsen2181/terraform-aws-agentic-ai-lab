# AWS Agentic AI Lab — Phase 1

Compare direct Bedrock Converse with Strands tool orchestration. Two private Lambda functions, separate IAM roles, seven-day CloudWatch logs, ARM64 Python 3.12. No API Gateway or AgentCore resources yet.

## Prerequisites
AWS CLI v2, Terraform >=1.6, Python 3 with pip, AWS credentials authorized to provision IAM/Lambda/logs and invoke Nova Lite. Verify model availability and access in us-east-1. The default is an in-region model; if using an inference profile, set model_id and model_arns to the profile ARN and all required destination model ARNs. No public endpoints.

## Run
```bash
aws sts get-caller-identity
./scripts/test.sh
./scripts/deploy.sh
# Inspect the plan before explicitly approving deployment:
terraform -chdir=terraform apply lab.tfplan
python3 scripts/benchmark.py | tee benchmark.jsonl
```
The build downloads ARM64 wheels; if unavailable, use an ARM64 Python 3.12 build environment. Dependencies are not fully locked; lock after validating the SDK version. Terraform state is local; protect it. Do not commit credentials or state.

## Evaluate
Compare factual correctness, tool use, latency and token usage. Expected budget remainder is $200. Flight catalog is fictional; weather is live NWS for three US cities only. Direct model should disclose unavailable live data. Benchmark records raw SDK metrics, not normalized costs; inspect token usage and tool counts. Compare repeated runs for cold starts. This is a no-tool baseline, not a comparison against manually orchestrated Bedrock tools.

## Cost and limitations
Calls incur Bedrock and Lambda charges. No budget resource is created; configure an account budget alert manually before applying. Concurrency is limited to two per function, not a spending cap. Agent execution is bounded by Lambda timeout; no hard per-request model-call cap is implemented. Do not expose publicly. Weather URL host is restricted but redirects are not explicitly blocked. No live AWS integration tests or Terraform validation were run during generation. The agent SDK metrics and packaging require deployment validation.

## Cleanup
`./scripts/destroy.sh` prompts before destruction. Verify the AWS account and region first.

## Next phases
RAG with S3 Vectors; AgentCore Gateway and Cognito M2M; DynamoDB transactional demo tools; memory; optional AgentCore Runtime; authenticated frontend. Add a manually orchestrated tool-calling baseline for a fair agent comparison.
