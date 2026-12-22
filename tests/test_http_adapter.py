import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src" / "agent"))

from http_adapter import is_http_api_event, parse_http_api_event, http_json_response, clean_answer


class HttpAdapterTests(unittest.TestCase):
    def test_detects_http_api_event(self):
        self.assertFalse(is_http_api_event({"prompt": "hi"}))
        self.assertTrue(is_http_api_event({"requestContext": {"http": {"method": "POST"}}}))

    def test_forces_actor_id_from_verified_jwt_sub(self):
        event = {
            "requestContext": {
                "http": {"method": "POST"},
                "authorizer": {"jwt": {"claims": {"sub": "user-uuid-1234"}}},
            },
            "body": json.dumps({
                "prompt": "List attractions",
                "actor_id": "spoofed-admin",
                "session_id": "web-sess-1",
            }),
        }
        parsed = parse_http_api_event(event)
        self.assertEqual(parsed["actor_id"], "user-uuid-1234")
        self.assertEqual(parsed["session_id"], "web-sess-1")
        self.assertEqual(parsed["prompt"], "List attractions")

    def test_rejects_missing_jwt_sub(self):
        event = {
            "requestContext": {"http": {"method": "POST"}},
            "body": json.dumps({"prompt": "hi"}),
        }
        with self.assertRaises(PermissionError):
            parse_http_api_event(event)

    def test_rejects_invalid_json(self):
        event = {
            "requestContext": {
                "http": {"method": "POST"},
                "authorizer": {"jwt": {"claims": {"sub": "user-1"}}},
            },
            "body": "{bad json",
        }
        with self.assertRaises(ValueError):
            parse_http_api_event(event)

    def test_http_json_response_format(self):
        resp = http_json_response(200, {"ok": True})
        self.assertEqual(resp["statusCode"], 200)
        self.assertEqual(json.loads(resp["body"]), {"ok": True})



    def test_clean_answer_strips_thinking_and_handles_empty(self):
        self.assertEqual(clean_answer("<thinking>step</thinking>Hello"), "Hello")
        fallback = clean_answer("<thinking>Paris is not supported</thinking>")
        self.assertTrue(len(fallback) > 10)
        self.assertNotIn("<thinking>", fallback)



    def test_parses_tool_profile_and_discover_action(self):
        event = {
            "requestContext": {
                "http": {"method": "POST"},
                "authorizer": {"jwt": {"claims": {"sub": "user-1"}}},
            },
            "body": json.dumps({"action": "discover_tools", "tool_profile": "mcp"}),
        }
        parsed = parse_http_api_event(event)
        self.assertEqual(parsed["action"], "discover_tools")
        self.assertEqual(parsed["tool_profile"], "mcp")

    def test_rejects_invalid_tool_profile(self):
        event = {
            "requestContext": {
                "http": {"method": "POST"},
                "authorizer": {"jwt": {"claims": {"sub": "user-1"}}},
            },
            "body": json.dumps({"prompt": "hi", "tool_profile": "invalid"}),
        }
        with self.assertRaises(ValueError):
            parse_http_api_event(event)


    def test_clean_answer_deduplicates_consecutive_paragraphs(self):
        dup = (
            'The corporate hotel allowance is USD 180 per night.\n\n'
            'The corporate hotel allowance is USD 180 per night.'
        )
        self.assertEqual(
            clean_answer(dup),
            'The corporate hotel allowance is USD 180 per night.',
        )
        tagged = '<finalAnswer>Cap is $180.</finalAnswer>\n\nCap is $180.'
        self.assertEqual(clean_answer(tagged), 'Cap is $180.')


if __name__ == "__main__":
    unittest.main()
