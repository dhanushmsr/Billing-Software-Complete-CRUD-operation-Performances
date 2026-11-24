"""
Server-side sessions with rotating refresh tokens.

* A session (one per login/device) has an absolute lifetime cap.
* The refresh token is a random 256-bit opaque value; only its SHA-256 hash is stored.
* Every refresh consumes the presented token and issues a new one (rotation).
* Presenting an already-consumed token means it was copied: the whole session is revoked
  (reuse detection) and the event is audited.
* Access tokens carry the session id (`sid`) and are rejected as soon as the session is revoked.
"""
import hashlib
import secrets
import uuid
from app.services.audit import append as _audit_append
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional, Tuple

from app.core.config import settings
from app.core.security import create_access_token


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _as_utc(v: Optional[datetime]) -> Optional[datetime]:
    if v is None:
        return None
    return v if v.tzinfo else v.replace(tzinfo=timezone.utc)


def hash_refresh_token(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


async def _audit(db, action: str, user_id: str, tenant_id: Optional[str], outcome: str, details: str = ""):
    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}", "tenant_id": tenant_id, "user_id": user_id,
        "action": action, "resource": "session", "outcome": outcome, "details": details, "created_at": _now(),
    })


async def _issue_refresh(db, session_id: str, user_id: str) -> str:
    token = secrets.token_urlsafe(48)
    await db.refresh_tokens.insert_one({
        "token_hash": hash_refresh_token(token), "session_id": session_id, "user_id": user_id,
        "used": False, "created_at": _now(),
        "expires_at": _now() + timedelta(days=settings.REFRESH_TOKEN_EXPIRE_DAYS),
    })
    return token


def _access_for(user: Dict[str, Any], session_id: str) -> str:
    return create_access_token(
        user_id=user["user_id"], tenant_id=user.get("tenant_id"), role=user["role"],
        permissions=user.get("permissions", []), branch_ids=user.get("branch_ids", []),
        session_id=session_id,
    )


async def create_session(db, user: Dict[str, Any], user_agent: str = "", ip: str = "") -> Tuple[str, str, str]:
    """Returns (access_token, refresh_token, session_id)."""
    now = _now()
    session_id = f"ses-{uuid.uuid4().hex[:16]}"
    await db.sessions.insert_one({
        "session_id": session_id, "user_id": user["user_id"], "tenant_id": user.get("tenant_id"),
        "created_at": now, "last_used_at": now,
        "absolute_expires_at": now + timedelta(days=settings.SESSION_ABSOLUTE_DAYS),
        "revoked": False, "revoked_reason": None,
        "user_agent": (user_agent or "")[:200], "ip": (ip or "")[:64],
    })
    refresh = await _issue_refresh(db, session_id, user["user_id"])
    await _audit(db, "SESSION_CREATED", user["user_id"], user.get("tenant_id"), "success")
    return _access_for(user, session_id), refresh, session_id


async def revoke_session(db, session_id: str, reason: str) -> None:
    await db.sessions.update_one(
        {"session_id": session_id, "revoked": False},
        {"$set": {"revoked": True, "revoked_reason": reason, "revoked_at": _now()}},
    )
    await db.refresh_tokens.delete_many({"session_id": session_id, "used": False})


async def revoke_user_sessions(db, user_id: str, reason: str, except_session_id: Optional[str] = None) -> int:
    query: Dict[str, Any] = {"user_id": user_id, "revoked": False}
    if except_session_id:
        query["session_id"] = {"$ne": except_session_id}
    res = await db.sessions.update_many(query, {"$set": {"revoked": True, "revoked_reason": reason, "revoked_at": _now()}})
    rt: Dict[str, Any] = {"user_id": user_id, "used": False}
    if except_session_id:
        rt["session_id"] = {"$ne": except_session_id}
    await db.refresh_tokens.delete_many(rt)
    return res.modified_count


async def session_is_active(db, session_id: str, user_id: str) -> bool:
    s = await db.sessions.find_one({"session_id": session_id, "user_id": user_id})
    if not s or s.get("revoked"):
        return False
    exp = _as_utc(s.get("absolute_expires_at"))
    return bool(exp and exp > _now())


class RefreshError(Exception):
    pass


async def rotate_refresh_token(db, presented: str) -> Tuple[str, str, Dict[str, Any]]:
    """Consumes `presented`, returns (new_access, new_refresh, user). Raises RefreshError."""
    th = hash_refresh_token(presented)
    record = await db.refresh_tokens.find_one({"token_hash": th})
    if not record:
        raise RefreshError("invalid")

    session_id, user_id = record["session_id"], record["user_id"]
    # Atomically claim the token. If it was already claimed, this is a replay of a stolen/old token.
    claimed = await db.refresh_tokens.find_one_and_update({"token_hash": th, "used": False}, {"$set": {"used": True}})
    if claimed is None:
        await revoke_session(db, session_id, "REFRESH_REUSE_DETECTED")
        await _audit(db, "REFRESH_TOKEN_REUSE_DETECTED", user_id, None, "denied",
                     "A consumed refresh token was presented; session revoked.")
        raise RefreshError("reuse")

    if _as_utc(record["expires_at"]) <= _now():
        raise RefreshError("expired")
    if not await session_is_active(db, session_id, user_id):
        raise RefreshError("session")

    user = await db.users.find_one({"user_id": user_id})
    if not user or not user.get("is_active", True) or user.get("must_change_password"):
        await revoke_session(db, session_id, "USER_STATE")
        raise RefreshError("user")
    if user.get("tenant_id"):
        tenant = await db.tenants.find_one({"tenant_id": user["tenant_id"]})
        if not tenant or tenant.get("status") != "ACTIVE":
            await revoke_session(db, session_id, "TENANT_STATE")
            raise RefreshError("tenant")
    cutoff = _as_utc(user.get("last_logout_all_at"))
    sess = await db.sessions.find_one({"session_id": session_id})
    if cutoff and _as_utc(sess["created_at"]) <= cutoff:
        await revoke_session(db, session_id, "GLOBAL_LOGOUT")
        raise RefreshError("session")

    await db.sessions.update_one({"session_id": session_id}, {"$set": {"last_used_at": _now()}})
    new_refresh = await _issue_refresh(db, session_id, user_id)
    return _access_for(user, session_id), new_refresh, user
