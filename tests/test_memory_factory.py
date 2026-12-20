import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src" / "agent"))

from memory_factory import build_memory, build_session_manager, validate_identifier


class DummyS3SessionManager:
    def __init__(self, session_id: str, bucket: str, prefix: str = ""):
        self.session_id = session_id
        self.bucket = bucket
        self.prefix = prefix


class DummyAgentCoreClient:
    def __init__(self):
        self.created = []
        self.events = [
            {
                "eventTimestamp": "2026-12-20T18:00:00Z",
                "payload": [
                    {"conversational": {"role": "USER", "content": {"text": "Budget is $1200"}}},
                    {"conversational": {"role": "ASSISTANT", "content": {"text": "Noted $1200."}}},
                ],
            }
        ]

    def list_events(self, **kwargs):
        self.last_list_kwargs = kwargs
        return {"events": self.events}

    def create_event(self, **kwargs):
        self.created.append(kwargs)
        return {"event": {"eventId": "evt-1"}}


class MemoryFactoryTests(unittest.TestCase):
    def test_stateless_when_no_ids(self):
        self.assertIsNone(build_session_manager(backend="s3", bucket="b"))

    def test_requires_both_actor_and_session(self):
        with self.assertRaises(ValueError):
            build_memory(actor_id="alice", backend="s3", bucket="b")
        with self.assertRaises(ValueError):
            build_memory(session_id="sess1", backend="agentcore", memory_id="mem-1")

    def test_rejects_path_traversal_and_invalid_chars(self):
        for bad in ("", "../alice", "a/b", "alice bob", "a" * 65, 123):
            with self.assertRaises(ValueError):
                validate_identifier("actor_id", bad)

    def test_backend_none_returns_none(self):
        mem = build_memory(
            actor_id="alice",
            session_id="trip-1",
            backend="none",
            bucket="b",
            s3_manager_cls=DummyS3SessionManager,
        )
        self.assertEqual(mem["backend"], "none")
        self.assertIsNone(mem["session_manager"])
        self.assertIsNone(mem["agentcore_memory"])

    def test_s3_backend_namespaces_by_actor_id(self):
        mem = build_memory(
            actor_id="alice_01",
            session_id="seattle-trip",
            backend="s3",
            bucket="my-sessions-bucket",
            s3_manager_cls=DummyS3SessionManager,
        )
        mgr = mem["session_manager"]
        self.assertIsInstance(mgr, DummyS3SessionManager)
        self.assertEqual(mgr.session_id, "seattle-trip")
        self.assertEqual(mgr.bucket, "my-sessions-bucket")
        self.assertEqual(mgr.prefix, "agent-sessions/alice_01")

    def test_agentcore_backend_loads_and_saves_turns(self):
        fake = DummyAgentCoreClient()
        mem = build_memory(
            actor_id="alice_01",
            session_id="seattle-trip",
            backend="agentcore",
            memory_id="mem-123",
            agentcore_client=fake,
        )
        self.assertEqual(mem["backend"], "agentcore")
        self.assertIsNone(mem["session_manager"])
        adapter = mem["agentcore_memory"]
        msgs = adapter.load_messages()
        self.assertEqual(len(msgs), 2)
        self.assertEqual(msgs[0]["role"], "user")
        self.assertEqual(msgs[1]["role"], "assistant")
        adapter.save_turn("Flights are $350", "Remaining is $850")
        self.assertEqual(len(fake.created), 1)
        self.assertEqual(fake.created[0]["actorId"], "alice_01")
        self.assertEqual(fake.created[0]["sessionId"], "seattle-trip")

    def test_agentcore_backend_requires_memory_id(self):
        with self.assertRaises(ValueError):
            build_memory(
                actor_id="alice",
                session_id="trip-1",
                backend="agentcore",
                memory_id="",
            )


if __name__ == "__main__":
    unittest.main()
