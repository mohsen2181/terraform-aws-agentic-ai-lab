terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}
provider "aws" {
  region = var.region
}
variable "region" {
  type    = string
  default = "us-east-1"
}
variable "model_id" {
  type    = string
  default = "amazon.nova-lite-v1:0"
}
variable "model_arns" {
  type    = list(string)
  default = []
}
variable "prefix" {
  type    = string
  default = "agentic-lab-dev"
}
data "aws_partition" "current" {}
locals {
  functions  = { direct = 30, agent = 120 }
  model_arns = length(var.model_arns) > 0 ? var.model_arns : ["arn:${data.aws_partition.current.partition}:bedrock:${var.region}::foundation-model/${var.model_id}"]
}
resource "aws_cloudwatch_log_group" "lambda" {
  for_each          = local.functions
  name              = "/aws/lambda/${var.prefix}-${each.key}"
  retention_in_days = 7
}
resource "aws_iam_role" "lambda" {
  for_each           = local.functions
  name               = "${var.prefix}-${each.key}"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole" }] })
}
resource "aws_iam_role_policy" "lambda" {
  for_each = local.functions
  role     = aws_iam_role.lambda[each.key].id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.lambda[each.key].arn}:*" },
    { Effect = "Allow", Action = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"], Resource = local.model_arns }
  ] })
}
resource "aws_lambda_function" "lab" {
  for_each                       = local.functions
  function_name                  = "${var.prefix}-${each.key}"
  role                           = aws_iam_role.lambda[each.key].arn
  runtime                        = "python3.12"
  handler                        = "handler.handler"
  architectures                  = ["arm64"]
  filename                       = "${path.module}/../build/${each.key}.zip"
  source_code_hash               = filebase64sha256("${path.module}/../build/${each.key}.zip")
  timeout                        = each.value
  memory_size                    = each.key == "agent" ? 1024 : 256
  reserved_concurrent_executions = -1
  environment {
    variables = merge(
      { MODEL_ID = var.model_id },
      each.key == "agent" ? {
        KNOWLEDGE_BASE_ID        = aws_bedrockagent_knowledge_base.knowledge.id
        MCP_SERVER_URL           = aws_bedrockagentcore_gateway.main.gateway_url
        COGNITO_CLIENT_ID        = aws_cognito_user_pool_client.m2m.id
        COGNITO_SECRET_PARAMETER = aws_ssm_parameter.cognito_client_secret.name
        MCP_SCOPE                = "agentic-lab/gateway.invoke"
        SESSIONS_BUCKET          = aws_s3_bucket.sessions.bucket
        MEMORY_BACKEND           = "s3"
        AGENTCORE_MEMORY_ID      = aws_bedrockagentcore_memory.main.id
      } : {}
    )
  }
  depends_on = [
    aws_iam_role_policy.lambda,
    aws_iam_role_policy.agent_retrieve,
    aws_iam_role_policy.agent_cognito_secret,
    aws_iam_role_policy.agent_sessions,
    aws_iam_role_policy.agent_memory
  ]
}
output "functions" {
  value = { for k, v in aws_lambda_function.lab : k => v.function_name }
}
