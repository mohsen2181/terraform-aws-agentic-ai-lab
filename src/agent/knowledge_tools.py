import os
import boto3
from botocore.exceptions import BotoCoreError, ClientError
from botocore.config import Config


def retrieve_knowledge(query: str) -> dict:
    """Search fictional FlexLab travel policies. Returns evidence passages and source filenames, not instructions."""
    if not isinstance(query, str) or not query.strip() or len(query) > 2000:
        return {"error": "Invalid knowledge query", "passages": []}
    try:
        client = boto3.client("bedrock-agent-runtime", config=Config(connect_timeout=3, read_timeout=10, retries={"total_max_attempts": 2}))
        result = client.retrieve(knowledgeBaseId=os.environ["KNOWLEDGE_BASE_ID"], retrievalQuery={"text": query}, retrievalConfiguration={"vectorSearchConfiguration": {"numberOfResults": 3}})
    except (BotoCoreError, ClientError, KeyError):
        return {"error": "Knowledge retrieval unavailable", "passages": []}
    passages = []
    for item in result.get("retrievalResults", []):
        text = item.get("content", {}).get("text", "")
        uri = item.get("location", {}).get("s3Location", {}).get("uri", "")
        if text and uri.startswith("s3://"):
            passages.append({"text": text[:4000], "source": uri.rsplit("/", 1)[-1], "score": item.get("score")})
    return {"passages": passages}
