resource "aws_iam_role_policy" "agent_retrieve" {
  name = "knowledge-retrieve"
  role = aws_iam_role.lambda["agent"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["bedrock:Retrieve"]
      Resource = aws_bedrockagent_knowledge_base.knowledge.arn
    }]
  })
}
