from datetime import datetime, timezone
import boto3


class AgentCoreMemoryAdapter:
    """Lightweight short-term session memory adapter backed by Bedrock AgentCore Memory."""

    def __init__(
        self,
        memory_id: str,
        actor_id: str,
        session_id: str,
        *,
        client=None,
        max_events: int = 12,
    ):
        self.memory_id = memory_id
        self.actor_id = actor_id
        self.session_id = session_id
        self.max_events = max_events
        self.client = client or boto3.client("bedrock-agentcore")

    def load_messages(self) -> list[dict]:
        """Load recent conversational turns formatted for Strands Agent(messages=...)."""
        response = self.client.list_events(
            memoryId=self.memory_id,
            actorId=self.actor_id,
            sessionId=self.session_id,
            includePayloads=True,
            maxResults=self.max_events,
        )
        events = list(response.get("events", []))
        events.sort(key=lambda e: str(e.get("eventTimestamp", "")))

        messages: list[dict] = []
        for event in events[-self.max_events :]:
            for item in event.get("payload", []):
                conv = item.get("conversational")
                if not conv:
                    continue
                role_raw = str(conv.get("role", "")).upper()
                text = (conv.get("content") or {}).get("text", "")
                if not text:
                    continue
                if role_raw == "USER":
                    messages.append({"role": "user", "content": [{"text": text}]})
                elif role_raw == "ASSISTANT":
                    messages.append({"role": "assistant", "content": [{"text": text}]})
        return messages

    def save_turn(self, user_prompt: str, assistant_answer: str) -> None:
        """Persist a clean (USER, ASSISTANT) conversational turn as a single AgentCore event."""
        self.client.create_event(
            memoryId=self.memory_id,
            actorId=self.actor_id,
            sessionId=self.session_id,
            eventTimestamp=datetime.now(timezone.utc),
            payload=[
                {"conversational": {"role": "USER", "content": {"text": user_prompt}}},
                {
                    "conversational": {
                        "role": "ASSISTANT",
                        "content": {"text": assistant_answer},
                    }
                },
            ],
        )
