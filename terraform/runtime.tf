# ------------------------------------------------------------
# Phase 5: Amazon Bedrock AgentCore Runtime (Lambda Comparison)
# ------------------------------------------------------------

locals {
  runtime_name     = replace("${var.prefix}_runtime", "-", "_")
  runtime_zip_path = "${path.module}/../build/agent.zip"
  runtime_zip_md5  = filemd5(local.runtime_zip_path)
}

resource "aws_s3_object" "runtime_code" {
  bucket       = aws_s3_bucket.sessions.id
  key          = "runtime-code/agent-${local.runtime_zip_md5}.zip"
  source       = local.runtime_zip_path
  source_hash  = local.runtime_zip_md5
  content_type = "application/zip"
}

resource "aws_iam_role" "runtime" {
  name = "${var.prefix}-runtime"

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
          "aws:SourceArn" = "arn:${data.aws_partition.current.partition}:bedrock-agentcore:${var.region}:${data.aws_caller_identity.current.account_id}:runtime/*"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "runtime" {
  name = "${var.prefix}-runtime-policy"
  role = aws_iam_role.runtime.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/bedrock-agentcore/runtimes/*"
      },
      {
        Effect = "Allow"
        Action = [
          "bedrock:InvokeModel",
          "bedrock:InvokeModelWithResponseStream"
        ]
        Resource = local.model_arns
      },
      {
        Effect   = "Allow"
        Action   = ["bedrock:Retrieve"]
        Resource = [aws_bedrockagent_knowledge_base.knowledge.arn]
      },
      {
        Effect   = "Allow"
        Action   = ["ssm:GetParameter"]
        Resource = [aws_ssm_parameter.cognito_client_secret.arn]
      },
      {
        Effect = "Allow"
        Action = [
          "bedrock-agentcore:CreateEvent",
          "bedrock-agentcore:ListEvents",
          "bedrock-agentcore:GetEvent",
          "bedrock-agentcore:ListSessions"
        ]
        Resource = [aws_bedrockagentcore_memory.main.arn]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = [aws_s3_bucket.sessions.arn]
        Condition = {
          StringLike = {
            "s3:prefix" = ["agent-sessions/*", "runtime-code/*"]
          }
        }
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject"
        ]
        Resource = ["${aws_s3_bucket.sessions.arn}/agent-sessions/*"]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = ["${aws_s3_bucket.sessions.arn}/runtime-code/*"]
      }
    ]
  })
}

resource "aws_bedrockagentcore_agent_runtime" "main" {
  agent_runtime_name = local.runtime_name
  description        = "Strands travel agent hosted on AgentCore Runtime (Phase 5 comparison)"
  role_arn           = aws_iam_role.runtime.arn

  agent_runtime_artifact {
    code_configuration {
      runtime     = "PYTHON_3_12"
      entry_point = ["runtime_server.py"]

      code {
        s3 {
          bucket = aws_s3_bucket.sessions.bucket
          prefix = aws_s3_object.runtime_code.key
        }
      }
    }
  }

  network_configuration {
    network_mode = "PUBLIC"
  }

  protocol_configuration {
    server_protocol = "HTTP"
  }

  lifecycle_configuration = [{
    idle_runtime_session_timeout = 300
    max_lifetime                 = 3600
  }]

  environment_variables = {
    MODEL_ID                 = var.model_id
    KNOWLEDGE_BASE_ID        = aws_bedrockagent_knowledge_base.knowledge.id
    MCP_SERVER_URL           = aws_bedrockagentcore_gateway.main.gateway_url
    COGNITO_CLIENT_ID        = aws_cognito_user_pool_client.m2m.id
    COGNITO_SECRET_PARAMETER = aws_ssm_parameter.cognito_client_secret.name
    MCP_SCOPE                = "agentic-lab/gateway.invoke"
    SESSIONS_BUCKET          = aws_s3_bucket.sessions.bucket
    MEMORY_BACKEND           = "agentcore"
    AGENTCORE_MEMORY_ID      = aws_bedrockagentcore_memory.main.id
  }

  tags = {
    Project     = "agentic-ai-lab"
    Environment = "dev"
    Phase       = "5-agentcore-runtime"
  }

  depends_on = [
    aws_iam_role_policy.runtime,
    aws_s3_object.runtime_code
  ]
}

output "phase5_runtime_id" {
  value = aws_bedrockagentcore_agent_runtime.main.agent_runtime_id
}

output "phase5_runtime_arn" {
  value = aws_bedrockagentcore_agent_runtime.main.agent_runtime_arn
}
