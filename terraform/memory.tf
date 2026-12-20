# ------------------------------------------------------------
# Phase 4A: Session Memory (S3SessionManager)
# ------------------------------------------------------------

locals {
  sessions_bucket_name = "${var.prefix}-sessions-${data.aws_caller_identity.current.account_id}-${var.region}"
}

resource "aws_s3_bucket" "sessions" {
  bucket = local.sessions_bucket_name

  tags = {
    Project     = "agentic-ai-lab"
    Environment = "dev"
    Phase       = "4a-memory-s3"
  }
}

resource "aws_s3_bucket_public_access_block" "sessions" {
  bucket                  = aws_s3_bucket.sessions.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "sessions" {
  bucket = aws_s3_bucket.sessions.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "sessions" {
  bucket = aws_s3_bucket.sessions.id

  rule {
    id     = "expire-lab-sessions-7d"
    status = "Enabled"

    filter {
      prefix = "agent-sessions/"
    }

    expiration {
      days = 7
    }
  }
}

resource "aws_iam_role_policy" "agent_sessions" {
  name = "agent-sessions-s3"
  role = aws_iam_role.lambda["agent"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = [aws_s3_bucket.sessions.arn]
        Condition = {
          StringLike = {
            "s3:prefix" = ["agent-sessions/*"]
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
      }
    ]
  })
}

output "phase4_sessions_bucket_name" {
  value = aws_s3_bucket.sessions.bucket
}

# ------------------------------------------------------------
# Phase 4B: Managed AgentCore Memory (Short-Term Session Memory)
# ------------------------------------------------------------

resource "aws_bedrockagentcore_memory" "main" {
  name                  = replace("${var.prefix}_memory", "-", "_")
  description           = "Short-term session memory for the Agentic AI lab"
  event_expiry_duration = 7

  tags = {
    Project     = "agentic-ai-lab"
    Environment = "dev"
    Phase       = "4b-agentcore-memory"
  }
}

resource "aws_iam_role_policy" "agent_memory" {
  name = "agent-agentcore-memory"
  role = aws_iam_role.lambda["agent"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "bedrock-agentcore:CreateEvent",
          "bedrock-agentcore:ListEvents",
          "bedrock-agentcore:GetEvent",
          "bedrock-agentcore:ListSessions"
        ]
        Resource = [aws_bedrockagentcore_memory.main.arn]
      }
    ]
  })
}

output "phase4_agentcore_memory_id" {
  value = aws_bedrockagentcore_memory.main.id
}

output "phase4_agentcore_memory_arn" {
  value = aws_bedrockagentcore_memory.main.arn
}
