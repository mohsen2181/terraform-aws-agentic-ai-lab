import base64
import json


def is_http_api_event(event: object) -> bool:
    return (
        isinstance(event, dict)
        and isinstance(event.get("requestContext"), dict)
        and isinstance(event["requestContext"].get("http"), dict)
    )


def parse_http_api_event(event: dict) -> dict:
    """Parse API Gateway HTTP API v2 event and bind actor_id strictly to verified JWT claims.sub."""
    claims = (
        event.get("requestContext", {})
        .get("authorizer", {})
        .get("jwt", {})
        .get("claims", {})
    )
    sub = claims.get("sub") if isinstance(claims, dict) else None
    if not isinstance(sub, str) or not sub.strip():
        raise PermissionError("Missing verified JWT subject (sub) claim")

    raw_body = event.get("body") or "{}"
    if event.get("isBase64Encoded") and isinstance(raw_body, str):
        raw_body = base64.b64decode(raw_body).decode("utf-8")

    try:
        body = json.loads(raw_body) if isinstance(raw_body, str) else raw_body
    except json.JSONDecodeError as exc:
        raise ValueError("Request body must be valid JSON") from exc

    if not isinstance(body, dict):
        raise ValueError("Request body must be a JSON object")

    session_id = body.get("session_id")
    # Security rule (ADR-09): ALWAYS override actor_id with verified JWT sub; never trust client body!
    return {
        "prompt": body.get("prompt"),
        "actor_id": sub.strip() if session_id is not None else None,
        "session_id": session_id,
        "memory_backend": body.get("memory_backend"),
    }


def http_json_response(status_code: int, payload: dict) -> dict:
    return {
        "statusCode": status_code,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(payload),
    }


def clean_answer(raw_text: str) -> str:
    """Strip reasoning traces and guarantee a non-empty user-facing fallback."""
    import re
    cleaned = re.sub(r"<thinking>.*?(?:</thinking>|$)", "", str(raw_text), flags=re.S | re.I).strip()
    cleaned = re.sub(r"</?finalAnswer\s*>", "", cleaned, flags=re.I).strip()
    if not cleaned:
        return (
            "I couldn't produce a final answer for that request "
            "(for example, weather is supported only for Seattle, Atlanta, and New York). "
            "Please try rephrasing or asking about a supported city or FlexLab policy."
        )
    return cleaned
