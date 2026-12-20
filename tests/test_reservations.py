import copy
import sys
import unittest
from pathlib import Path

from botocore.exceptions import ClientError

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src" / "attractions"))

import handler as h


class InMemoryTransactionalDDB:
    """Minimal in-memory DynamoDB stub supporting conditional TransactWriteItems."""

    def __init__(self, initial_tickets=3):
        self.items = {
            ("ATTRACTION#space-needle", "INVENTORY"): {
                "PK": {"S": "ATTRACTION#space-needle"},
                "SK": {"S": "INVENTORY"},
                "slug": {"S": "space-needle"},
                "name": {"S": "Space Needle"},
                "city": {"S": "Seattle"},
                "category": {"S": "landmark"},
                "available_tickets": {"N": str(initial_tickets)},
            }
        }

    def get_item(self, TableName, Key):
        k = (Key["PK"]["S"], Key["SK"]["S"])
        item = self.items.get(k)
        return {"Item": copy.deepcopy(item)} if item else {}

    def batch_get_item(self, RequestItems):
        table, spec = next(iter(RequestItems.items()))
        found = []
        for Key in spec["Keys"]:
            k = (Key["PK"]["S"], Key["SK"]["S"])
            if k in self.items:
                found.append(copy.deepcopy(self.items[k]))
        return {"Responses": {table: found}}

    def transact_write_items(self, TransactItems):
        staged = copy.deepcopy(self.items)
        reasons = [{"Code": "None"} for _ in TransactItems]
        failed = False

        for idx, op in enumerate(TransactItems):
            if "Put" in op:
                item = op["Put"]["Item"]
                k = (item["PK"]["S"], item["SK"]["S"])
                cond = op["Put"].get("ConditionExpression", "")
                if "attribute_not_exists(PK)" in cond and k in staged:
                    reasons[idx] = {"Code": "ConditionalCheckFailed"}
                    failed = True
                else:
                    staged[k] = copy.deepcopy(item)
            elif "Update" in op:
                upd = op["Update"]
                k = (upd["Key"]["PK"]["S"], upd["Key"]["SK"]["S"])
                cond = upd.get("ConditionExpression", "")
                expr = upd.get("UpdateExpression", "")
                vals = upd.get("ExpressionAttributeValues", {})
                if k not in staged:
                    reasons[idx] = {"Code": "ConditionalCheckFailed"}
                    failed = True
                    continue
                row = staged[k]
                if "available_tickets >= :q" in cond:
                    q = int(vals[":q"]["N"])
                    avail = int(row["available_tickets"]["N"])
                    if avail < q:
                        reasons[idx] = {"Code": "ConditionalCheckFailed"}
                        failed = True
                    else:
                        row["available_tickets"]["N"] = str(avail - q)
                elif "#s = :confirmed" in cond:
                    if row["status"]["S"] != vals[":confirmed"]["S"]:
                        reasons[idx] = {"Code": "ConditionalCheckFailed"}
                        failed = True
                    else:
                        row["status"]["S"] = vals[":cancelled"]["S"]
                elif "available_tickets + :q" in expr:
                    q = int(vals[":q"]["N"])
                    row["available_tickets"]["N"] = str(int(row["available_tickets"]["N"]) + q)

        if failed:
            raise ClientError(
                {
                    "Error": {"Code": "TransactionCanceledException", "Message": "Canceled"},
                    "CancellationReasons": reasons,
                },
                "TransactWriteItems",
            )
        self.items = staged


class ReservationTests(unittest.TestCase):
    def test_requires_explicit_confirmation(self):
        ddb = InMemoryTransactionalDDB()
        res = h.reserve_ticket(
            {
                "actor_id": "alice",
                "attraction_slug": "space-needle",
                "quantity": 2,
                "idempotency_key": "k1",
                "confirmed": False,
            },
            "tbl",
            ddb=ddb,
        )
        self.assertEqual(res["status"], "CONFIRMATION_REQUIRED")
        self.assertEqual(ddb.items[("ATTRACTION#space-needle", "INVENTORY")]["available_tickets"]["N"], "3")

    def test_reserve_and_idempotent_replay(self):
        ddb = InMemoryTransactionalDDB(initial_tickets=3)
        payload = {
            "actor_id": "alice",
            "attraction_slug": "space-needle",
            "quantity": 2,
            "idempotency_key": "req-100",
            "confirmed": True,
        }
        first = h.reserve_ticket(payload, "tbl", ddb=ddb)
        self.assertEqual(first["status"], "CONFIRMED")
        self.assertFalse(first["idempotent_replay"])
        self.assertEqual(ddb.items[("ATTRACTION#space-needle", "INVENTORY")]["available_tickets"]["N"], "1")

        # Replay with same idempotency_key must NOT decrement inventory again
        second = h.reserve_ticket(payload, "tbl", ddb=ddb)
        self.assertEqual(second["status"], "CONFIRMED")
        self.assertTrue(second["idempotent_replay"])
        self.assertEqual(second["reservation_id"], first["reservation_id"])
        self.assertEqual(ddb.items[("ATTRACTION#space-needle", "INVENTORY")]["available_tickets"]["N"], "1")

    def test_prevents_overselling(self):
        ddb = InMemoryTransactionalDDB(initial_tickets=1)
        res = h.reserve_ticket(
            {
                "actor_id": "alice",
                "attraction_slug": "space-needle",
                "quantity": 2,
                "idempotency_key": "req-oversell",
                "confirmed": True,
            },
            "tbl",
            ddb=ddb,
        )
        self.assertEqual(res["status"], "INSUFFICIENT_INVENTORY")
        self.assertEqual(ddb.items[("ATTRACTION#space-needle", "INVENTORY")]["available_tickets"]["N"], "1")

    def test_owner_isolation_and_cancel_restores_inventory(self):
        ddb = InMemoryTransactionalDDB(initial_tickets=3)
        booked = h.reserve_ticket(
            {
                "actor_id": "alice",
                "attraction_slug": "space-needle",
                "quantity": 2,
                "idempotency_key": "req-200",
                "confirmed": True,
            },
            "tbl",
            ddb=ddb,
        )
        res_id = booked["reservation_id"]

        # Bob cannot cancel Alice's reservation
        bob_try = h.cancel_ticket({"actor_id": "bob", "reservation_id": res_id}, "tbl", ddb=ddb)
        self.assertEqual(bob_try["status"], "NOT_FOUND_OR_UNAUTHORIZED")
        self.assertEqual(ddb.items[("ATTRACTION#space-needle", "INVENTORY")]["available_tickets"]["N"], "1")

        # Alice cancels -> inventory restored to 3
        alice_cancel = h.cancel_ticket({"actor_id": "alice", "reservation_id": res_id}, "tbl", ddb=ddb)
        self.assertEqual(alice_cancel["status"], "CANCELLED")
        self.assertEqual(alice_cancel["restored_tickets"], 2)
        self.assertEqual(ddb.items[("ATTRACTION#space-needle", "INVENTORY")]["available_tickets"]["N"], "3")

        # Duplicate cancel rejected (no double inventory restore!)
        dup = h.cancel_ticket({"actor_id": "alice", "reservation_id": res_id}, "tbl", ddb=ddb)
        self.assertEqual(dup["status"], "ALREADY_CANCELLED")
        self.assertEqual(ddb.items[("ATTRACTION#space-needle", "INVENTORY")]["available_tickets"]["N"], "3")


if __name__ == "__main__":
    unittest.main()
