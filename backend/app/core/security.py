import bcrypt
import jwt
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional, List
from app.core.config import settings


def hash_password(password: str) -> str:
    """Hashes a plaintext password using bcrypt with standard salt rounds."""
    salt = bcrypt.gensalt(rounds=12)
    return bcrypt.hashpw(password.encode("utf-8"), salt).decode("utf-8")


def verify_password(plain_password: str, hashed_password: str) -> bool:
    """Verifies a plaintext password against the bcrypt hash."""
    try:
        return bcrypt.checkpw(
            plain_password.encode("utf-8"),
            hashed_password.encode("utf-8"),
        )
    except Exception:
        return False


def create_access_token(
    user_id: str,
    tenant_id: Optional[str],
    role: str,
    permissions: List[str],
    branch_ids: List[str] = None,
    expires_delta: Optional[timedelta] = None,
) -> str:
    """
    Generates a secure signed JWT access token.
    Includes unique jti (JWT ID) to support granular server-side token revocation / logout.
    """
    now = datetime.now(timezone.utc)
    if expires_delta:
        expire = now + expires_delta
    else:
        expire = now + timedelta(minutes=settings.ACCESS_TOKEN_EXPIRE_MINUTES)

    to_encode: Dict[str, Any] = {
        "sub": user_id,
        "jti": uuid.uuid4().hex,  # Unique JWT token identifier for revocation
        "tenant_id": tenant_id,
        "role": role,
        "permissions": permissions,
        "branch_ids": branch_ids or [],
        "exp": expire,
        "iat": now,
    }

    return jwt.encode(to_encode, settings.effective_secret_key, algorithm=settings.ALGORITHM)


def decode_access_token(token: str) -> Dict[str, Any]:
    """Decodes and cryptographically verifies JWT access token."""
    return jwt.decode(token, settings.effective_secret_key, algorithms=[settings.ALGORITHM])
