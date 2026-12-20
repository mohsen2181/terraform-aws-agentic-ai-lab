data "aws_caller_identity" "kb" {}
locals {
  kb_name          = "${var.prefix}-kb"
  kb_bucket_name   = "${var.prefix}-docs-${data.aws_caller_identity.kb.account_id}-${var.region}"
  kb_embedding_arn = "arn:${data.aws_partition.current.partition}:bedrock:${var.region}::foundation-model/amazon.titan-embed-text-v2:0"
}
resource "aws_s3_bucket" "knowledge" {
  bucket = local.kb_bucket_name
}
resource "aws_s3_bucket_public_access_block" "knowledge" {
  bucket                  = aws_s3_bucket.knowledge.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
resource "aws_s3_bucket_server_side_encryption_configuration" "knowledge" {
  bucket = aws_s3_bucket.knowledge.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}
resource "aws_s3_object" "knowledge" {
  for_each     = fileset("${path.module}/../knowledge", "*.md")
  bucket       = aws_s3_bucket.knowledge.id
  key          = "policies/${each.value}"
  source       = "${path.module}/../knowledge/${each.value}"
  source_hash  = filemd5("${path.module}/../knowledge/${each.value}")
  content_type = "text/markdown"
}
resource "aws_s3vectors_vector_bucket" "knowledge" {
  vector_bucket_name = "${var.prefix}-vectors-${data.aws_caller_identity.kb.account_id}"
}
resource "aws_s3vectors_index" "knowledge" {
  vector_bucket_name = aws_s3vectors_vector_bucket.knowledge.vector_bucket_name
  index_name         = "travel-policies"
  data_type          = "float32"
  dimension          = 1024
  distance_metric    = "cosine"
  metadata_configuration {
    non_filterable_metadata_keys = ["AMAZON_BEDROCK_TEXT", "AMAZON_BEDROCK_METADATA"]
  }
}
resource "aws_bedrockagent_knowledge_base" "knowledge" {
  name     = local.kb_name
  role_arn = aws_iam_role.knowledge.arn
  knowledge_base_configuration {
    type = "VECTOR"
    vector_knowledge_base_configuration {
      embedding_model_arn = local.kb_embedding_arn
    }
  }
  storage_configuration {
    type = "S3_VECTORS"
    s3_vectors_configuration {
      index_arn = aws_s3vectors_index.knowledge.index_arn
    }
  }
  depends_on = [aws_iam_role_policy.knowledge]
}
resource "aws_bedrockagent_data_source" "knowledge" {
  name                 = "travel-policies"
  knowledge_base_id    = aws_bedrockagent_knowledge_base.knowledge.id
  data_deletion_policy = "DELETE"
  data_source_configuration {
    type = "S3"
    s3_configuration {
      bucket_arn         = aws_s3_bucket.knowledge.arn
      inclusion_prefixes = ["policies/"]
    }
  }
  depends_on = [aws_s3_object.knowledge]
}
output "knowledge_base_id" { value = aws_bedrockagent_knowledge_base.knowledge.id }
output "knowledge_data_source_id" { value = aws_bedrockagent_data_source.knowledge.data_source_id }
