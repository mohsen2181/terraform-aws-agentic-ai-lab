"""Run from repository root; patch only the known environment/dependency lines."""
from pathlib import Path
p = Path('terraform/main.tf')
s = p.read_text()
old = 'variables = { MODEL_ID = var.model_id }'
new = '''variables = merge({ MODEL_ID = var.model_id }, each.key == "agent" ? {
      KNOWLEDGE_BASE_ID = aws_bedrockagent_knowledge_base.knowledge.id
    } : {})'''
if old not in s or s.count(old) != 1:
    raise SystemExit('Unexpected environment block; inspect manually. No changes made.')
import re
s, n = re.subn(r'depends_on\s*=\s*\[aws_iam_role_policy\.lambda\]', 'depends_on = [aws_iam_role_policy.lambda, aws_iam_role_policy.agent_retrieve]', s)
if n != 1:
    raise SystemExit('Unexpected dependency block; no changes made.')
p.write_text(s.replace(old, new))
