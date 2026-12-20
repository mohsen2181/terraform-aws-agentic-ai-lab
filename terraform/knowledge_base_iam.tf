resource "aws_iam_role" "knowledge" {
  name = "${var.prefix}-kb"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{
    Effect    = "Allow", Principal = { Service = "bedrock.amazonaws.com" }, Action = "sts:AssumeRole",
    Condition = { StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.kb.account_id }, ArnLike = { "aws:SourceArn" = "arn:${data.aws_partition.current.partition}:bedrock:${var.region}:${data.aws_caller_identity.kb.account_id}:knowledge-base/*" } }
  }] })
}
resource "aws_iam_role_policy" "knowledge" {
  role = aws_iam_role.knowledge.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["bedrock:InvokeModel"], Resource = local.kb_embedding_arn },
    { Effect = "Allow", Action = ["s3:ListBucket"], Resource = aws_s3_bucket.knowledge.arn },
    { Effect = "Allow", Action = ["s3:GetObject"], Resource = "${aws_s3_bucket.knowledge.arn}/policies/*" },
    { Effect = "Allow", Action = ["s3vectors:GetIndex", "s3vectors:QueryVectors", "s3vectors:PutVectors", "s3vectors:GetVectors", "s3vectors:DeleteVectors", "s3vectors:ListVectors"], Resource = aws_s3vectors_index.knowledge.index_arn }
  ] })
}
