data "aws_caller_identity" "current" {}

locals {
  phase3_name = "${var.prefix}-agentcore"

  cognito_discovery_url = "https://cognito-idp.${var.region}.amazonaws.com/${aws_cognito_user_pool.m2m.id}/.well-known/openid-configuration"
  gateway_scope         = "agentic-lab/gateway.invoke"
}

# ------------------------------------------------------------
# Cognito: machine-to-machine OAuth client
# ------------------------------------------------------------

resource "aws_cognito_user_pool" "m2m" {
  name = "${local.phase3_name}-m2m"
}

resource "aws_cognito_user_pool_domain" "m2m" {
  domain       = "${var.prefix}-${data.aws_caller_identity.current.account_id}"
  user_pool_id = aws_cognito_user_pool.m2m.id
}

resource "aws_cognito_resource_server" "gateway" {
  identifier   = "agentic-lab"
  name         = "Agentic Lab Gateway API"
  user_pool_id = aws_cognito_user_pool.m2m.id

  scope {
    scope_name        = "gateway.invoke"
    scope_description = "Invoke the AgentCore MCP gateway"
  }
}

resource "aws_cognito_user_pool_client" "m2m" {
  name         = "${local.phase3_name}-client"
  user_pool_id = aws_cognito_user_pool.m2m.id

  generate_secret                      = true
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["client_credentials"]
  allowed_oauth_scopes                 = [local.gateway_scope]
  access_token_validity                = 60

  token_validity_units {
    access_token = "minutes"
  }

  depends_on = [
    aws_cognito_user_pool_domain.m2m,
    aws_cognito_resource_server.gateway
  ]
}

# ------------------------------------------------------------
# Lambda: read-only attractions tool
# ------------------------------------------------------------

resource "aws_cloudwatch_log_group" "attractions" {
  name              = "/aws/lambda/${local.phase3_name}-attractions"
  retention_in_days = 7
}

resource "aws_iam_role" "attractions" {
  name = "${local.phase3_name}-attractions"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "lambda.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "attractions_logs" {
  name = "${local.phase3_name}-attractions-logs"
  role = aws_iam_role.attractions.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "logs:CreateLogStream",
        "logs:PutLogEvents"
      ]
      Resource = "${aws_cloudwatch_log_group.attractions.arn}:*"
    }]
  })
}

resource "aws_lambda_function" "attractions" {
  function_name = "${local.phase3_name}-attractions"
  role          = aws_iam_role.attractions.arn
  runtime       = "python3.12"
  handler       = "handler.handler"

  filename         = "${path.module}/../build/attractions.zip"
  source_code_hash = filebase64sha256("${path.module}/../build/attractions.zip")

  architectures = ["arm64"]
  timeout       = 10
  memory_size   = 128

  environment {
    variables = {
      RESERVATIONS_TABLE = aws_dynamodb_table.reservations.name
    }
  }

  depends_on = [
    aws_iam_role_policy.attractions_logs,
    aws_iam_role_policy.attractions_dynamodb,
    aws_cloudwatch_log_group.attractions
  ]
}

# ------------------------------------------------------------
# AgentCore Gateway execution role
# ------------------------------------------------------------

resource "aws_iam_role" "gateway" {
  name = "${local.phase3_name}-gateway"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "bedrock-agentcore.amazonaws.com"
      }
      Action = "sts:AssumeRole"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = data.aws_caller_identity.current.account_id
        }
        ArnLike = {
          "aws:SourceArn" = "arn:${data.aws_partition.current.partition}:bedrock-agentcore:${var.region}:${data.aws_caller_identity.current.account_id}:gateway/*"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "gateway_invoke" {
  name = "${local.phase3_name}-invoke-attractions"
  role = aws_iam_role.gateway.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["lambda:InvokeFunction"]
      Resource = [aws_lambda_function.attractions.arn]
    }]
  })
}

# ------------------------------------------------------------
# AgentCore Gateway: Cognito JWT authorization + MCP
# ------------------------------------------------------------

resource "aws_bedrockagentcore_gateway" "main" {
  name            = "${local.phase3_name}-gateway"
  description     = "MCP gateway for the Agentic AI lab"
  role_arn        = aws_iam_role.gateway.arn
  protocol_type   = "MCP"
  authorizer_type = "CUSTOM_JWT"

  authorizer_configuration {
    custom_jwt_authorizer {
      discovery_url = local.cognito_discovery_url
      allowed_clients = [
        aws_cognito_user_pool_client.m2m.id
      ]
      allowed_scopes = [local.gateway_scope]
    }
  }
}

# ------------------------------------------------------------
# MCP target: list_attractions
# ------------------------------------------------------------

resource "aws_bedrockagentcore_gateway_target" "attractions" {
  name               = "attractions"
  gateway_identifier = aws_bedrockagentcore_gateway.main.gateway_id
  description        = "Read-only Seattle attractions lookup"

  credential_provider_configuration {
    gateway_iam_role {}
  }

  target_configuration {
    mcp {
      lambda {
        lambda_arn = aws_lambda_function.attractions.arn

        tool_schema {
          inline_payload {
            name        = "list_attractions"
            description = "List sample tourist attractions in Seattle with current synthetic ticket availability."

            input_schema {
              type = "object"
            }
          }

          inline_payload {
            name        = "reserve_ticket"
            description = "Reserve synthetic Seattle attraction tickets. Requires explicit user confirmation (confirmed=true), actor_id, attraction_slug, quantity (1-5), and idempotency_key."

            input_schema {
              type = "object"

              property {
                name        = "actor_id"
                type        = "string"
                description = "Verified caller actor identifier."
                required    = true
              }

              property {
                name        = "attraction_slug"
                type        = "string"
                description = "Attraction slug: space-needle, pike-place-market, or museum-of-pop-culture."
                required    = true
              }

              property {
                name        = "quantity"
                type        = "integer"
                description = "Number of tickets to reserve (1 to 5)."
                required    = true
              }

              property {
                name        = "idempotency_key"
                type        = "string"
                description = "Unique idempotency key to prevent duplicate bookings on retries."
                required    = true
              }

              property {
                name        = "confirmed"
                type        = "boolean"
                description = "Must be true only after the user explicitly confirmed the booking details."
                required    = true
              }
            }
          }

          inline_payload {
            name        = "cancel_ticket"
            description = "Cancel an existing synthetic attraction reservation owned by actor_id and restore ticket inventory."

            input_schema {
              type = "object"

              property {
                name        = "actor_id"
                type        = "string"
                description = "Verified caller actor identifier who owns the reservation."
                required    = true
              }

              property {
                name        = "reservation_id"
                type        = "string"
                description = "Reservation ID returned when the ticket was reserved."
                required    = true
              }
            }
          }
        }
      }
    }
  }

  depends_on = [
    aws_iam_role_policy.gateway_invoke
  ]
}

# ------------------------------------------------------------
# Non-secret outputs
# ------------------------------------------------------------

output "phase3_cognito_user_pool_id" {
  value = aws_cognito_user_pool.m2m.id
}

output "phase3_cognito_client_id" {
  value = aws_cognito_user_pool_client.m2m.id
}

output "phase3_cognito_discovery_url" {
  value = local.cognito_discovery_url
}

output "phase3_cognito_token_endpoint" {
  value = "https://${aws_cognito_user_pool_domain.m2m.domain}.auth.${var.region}.amazoncognito.com/oauth2/token"
}

output "phase3_gateway_id" {
  value = aws_bedrockagentcore_gateway.main.gateway_id
}

output "phase3_gateway_url" {
  value = aws_bedrockagentcore_gateway.main.gateway_url
}

# Store the Cognito M2M client secret in SSM Parameter Store
resource "aws_ssm_parameter" "cognito_client_secret" {
  name        = "/agentic-lab/dev/agentcore/cognito-client-secret"
  description = "Cognito M2M client secret for AgentCore Gateway"
  type        = "SecureString"

  value = aws_cognito_user_pool_client.m2m.client_secret

  tags = {
    Project     = "agentic-ai-lab"
    Environment = "dev"
  }
}

# Allow the Strands Agent Lambda to read only its Cognito client secret
resource "aws_iam_role_policy" "agent_cognito_secret" {
  name = "agent-cognito-secret"
  role = aws_iam_role.lambda["agent"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ssm:GetParameter"
      ]
      Resource = aws_ssm_parameter.cognito_client_secret.arn
    }]
  })
}
