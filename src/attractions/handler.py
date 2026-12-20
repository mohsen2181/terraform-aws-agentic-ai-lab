import os
import re
import time
import uuid

import boto3
from botocore.exceptions import ClientError

_SAFE_ID_RE = re.compile(r"^[a-zA-Z0-9_-]{1,64}$")
_TTL_SECONDS = 7 * 24 * 3600

STATIC_ATTRACTIONS = [
    {"slug": "space-needle", "name": "Space Needle", "city": "Seattle", "category": "landmark"},
    {"slug": "pike-place-market", "name": "Pike Place Market", "city": "Seattle", "category": "market"},
    {"slug": "museum-of-pop-culture", "name": "Museum of Pop Culture", "city": "Seattle", "category": "museum"},
]
VALID_SLUGS = {a["slug"] for a in STATIC_ATTRACTIONS}


def _get_ddb(client=None):
    return client or boto3.client("dynamodb")


def _validate_id(name: str, value: object) -> str:
    if not isinstance(value, str) or not _SAFE_ID_RE.fullmatch(value):
        raise ValueError(f"{name} must be 1-64 chars (letters, digits, '_' or '-')")
    return value


def _detect_tool_name(event: dict, context) -> str:
    # 1. AgentCore Gateway passes bedrockAgentCoreToolName in client_context.custom
    client_ctx = getattr(context, "client_context", None)
    custom = getattr(client_ctx, "custom", None) if client_ctx else None
    if isinstance(custom, dict) and custom.get("bedrockAgentCoreToolName"):
        raw = str(custom["bedrockAgentCoreToolName"])
        return raw.split("___")[-1]

    # 2. Direct invocation / test harness fallback
    if isinstance(event, dict) and event.get("tool"):
        return str(event["tool"])
    if isinstance(event, dict):
        if "reservation_id" in event:
            return "cancel_ticket"
        if "attraction_slug" in event or "idempotency_key" in event:
            return "reserve_ticket"
    return "list_attractions"


def list_attractions(table_name: str = "", ddb=None) -> dict:
    if not table_name:
        return {"attractions": STATIC_ATTRACTIONS, "count": len(STATIC_ATTRACTIONS), "simulated": True}

    client = _get_ddb(ddb)
    keys = [{"PK": {"S": f"ATTRACTION#{a['slug']}"}, "SK": {"S": "INVENTORY"}} for a in STATIC_ATTRACTIONS]
    resp = client.batch_get_item(RequestItems={table_name: {"Keys": keys}})
    rows = resp.get("Responses", {}).get(table_name, [])
    by_slug = {
        r["slug"]["S"]: {
            "slug": r["slug"]["S"],
            "name": r["name"]["S"],
            "city": r["city"]["S"],
            "category": r["category"]["S"],
            "available_tickets": int(r["available_tickets"]["N"]),
        }
        for r in rows
    }
    attractions = [by_slug.get(a["slug"], a) for a in STATIC_ATTRACTIONS]
    return {"attractions": attractions, "count": len(attractions), "simulated": True}


def reserve_ticket(event: dict, table_name: str, ddb=None) -> dict:
    if not table_name:
        return {"error": "RESERVATIONS_TABLE_NOT_CONFIGURED"}

    if event.get("confirmed") is not True:
        return {
            "status": "CONFIRMATION_REQUIRED",
            "message": "Explicit user confirmation (confirmed=true) is required before reserving tickets.",
        }

    try:
        actor_id = _validate_id("actor_id", event.get("actor_id"))
        idempotency_key = _validate_id("idempotency_key", event.get("idempotency_key"))
    except ValueError as exc:
        return {"status": "INVALID_INPUT", "message": str(exc)}

    slug = str(event.get("attraction_slug", "")).strip().lower()
    if slug not in VALID_SLUGS:
        return {"status": "INVALID_ATTRACTION", "valid_slugs": sorted(VALID_SLUGS)}

    quantity = event.get("quantity")
    if isinstance(quantity, bool) or not isinstance(quantity, int) or not 1 <= quantity <= 5:
        return {"status": "INVALID_QUANTITY", "message": "quantity must be an integer between 1 and 5"}

    client = _get_ddb(ddb)
    reservation_id = f"res-{uuid.uuid4().hex[:12]}"
    ttl = int(time.time()) + _TTL_SECONDS

    try:
        client.transact_write_items(
            TransactItems=[
                {
                    "Update": {
                        "TableName": table_name,
                        "Key": {"PK": {"S": f"ATTRACTION#{slug}"}, "SK": {"S": "INVENTORY"}},
                        "UpdateExpression": "SET available_tickets = available_tickets - :q",
                        "ConditionExpression": "attribute_exists(PK) AND available_tickets >= :q",
                        "ExpressionAttributeValues": {":q": {"N": str(quantity)}},
                    }
                },
                {
                    "Put": {
                        "TableName": table_name,
                        "Item": {
                            "PK": {"S": f"ACTOR#{actor_id}"},
                            "SK": {"S": f"RES#{reservation_id}"},
                            "reservation_id": {"S": reservation_id},
                            "actor_id": {"S": actor_id},
                            "attraction_slug": {"S": slug},
                            "quantity": {"N": str(quantity)},
                            "status": {"S": "CONFIRMED"},
                            "idempotency_key": {"S": idempotency_key},
                            "ttl": {"N": str(ttl)},
                        },
                        "ConditionExpression": "attribute_not_exists(PK)",
                    }
                },
                {
                    "Put": {
                        "TableName": table_name,
                        "Item": {
                            "PK": {"S": f"IDEMP#{actor_id}#{idempotency_key}"},
                            "SK": {"S": "LOCK"},
                            "reservation_id": {"S": reservation_id},
                            "ttl": {"N": str(ttl)},
                        },
                        "ConditionExpression": "attribute_not_exists(PK)",
                    }
                },
            ]
        )
        return {
            "status": "CONFIRMED",
            "reservation_id": reservation_id,
            "actor_id": actor_id,
            "attraction_slug": slug,
            "quantity": quantity,
            "idempotent_replay": False,
            "simulated": True,
        }
    except ClientError as exc:
        if exc.response.get("Error", {}).get("Code") != "TransactionCanceledException":
            raise
        reasons = exc.response.get("CancellationReasons", [])
        # Index 2 is the idempotency lock Put
        if len(reasons) >= 3 and reasons[2].get("Code") == "ConditionalCheckFailed":
            lock = client.get_item(
                TableName=table_name,
                Key={"PK": {"S": f"IDEMP#{actor_id}#{idempotency_key}"}, "SK": {"S": "LOCK"}},
            ).get("Item")
            if lock:
                existing_id = lock["reservation_id"]["S"]
                existing = client.get_item(
                    TableName=table_name,
                    Key={"PK": {"S": f"ACTOR#{actor_id}"}, "SK": {"S": f"RES#{existing_id}"}},
                ).get("Item")
                if existing:
                    return {
                        "status": existing["status"]["S"],
                        "reservation_id": existing_id,
                        "actor_id": actor_id,
                        "attraction_slug": existing["attraction_slug"]["S"],
                        "quantity": int(existing["quantity"]["N"]),
                        "idempotent_replay": True,
                        "simulated": True,
                    }
        # Index 0 is the inventory decrement Update
        if len(reasons) >= 1 and reasons[0].get("Code") == "ConditionalCheckFailed":
            return {
                "status": "INSUFFICIENT_INVENTORY",
                "attraction_slug": slug,
                "requested_quantity": quantity,
            }
        raise


def cancel_ticket(event: dict, table_name: str, ddb=None) -> dict:
    if not table_name:
        return {"error": "RESERVATIONS_TABLE_NOT_CONFIGURED"}

    try:
        actor_id = _validate_id("actor_id", event.get("actor_id"))
        reservation_id = _validate_id("reservation_id", event.get("reservation_id"))
    except ValueError as exc:
        return {"status": "INVALID_INPUT", "message": str(exc)}

    client = _get_ddb(ddb)
    res_item = client.get_item(
        TableName=table_name,
        Key={"PK": {"S": f"ACTOR#{actor_id}"}, "SK": {"S": f"RES#{reservation_id}"}},
    ).get("Item")

    if not res_item:
        return {
            "status": "NOT_FOUND_OR_UNAUTHORIZED",
            "message": "Reservation not found for this actor_id.",
        }

    if res_item["status"]["S"] != "CONFIRMED":
        return {
            "status": "ALREADY_CANCELLED",
            "reservation_id": reservation_id,
        }

    slug = res_item["attraction_slug"]["S"]
    quantity = int(res_item["quantity"]["N"])

    try:
        client.transact_write_items(
            TransactItems=[
                {
                    "Update": {
                        "TableName": table_name,
                        "Key": {"PK": {"S": f"ACTOR#{actor_id}"}, "SK": {"S": f"RES#{reservation_id}"}},
                        "UpdateExpression": "SET #s = :cancelled",
                        "ConditionExpression": "attribute_exists(PK) AND #s = :confirmed",
                        "ExpressionAttributeNames": {"#s": "status"},
                        "ExpressionAttributeValues": {
                            ":confirmed": {"S": "CONFIRMED"},
                            ":cancelled": {"S": "CANCELLED"},
                        },
                    }
                },
                {
                    "Update": {
                        "TableName": table_name,
                        "Key": {"PK": {"S": f"ATTRACTION#{slug}"}, "SK": {"S": "INVENTORY"}},
                        "UpdateExpression": "SET available_tickets = available_tickets + :q",
                        "ConditionExpression": "attribute_exists(PK)",
                        "ExpressionAttributeValues": {":q": {"N": str(quantity)}},
                    }
                },
            ]
        )
        return {
            "status": "CANCELLED",
            "reservation_id": reservation_id,
            "actor_id": actor_id,
            "restored_tickets": quantity,
            "simulated": True,
        }
    except ClientError as exc:
        if exc.response.get("Error", {}).get("Code") == "TransactionCanceledException":
            return {"status": "ALREADY_CANCELLED", "reservation_id": reservation_id}
        raise


def handler(event, context):
    event = event if isinstance(event, dict) else {}
    table_name = os.environ.get("RESERVATIONS_TABLE", "").strip()
    tool_name = _detect_tool_name(event, context)

    if tool_name == "reserve_ticket":
        return reserve_ticket(event, table_name)
    if tool_name == "cancel_ticket":
        return cancel_ticket(event, table_name)
    return list_attractions(table_name)
