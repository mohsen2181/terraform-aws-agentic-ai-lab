# ------------------------------------------------------------
# Phase 6: Transactional MCP Tools Persistence (DynamoDB)
# ------------------------------------------------------------

resource "aws_dynamodb_table" "reservations" {
  name         = "${var.prefix}-reservations"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "PK"
  range_key    = "SK"

  attribute {
    name = "PK"
    type = "S"
  }

  attribute {
    name = "SK"
    type = "S"
  }

  server_side_encryption {
    enabled = true
  }

  ttl {
    attribute_name = "ttl"
    enabled        = true
  }

  tags = {
    Project     = "agentic-ai-lab"
    Environment = "dev"
    Phase       = "6-reservations-dynamodb"
  }
}

locals {
  seeded_attractions = {
    "space-needle" = {
      name     = "Space Needle"
      city     = "Seattle"
      category = "landmark"
      tickets  = 10
    }
    "pike-place-market" = {
      name     = "Pike Place Market"
      city     = "Seattle"
      category = "market"
      tickets  = 10
    }
    "museum-of-pop-culture" = {
      name     = "Museum of Pop Culture"
      city     = "Seattle"
      category = "museum"
      tickets  = 10
    }
  }
}

resource "aws_dynamodb_table_item" "inventory" {
  for_each   = local.seeded_attractions
  table_name = aws_dynamodb_table.reservations.name
  hash_key   = aws_dynamodb_table.reservations.hash_key
  range_key  = aws_dynamodb_table.reservations.range_key

  item = jsonencode({
    PK                = { S = "ATTRACTION#${each.key}" }
    SK                = { S = "INVENTORY" }
    slug              = { S = each.key }
    name              = { S = each.value.name }
    city              = { S = each.value.city }
    category          = { S = each.value.category }
    available_tickets = { N = tostring(each.value.tickets) }
  })

  lifecycle {
    ignore_changes = [item]
  }
}

resource "aws_iam_role_policy" "attractions_dynamodb" {
  name = "${var.prefix}-attractions-dynamodb"
  role = aws_iam_role.attractions.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "dynamodb:GetItem",
        "dynamodb:BatchGetItem",
        "dynamodb:PutItem",
        "dynamodb:UpdateItem",
        "dynamodb:Query"
      ]
      Resource = [aws_dynamodb_table.reservations.arn]
    }]
  })
}

output "phase6_reservations_table_name" {
  value = aws_dynamodb_table.reservations.name
}
