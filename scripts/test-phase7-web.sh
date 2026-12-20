#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
API_URL="$(terraform -chdir=terraform output -raw phase7_api_url)"
FRONTEND_URL="$(terraform -chdir=terraform output -raw phase7_frontend_url)"
POOL_ID="$(terraform -chdir=terraform output -raw phase7_human_user_pool_id)"
CLIENT_ID="$(terraform -chdir=terraform output -raw phase7_human_spa_client_id)"

echo "=== 1. Check Frontend HTTPS (${FRONTEND_URL}) ==="
curl -sS -o /dev/null -w "Frontend HTTP status: %{http_code}\n" "${FRONTEND_URL}/"
curl -sS "${FRONTEND_URL}/config.json"; echo ""

echo "=== 2. Unauthenticated POST /chat (expect 401) ==="
UNAUTH_CODE=$(curl -sS -o /tmp/p7_unauth.json -w "%{http_code}" \
  -X POST "${API_URL}/chat" \
  -H "Content-Type: application/json" \
  -d '{"prompt":"Hello without auth"}')
echo "Unauthenticated HTTP status: ${UNAUTH_CODE}"
test "${UNAUTH_CODE}" -eq 401

echo "=== 3. Create/Ensure demo Cognito human user & sign in ==="
DEMO_USER="labdemo"
DEMO_PASS=""
aws cognito-idp admin-create-user \
  --region "$REGION" \
  --user-pool-id "$POOL_ID" \
  --username "$DEMO_USER" \
  --message-action SUPPRESS >/dev/null 2>&1 || true

aws cognito-idp admin-set-user-password \
  --region "$REGION" \
  --user-pool-id "$POOL_ID" \
  --username "$DEMO_USER" \
  --password "$DEMO_PASS" \
  --permanent >/dev/null

ACCESS_TOKEN=$(aws cognito-idp initiate-auth \
  --region "$REGION" \
  --auth-flow USER_PASSWORD_AUTH \
  --client-id "$CLIENT_ID" \
  --auth-parameters "USERNAME=${DEMO_USER},PASSWORD=${DEMO_PASS}" \
  --query 'AuthenticationResult.AccessToken' \
  --output text)

echo "=== 4. Authenticated POST /chat with Human JWT (expect 200) ==="
AUTH_CODE=$(curl -sS -o /tmp/p7_auth.json -w "%{http_code}" \
  -X POST "${API_URL}/chat" \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer ${ACCESS_TOKEN}" \
  -d '{"prompt":"List the Seattle attractions and their available tickets using the Gateway.","session_id":"web-e2e-test","memory_backend":"agentcore"}')
echo "Authenticated HTTP status: ${AUTH_CODE}"
python3 -m json.tool /tmp/p7_auth.json
test "${AUTH_CODE}" -eq 200
echo "PHASE7_WEB_TESTS_PASSED"
