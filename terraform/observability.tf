# Phase 8 — FinOps Guardrails & Operational Observability
# Free-tier friendly: 1 AWS Budget (2 free), 7 CloudWatch Standard Alarms (10 free),
# 1 CloudWatch Dashboard (3 free), 1 SNS Topic (1,000 email alerts/mo free).

variable "monthly_budget_limit_usd" {
  description = "Monthly AWS cost budget cap in USD for Phase 8 FinOps alerts"
  type        = number
  default     = 10
}

variable "alert_email" {
  description = "Optional email address to subscribe to AWS Budgets & CloudWatch Alarms SNS topic (set in local terraform.tfvars.json, never commit)"
  type        = string
  default     = ""
}

resource "aws_sns_topic" "alerts" {
  name = "${var.prefix}-alerts"
}

resource "aws_sns_topic_policy" "alerts" {
  arn = aws_sns_topic.alerts.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowBudgetsAndCloudWatchPublish"
        Effect    = "Allow"
        Principal = { Service = ["budgets.amazonaws.com", "cloudwatch.amazonaws.com"] }
        Action    = "SNS:Publish"
        Resource  = aws_sns_topic.alerts.arn
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = data.aws_caller_identity.current.account_id
          }
        }
      }
    ]
  })
}

resource "aws_sns_topic_subscription" "alerts_email" {
  count     = var.alert_email != "" ? 1 : 0
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

resource "aws_budgets_budget" "monthly" {
  name         = "${var.prefix}-monthly-budget"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_sns_topic_arns  = [aws_sns_topic.alerts.arn]
    subscriber_email_addresses = var.alert_email != "" ? [var.alert_email] : []
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_sns_topic_arns  = [aws_sns_topic.alerts.arn]
    subscriber_email_addresses = var.alert_email != "" ? [var.alert_email] : []
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_sns_topic_arns  = [aws_sns_topic.alerts.arn]
    subscriber_email_addresses = var.alert_email != "" ? [var.alert_email] : []
  }

  depends_on = [aws_sns_topic_policy.alerts]
}

# --- CloudWatch Alarms (7 total; <= 10 Free Tier standard alarms) ---

resource "aws_cloudwatch_metric_alarm" "agent_lambda_errors" {
  alarm_name          = "${var.prefix}-agent-lambda-errors"
  alarm_description   = "Triggers if the Strands Agent Lambda throws any unhandled error in a 5-minute window."
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { FunctionName = aws_lambda_function.lab["agent"].function_name }
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "agent_lambda_throttles" {
  alarm_name          = "${var.prefix}-agent-lambda-throttles"
  alarm_description   = "Triggers if the Strands Agent Lambda is throttled."
  namespace           = "AWS/Lambda"
  metric_name         = "Throttles"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { FunctionName = aws_lambda_function.lab["agent"].function_name }
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "agent_lambda_high_duration" {
  alarm_name          = "${var.prefix}-agent-lambda-high-duration"
  alarm_description   = "Agentic FinOps guardrail: triggers if Agent Lambda p95 duration exceeds 15s (potential runaway FM/tool loop)."
  namespace           = "AWS/Lambda"
  metric_name         = "Duration"
  extended_statistic  = "p95"
  period              = 300
  evaluation_periods  = 1
  threshold           = 15000
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { FunctionName = aws_lambda_function.lab["agent"].function_name }
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "direct_lambda_errors" {
  alarm_name          = "${var.prefix}-direct-lambda-errors"
  alarm_description   = "Triggers if the Direct Bedrock Lambda throws any unhandled error."
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { FunctionName = aws_lambda_function.lab["direct"].function_name }
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "attractions_lambda_errors" {
  alarm_name          = "${var.prefix}-attractions-mcp-lambda-errors"
  alarm_description   = "Triggers if the AgentCore Gateway MCP Attractions/DynamoDB Lambda throws an error."
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { FunctionName = aws_lambda_function.attractions.function_name }
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "apigw_5xx" {
  alarm_name          = "${var.prefix}-apigw-5xx"
  alarm_description   = "Triggers if API Gateway HTTP API returns any 5xx integration error."
  namespace           = "AWS/ApiGateway"
  metric_name         = "5xx"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions = {
    ApiId = aws_apigatewayv2_api.chat.id
    Stage = "$default"
  }
  alarm_actions = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "apigw_4xx_spike" {
  alarm_name          = "${var.prefix}-apigw-4xx-spike"
  alarm_description   = "Security guardrail: triggers if API Gateway 4xx errors exceed 20 in 5 minutes (possible JWT brute-force or client bug)."
  namespace           = "AWS/ApiGateway"
  metric_name         = "4xx"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 20
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions = {
    ApiId = aws_apigatewayv2_api.chat.id
    Stage = "$default"
  }
  alarm_actions = [aws_sns_topic.alerts.arn]
}

# --- CloudWatch Dashboard (1 of 3 Free Tier dashboards) ---

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "${var.prefix}-observability"
  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6
        properties = {
          title  = "Lambda Invocations (Direct vs Agent vs MCP)"
          region = var.region
          stat   = "Sum"
          period = 300
          metrics = [
            ["AWS/Lambda", "Invocations", "FunctionName", aws_lambda_function.lab["direct"].function_name],
            [".", ".", ".", aws_lambda_function.lab["agent"].function_name],
            [".", ".", ".", aws_lambda_function.attractions.function_name]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 6
        properties = {
          title  = "Lambda Errors & Throttles"
          region = var.region
          stat   = "Sum"
          period = 300
          metrics = [
            ["AWS/Lambda", "Errors", "FunctionName", aws_lambda_function.lab["agent"].function_name],
            [".", "Throttles", ".", aws_lambda_function.lab["agent"].function_name],
            [".", "Errors", ".", aws_lambda_function.lab["direct"].function_name],
            [".", "Errors", ".", aws_lambda_function.attractions.function_name]
          ]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 6
        width  = 12
        height = 6
        properties = {
          title  = "Lambda Duration p50 / p95 (ms)"
          region = var.region
          period = 300
          metrics = [
            ["AWS/Lambda", "Duration", "FunctionName", aws_lambda_function.lab["direct"].function_name, { stat = "p50", label = "Direct p50" }],
            [".", ".", ".", aws_lambda_function.lab["agent"].function_name, { stat = "p50", label = "Agent p50" }],
            [".", ".", ".", aws_lambda_function.lab["agent"].function_name, { stat = "p95", label = "Agent p95" }],
            [".", ".", ".", aws_lambda_function.attractions.function_name, { stat = "p95", label = "MCP Attractions p95" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 6
        width  = 12
        height = 6
        properties = {
          title  = "API Gateway Requests, 4xx & 5xx"
          region = var.region
          stat   = "Sum"
          period = 300
          metrics = [
            ["AWS/ApiGateway", "Count", "ApiId", aws_apigatewayv2_api.chat.id, "Stage", "$default"],
            [".", "4xx", ".", ".", ".", "."],
            [".", "5xx", ".", ".", ".", "."]
          ]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 12
        width  = 12
        height = 6
        properties = {
          title  = "API Gateway Latency (ms)"
          region = var.region
          period = 300
          metrics = [
            ["AWS/ApiGateway", "Latency", "ApiId", aws_apigatewayv2_api.chat.id, "Stage", "$default", { stat = "p50", label = "API p50" }],
            [".", "Latency", ".", ".", ".", ".", { stat = "p95", label = "API p95" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 12
        width  = 12
        height = 6
        properties = {
          title  = "DynamoDB Reservations Consumed Capacity"
          region = var.region
          stat   = "Sum"
          period = 300
          metrics = [
            ["AWS/DynamoDB", "ConsumedReadCapacityUnits", "TableName", aws_dynamodb_table.reservations.name],
            [".", "ConsumedWriteCapacityUnits", ".", aws_dynamodb_table.reservations.name]
          ]
        }
      }
    ]
  })
}

output "alerts_sns_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "budget_name" {
  value = aws_budgets_budget.monthly.name
}

output "cloudwatch_dashboard_name" {
  value = aws_cloudwatch_dashboard.main.dashboard_name
}

output "cloudwatch_dashboard_url" {
  value = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards:name=${aws_cloudwatch_dashboard.main.dashboard_name}"
}
