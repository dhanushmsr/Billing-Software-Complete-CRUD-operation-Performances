import re
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional, Tuple

import bcrypt
import jwt
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError, VerifyMismatchError

from app.core.config import settings

# Argon2id parameters follow the OWASP Password Storage Cheat Sheet minimum
# (m=19 MiB, t=2, p=1). Raise via configuration review, not per-call.
_ph = PasswordHasher(time_cost=2, memory_cost=19456, parallelism=1)

# A hash of a random value, verified against when the account does not exist so that
# unknown-user and wrong-password responses take comparable time.
_DUMMY_HASH = _ph.hash(uuid.uuid4().hex)

# Passwords that were hardcoded in earlier versions of this repository or are trivially
# guessable. They are rejected everywhere a password is set, and used to quarantine any
# legacy account still carrying one of them.
KNOWN_COMPROMISED_PASSWORDS = frozenset({
    "123",
    "123456",
    "admindevsecure#2026",
    "demopassword#2026",
    "vendordevsecure#2026",
    "changemeinprod123!",
})

_COMMON_WEAK = frozenset({
    "password", "password1", "password123", "qwerty123", "letmein123", "admin123456",
    "welcome123", "iloveyou123", "12345678", "123456789", "1234567890", "qwertyuiop",
})

MIN_PASSWORD_LENGTH = 10


def validate_password_strength(password: str) -> List[str]:
    """Returns a list of problems; an empty list means acceptable."""
    problems: List[str] = []
    if len(password) < MIN_PASSWORD_LENGTH:
        problems.append(f"must be at least {MIN_PASSWORD_LENGTH} characters")
    if len(password.encode("utf-8")) > 256:
        problems.append("must be at most 256 bytes")
    low = password.lower()
    if low in KNOWN_COMPROMISED_PASSWORDS or low in _COMMON_WEAK:
        problems.append("is a known compromised or common password")
    if len(set(password)) < 5:
        problems.append("is too repetitive")
    classes = sum(bool(re.search(p, password)) for p in (r"[a-z]", r"[A-Z]", r"\d", r"[^A-Za-z0-9]"))
    if classes < 3:
        problems.append("must mix at least three of: lowercase, uppercase, digits, symbols")
    return problems


def hash_password(password: str) -> str:
    """Hashes a password with Argon2id (unique random salt per hash)."""
    return _ph.hash(password)


def verify_password(plain_password: str, hashed_password: str) -> bool:
    """Verifies against Argon2id, or a legacy bcrypt hash (upgraded on next login)."""
    if not hashed_password:
        return False
    try:
        if hashed_password.startswith("$argon2"):
            return _ph.verify(hashed_password, plain_password)
        if hashed_password.startswith(("$2a$", "$2b$", "$2y$")):
            return bcrypt.checkpw(plain_password.encode("utf-8"), hashed_password.encode("utf-8"))
    except (VerifyMismatchError, VerificationError, InvalidHashError, ValueError):
        return False
    except Exception:
        return False
    return False


def password_needs_rehash(hashed_password: str) -> bool:
    """True for legacy bcrypt hashes or Argon2id hashes made with outdated parameters."""
    if not hashed_password.startswith("$argon2"):
        return True
    try:
        return _ph.check_needs_rehash(hashed_password)
    except Exception:
        return True


def burn_password_verification() -> None:
    """Spend roughly one verification of time so unknown accounts are not distinguishable."""
    try:
        _ph.verify(_DUMMY_HASH, "not-the-password")
    except Exception:
        pass


# Stored in place of a hash when an account's credentials are quarantined. Matches no
# verifier, so no password can ever authenticate until an administrator sets a new one.
UNUSABLE_PASSWORD_HASH = "!quarantined"


def create_access_token(
    user_id: str,
    tenant_id: Optional[str],
    role: str,
    permissions: List[str],
    branch_ids: List[str] = None,
    expires_delta: Optional[timedelta] = None,
    session_id: Optional[str] = None,
) -> str:
    """
    Signed JWT access token. Claims are informational: the server always re-reads the
    user, tenant and role from the database and never trusts these claims for authorization.
    """
    now = datetime.now(timezone.utc)
    expire = now + (expires_delta or timedelta(minutes=settings.ACCESS_TOKEN_EXPIRE_MINUTES))

    to_encode: Dict[str, Any] = {
        "sub": user_id,
        "jti": uuid.uuid4().hex,
        "typ": "access",
        "sid": session_id,
        "iss": settings.JWT_ISSUER,
        "aud": settings.JWT_AUDIENCE,
        "tenant_id": tenant_id,
        "role": role,
        "permissions": permissions,
        "branch_ids": branch_ids or [],
        "exp": expire,
        "iat": now,
        "iat_ms": int(now.timestamp() * 1000),  # sub-second precision for revocation cutoffs
        "nbf": now,
    }
    return jwt.encode(to_encode, settings.effective_secret_key, algorithm=settings.ALGORITHM)


def decode_access_token(token: str) -> Dict[str, Any]:
    """Verifies signature, algorithm, expiry, issuer, audience and token type."""
    payload = jwt.decode(
        token,
        settings.effective_secret_key,
        algorithms=[settings.ALGORITHM],
        issuer=settings.JWT_ISSUER,
        audience=settings.JWT_AUDIENCE,
        options={"require": ["exp", "iat", "sub", "jti", "iss", "aud"]},
    )
    if payload.get("typ") != "access":
        raise jwt.InvalidTokenError("wrong token type")
    return payload


def create_mfa_challenge_token(user_id: str, minutes: int = 5) -> str:
    """Short-lived proof that the password step succeeded; grants nothing except the MFA login call."""
    now = datetime.now(timezone.utc)
    return jwt.encode(
        {"sub": user_id, "jti": uuid.uuid4().hex, "typ": "mfa", "iss": settings.JWT_ISSUER,
         "aud": settings.JWT_AUDIENCE, "iat": now, "exp": now + timedelta(minutes=minutes)},
        settings.effective_secret_key, algorithm=settings.ALGORITHM,
    )


def decode_mfa_challenge_token(token: str) -> Dict[str, Any]:
    payload = jwt.decode(
        token, settings.effective_secret_key, algorithms=[settings.ALGORITHM],
        issuer=settings.JWT_ISSUER, audience=settings.JWT_AUDIENCE,
        options={"require": ["exp", "iat", "sub", "jti", "iss", "aud"]},
    )
    if payload.get("typ") != "mfa":
        raise jwt.InvalidTokenError("wrong token type")
    return payload
