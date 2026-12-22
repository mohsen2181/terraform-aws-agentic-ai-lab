#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
PREFIX="${PREFIX:-agentic-lab-dev}"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

echo "=== 1. Verifying AWS Budget ==="
aws budgets describe-budget \
  --account-id "$ACCOUNT_ID" \
  --budget-name "${PREFIX}-monthly-budget" \
  --query 'Budget.{Name:BudgetName,Limit:BudgetLimit.Amount,Unit:BudgetLimit.Unit,TimeUnit:TimeUnit}' \
  --output table

echo "=== 2. Verifying 7 CloudWatch Alarms ==="
ALARM_COUNT=$(aws cloudwatch describe-alarms \
  --region "$REGION" \
  --alarm-name-prefix "${PREFIX}-" \
  --query 'length(MetricAlarms)' \
  --output text)
aws cloudwatch describe-alarms \
  --region "$REGION" \
  --alarm-name-prefix "${PREFIX}-" \
  --query 'MetricAlarms[*].{Alarm:AlarmName,State:StateValue,Metric:MetricName,Threshold:Threshold}' \
  --output table
if [ "$ALARM_COUNT" -lt 7 ]; then
  echo "FAIL: Expected >= 7 alarms, found $ALARM_COUNT" >&2
  exit 1
fi

echo "=== 3. Verifying CloudWatch Dashboard ==="
aws cloudwatch get-dashboard \
  --region "$REGION" \
  --dashboard-name "${PREFIX}-observability" \
  --query '{DashboardName:DashboardName,DashboardArn:DashboardArn}' \
  --output table

echo "=== 4. CloudWatch Log Hygiene Audit (Last 24h) ==="
START_MS=$(( ($(date +%s) - 86400) * 1000 ))
LEAK_FOUND=0
for fn in "${PREFIX}-agent" "${PREFIX}-direct" "${PREFIX}-agentcore-attractions"; do
  LG="/aws/lambda/${fn}"
  MATCHES=$(aws logs filter-log-events \
    --region "$REGION" \
    --log-group-name "$LG" \
    --start-time "$START_MS" \
    --filter-pattern '?"Bearer " ?"client_secret" ?"FlexLab!2026" ?"access_token"' \
    --query 'length(events)' \
    --output text 2>/dev/null | awk '{s+=$1} END {print s+0}')
  echo "  Log group $LG -> sensitive token/secret matches: $MATCHES"
  if [ "$MATCHES" != "0" ] && [ "$MATCHES" != "None" ]; then
    LEAK_FOUND=1
  fi
done

if [ "$LEAK_FOUND" -ne 0 ]; then
  echo "FAIL: Sensitive strings detected in CloudWatch Logs!" >&2
  exit 1
fi

echo "PASS: Phase 8 Observability, FinOps Budget & Log Hygiene verified!"
