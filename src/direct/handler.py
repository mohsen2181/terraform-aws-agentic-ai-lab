import base64
import json
import os
import time

import boto3

client = boto3.client("bedrock-runtime")


def _is_http_api(event) -> bool:
    return (
        isinstance(event, dict)
        and isinstance(event.get("requestContext"), dict)
        and isinstance(event["requestContext"].get("http"), dict)
    )


def _invoke_bedrock(prompt: str) -> dict:
    if not isinstance(prompt, str) or not 1 <= len(prompt) <= 4000:
        raise ValueError("prompt must contain 1–4000 characters")
    start = time.monotonic()
    r = client.converse(
        modelId=os.environ["MODEL_ID"],
        system=[{
            "text": (
                "You are a travel assistant. Do not invent live availability, "
                "weather or bookings. Clearly disclose missing data."
            )
        }],
        messages=[{"role": "user", "content": [{"text": prompt}]}],
        inferenceConfig={"maxTokens": 1024, "temperature": 0.1},
    )
    answer = "\n".join(
        x["text"] for x in r["output"]["message"]["content"] if "text" in x
    ).strip()
    return {
        "answer": answer,
        "usage": r.get("usage", {}),
        "model_calls": 1,
        "latency_ms": round((time.monotonic() - start) * 1000),
    }


def handler(event, context):
    if _is_http_api(event):
        raw = event.get("body") or "{}"
        if event.get("isBase64Encoded") and isinstance(raw, str):
            raw = base64.b64decode(raw).decode("utf-8")
        try:
            body = json.loads(raw) if isinstance(raw, str) else raw
            prompt = body.get("prompt") if isinstance(body, dict) else None
            res = _invoke_bedrock(prompt)
        except (ValueError, json.JSONDecodeError) as exc:
            return {
                "statusCode": 400,
                "headers": {"Content-Type": "application/json"},
                "body": json.dumps({"error": str(exc)}),
            }

        usage = res["usage"]
        payload = {
            "answer": res["answer"],
            "latency_ms": res["latency_ms"],
            "memory": {"backend": "none", "enabled": False, "loaded_messages": 0},
            "metrics": {
                "total_cycles": 1,
                "accumulated_usage": {
                    "inputTokens": usage.get("inputTokens", 0),
                    "outputTokens": usage.get("outputTokens", 0),
                    "totalTokens": usage.get("totalTokens", 0),
                },
                "tools": [],
            },
            "trace": {
                "tool_profile": "direct",
                "impacted_nodes": ["user", "apigw", "direct_lambda", "bedrock"],
                "gateway_discovered": [],
                "steps": [
                    "API Gateway validated Human Cognito JWT and routed POST /direct to Direct Lambda (256 MB, no Strands)",
                    "Direct Lambda called Amazon Bedrock Nova Lite Converse API directly (1 cycle, zero tools)",
                ],
            },
        }
        return {
            "statusCode": 200,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps(payload),
        }

    return _invoke_bedrock(event.get("prompt") if isinstance(event, dict) else None)
