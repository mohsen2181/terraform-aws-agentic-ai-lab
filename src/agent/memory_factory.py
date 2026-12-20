import os
import re

from agentcore_memory import AgentCoreMemoryAdapter

_SAFE_ID_RE = re.compile(r"^[a-zA-Z0-9_-]{1,64}$")
_VALID_BACKENDS = {"none", "s3", "agentcore"}


def validate_identifier(name: str, value: object) -> str:
    """Validate actor_id or session_id to prevent path traversal and cross-tenant leaks."""
    if not isinstance(value, str) or not _SAFE_ID_RE.fullmatch(value):
        raise ValueError(
            f"{name} must be 1-64 characters using only letters, digits, '_' or '-'"
        )
    return value


def resolve_backend(requested: object = None) -> str:
    raw = requested if requested is not None else os.environ.get("MEMORY_BACKEND", "none")
    if not isinstance(raw, str):
        raise ValueError("memory_backend must be a string")
    value = raw.strip().lower() or "none"
    if value not in _VALID_BACKENDS:
        raise ValueError(f"Unsupported MEMORY_BACKEND: {value}")
    return value


def build_memory(
    actor_id: object = None,
    session_id: object = None,
    *,
    backend: str | None = None,
    bucket: str | None = None,
    memory_id: str | None = None,
    s3_manager_cls=None,
    agentcore_client=None,
):
    """Build memory hooks scoped strictly to (actor_id, session_id).

    Returns a dict: {"backend": str, "session_manager": S3SessionManager|None, "agentcore_memory": AgentCoreMemoryAdapter|None}
    """
    if actor_id is None and session_id is None:
        return {"backend": "none", "session_manager": None, "agentcore_memory": None}
    if actor_id is None or session_id is None:
        raise ValueError(
            "Both actor_id and session_id are required when using session memory"
        )

    safe_actor = validate_identifier("actor_id", actor_id)
    safe_session = validate_identifier("session_id", session_id)
    resolved_backend = resolve_backend(backend)

    if resolved_backend == "none":
        return {"backend": "none", "session_manager": None, "agentcore_memory": None}

    if resolved_backend == "s3":
        resolved_bucket = (
            bucket if bucket is not None else os.environ.get("SESSIONS_BUCKET", "")
        ).strip()
        if not resolved_bucket:
            raise ValueError("SESSIONS_BUCKET must be configured when MEMORY_BACKEND=s3")

        if s3_manager_cls is None:
            from strands.session.s3_session_manager import S3SessionManager
            s3_manager_cls = S3SessionManager

        return {
            "backend": "s3",
            "session_manager": s3_manager_cls(
                session_id=safe_session,
                bucket=resolved_bucket,
                prefix=f"agent-sessions/{safe_actor}",
            ),
            "agentcore_memory": None,
        }

    if resolved_backend == "agentcore":
        resolved_memory_id = (
            memory_id
            if memory_id is not None
            else os.environ.get("AGENTCORE_MEMORY_ID", "")
        ).strip()
        if not resolved_memory_id:
            raise ValueError(
                "AGENTCORE_MEMORY_ID must be configured when MEMORY_BACKEND=agentcore"
            )
        return {
            "backend": "agentcore",
            "session_manager": None,
            "agentcore_memory": AgentCoreMemoryAdapter(
                memory_id=resolved_memory_id,
                actor_id=safe_actor,
                session_id=safe_session,
                client=agentcore_client,
            ),
        }

    raise ValueError(f"Unsupported MEMORY_BACKEND: {resolved_backend}")


def build_session_manager(*args, **kwargs):
    """Backward-compatible helper returning S3SessionManager or None."""
    return build_memory(*args, **kwargs)["session_manager"]
