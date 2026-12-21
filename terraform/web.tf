# ------------------------------------------------------------
# Phase 7: Web & API Layer (Human Auth + API Gateway JWT + Custom Domain)
# ------------------------------------------------------------

variable "frontend_domain" {
  type        = string
  default     = "awsagenticai.mycloudhomelab.click"
  description = "Custom HTTPS domain for the FlexLab CloudFront frontend"
}

variable "route53_zone_id" {
  type        = string
  default     = "Z09846627Y11XD5N543Z"
  description = "Existing Route 53 hosted zone ID for mycloudhomelab.click"
}

locals {
  frontend_origin = "https://${var.frontend_domain}"
  frontend_bucket = "${var.prefix}-web-${data.aws_caller_identity.current.account_id}-${var.region}"
}

# ------------------------------------------------------------
# 1. Cognito Human User Pool (Strictly separate from M2M pool)
# ------------------------------------------------------------

resource "aws_cognito_user_pool" "users" {
  name = "${var.prefix}-users"

  password_policy {
    minimum_length    = 12
    require_lowercase = true
    require_numbers   = true
    require_symbols   = true
    require_uppercase = true
  }

  tags = {
    Project     = "agentic-ai-lab"
    Environment = "dev"
    Phase       = "7-web-human-auth"
  }
}

resource "aws_cognito_user_pool_client" "spa" {
  name            = "${var.prefix}-spa-client"
  user_pool_id    = aws_cognito_user_pool.users.id
  generate_secret = false

  explicit_auth_flows = [
    "ALLOW_USER_PASSWORD_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH",
    "ALLOW_USER_SRP_AUTH"
  ]

  access_token_validity  = 60
  id_token_validity      = 60
  refresh_token_validity = 7

  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "days"
  }
}

# ------------------------------------------------------------
# 2. API Gateway HTTP API (v2) + Cognito JWT Authorizer + Throttling
# ------------------------------------------------------------

resource "aws_apigatewayv2_api" "chat" {
  name          = "${var.prefix}-chat-api"
  protocol_type = "HTTP"

  cors_configuration {
    allow_origins = [local.frontend_origin]
    allow_methods = ["POST", "OPTIONS"]
    allow_headers = ["authorization", "content-type"]
    max_age       = 3600
  }

  tags = {
    Project     = "agentic-ai-lab"
    Environment = "dev"
    Phase       = "7-web-human-auth"
  }
}

resource "aws_apigatewayv2_authorizer" "cognito" {
  api_id           = aws_apigatewayv2_api.chat.id
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]
  name             = "${var.prefix}-cognito-human-jwt"

  jwt_configuration {
    audience = [aws_cognito_user_pool_client.spa.id]
    issuer   = "https://cognito-idp.${var.region}.amazonaws.com/${aws_cognito_user_pool.users.id}"
  }
}

resource "aws_apigatewayv2_integration" "agent" {
  api_id                 = aws_apigatewayv2_api.chat.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.lab["agent"].invoke_arn
  payload_format_version = "2.0"
  timeout_milliseconds   = 30000
}

resource "aws_apigatewayv2_route" "chat" {
  api_id             = aws_apigatewayv2_api.chat.id
  route_key          = "POST /chat"
  target             = "integrations/${aws_apigatewayv2_integration.agent.id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito.id
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.chat.id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_burst_limit = 5
    throttling_rate_limit  = 2
  }
}

resource "aws_lambda_permission" "apigw_agent" {
  statement_id  = "AllowAPIGatewayInvokeAgent"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.lab["agent"].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.chat.execution_arn}/*/*"
}

resource "aws_apigatewayv2_integration" "direct" {
  api_id                 = aws_apigatewayv2_api.chat.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.lab["direct"].invoke_arn
  payload_format_version = "2.0"
  timeout_milliseconds   = 30000
}

resource "aws_apigatewayv2_route" "direct" {
  api_id             = aws_apigatewayv2_api.chat.id
  route_key          = "POST /direct"
  target             = "integrations/${aws_apigatewayv2_integration.direct.id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito.id
}

resource "aws_lambda_permission" "apigw_direct" {
  statement_id  = "AllowAPIGatewayInvokeDirect"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.lab["direct"].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.chat.execution_arn}/*/*"
}

# ------------------------------------------------------------
# 3. ACM TLS Certificate (us-east-1) + Route 53 DNS Validation
# ------------------------------------------------------------

resource "aws_acm_certificate" "frontend" {
  domain_name       = var.frontend_domain
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = {
    Project     = "agentic-ai-lab"
    Environment = "dev"
    Phase       = "7-web-human-auth"
  }
}

resource "aws_route53_record" "frontend_cert_validation" {
  for_each = {
    for dvo in aws_acm_certificate.frontend.domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  }

  allow_overwrite = true
  name            = each.value.name
  records         = [each.value.record]
  ttl             = 60
  type            = each.value.type
  zone_id         = var.route53_zone_id
}

resource "aws_acm_certificate_validation" "frontend" {
  certificate_arn         = aws_acm_certificate.frontend.arn
  validation_record_fqdns = [for record in aws_route53_record.frontend_cert_validation : record.fqdn]
}

# ------------------------------------------------------------
# 4. Private S3 Frontend + CloudFront (OAC) + Route 53 Alias
# ------------------------------------------------------------

resource "aws_s3_bucket" "frontend" {
  bucket = local.frontend_bucket

  tags = {
    Project     = "agentic-ai-lab"
    Environment = "dev"
    Phase       = "7-web-human-auth"
  }
}

resource "aws_s3_bucket_public_access_block" "frontend" {
  bucket                  = aws_s3_bucket.frontend.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "frontend" {
  bucket = aws_s3_bucket.frontend.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_cloudfront_origin_access_control" "frontend" {
  name                              = "${var.prefix}-frontend-oac"
  description                       = "OAC for private FlexLab frontend S3 bucket"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_distribution" "frontend" {
  enabled             = true
  is_ipv6_enabled     = true
  default_root_object = "index.html"
  aliases             = [var.frontend_domain]
  price_class         = "PriceClass_100"

  origin {
    domain_name              = aws_s3_bucket.frontend.bucket_regional_domain_name
    origin_id                = "s3-frontend"
    origin_access_control_id = aws_cloudfront_origin_access_control.frontend.id
  }

  default_cache_behavior {
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD"]
    target_origin_id       = "s3-frontend"
    viewer_protocol_policy = "redirect-to-https"
    compress               = true

    forwarded_values {
      query_string = false
      cookies {
        forward = "none"
      }
    }

    min_ttl     = 0
    default_ttl = 300
    max_ttl     = 3600
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.frontend.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }

  tags = {
    Project     = "agentic-ai-lab"
    Environment = "dev"
    Phase       = "7-web-human-auth"
  }
}

resource "aws_s3_bucket_policy" "frontend" {
  bucket = aws_s3_bucket.frontend.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowCloudFrontOACReadOnly"
      Effect    = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action    = "s3:GetObject"
      Resource  = "${aws_s3_bucket.frontend.arn}/*"
      Condition = {
        StringEquals = {
          "AWS:SourceArn" = aws_cloudfront_distribution.frontend.arn
        }
      }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.frontend]
}

resource "aws_s3_object" "frontend_index" {
  bucket       = aws_s3_bucket.frontend.id
  key          = "index.html"
  source       = "${path.module}/../frontend/index.html"
  source_hash  = filemd5("${path.module}/../frontend/index.html")
  content_type = "text/html; charset=utf-8"
}

resource "aws_s3_object" "frontend_config" {
  bucket       = aws_s3_bucket.frontend.id
  key          = "config.json"
  content_type = "application/json"
  content = jsonencode({
    apiUrl     = aws_apigatewayv2_api.chat.api_endpoint
    region     = var.region
    userPoolId = aws_cognito_user_pool.users.id
    clientId   = aws_cognito_user_pool_client.spa.id
  })
}

resource "aws_route53_record" "frontend_a" {
  zone_id = var.route53_zone_id
  name    = var.frontend_domain
  type    = "A"

  alias {
    name                   = aws_cloudfront_distribution.frontend.domain_name
    zone_id                = aws_cloudfront_distribution.frontend.hosted_zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "frontend_aaaa" {
  zone_id = var.route53_zone_id
  name    = var.frontend_domain
  type    = "AAAA"

  alias {
    name                   = aws_cloudfront_distribution.frontend.domain_name
    zone_id                = aws_cloudfront_distribution.frontend.hosted_zone_id
    evaluate_target_health = false
  }
}

# ------------------------------------------------------------
# Outputs
# ------------------------------------------------------------

output "phase7_frontend_url" {
  value = local.frontend_origin
}

output "phase7_api_url" {
  value = aws_apigatewayv2_api.chat.api_endpoint
}

output "phase7_human_user_pool_id" {
  value = aws_cognito_user_pool.users.id
}

output "phase7_human_spa_client_id" {
  value = aws_cognito_user_pool_client.spa.id
}

output "phase7_cloudfront_distribution_id" {
  value = aws_cloudfront_distribution.frontend.id
}
