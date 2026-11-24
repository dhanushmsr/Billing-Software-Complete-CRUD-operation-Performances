"""TOTP (RFC 6238) multi-factor authentication with one-time recovery codes."""
import hashlib
import hmac
import secrets
import time
from typing import Any, Dict, List, Optional, Tuple

import pyotp

from app.core import crypto
from app.core.config import settings

RECOVERY_CODE_COUNT = 10


def _aad(user_id: str, field: str) -> str:
    return f"users:{user_id}:{field}"


def new_secret() -> str:
    return pyotp.random_base32()


def provisioning_uri(secret: str, account: str) -> str:
    return pyotp.TOTP(secret).provisioning_uri(name=account, issuer_name=settings.MFA_ISSUER)


def encrypt_secret(user_id: str, field: str, secret: str) -> Dict[str, Any]:
    return crypto.encrypt(secret, _aad(user_id, field))


def decrypt_secret(user_id: str, field: str, envelope: Dict[str, Any]) -> str:
    return crypto.decrypt_str(envelope, _aad(user_id, field))


def match_totp_step(secret: str, code: str, now: Optional[float] = None) -> Optional[int]:
    """Returns the 30-second step number the code is valid for (±1 step of clock skew), else None."""
    code = (code or "").strip().replace(" ", "")
    if not (code.isdigit() and len(code) == 6):
        return None
    t = pyotp.TOTP(secret)
    base = int((now if now is not None else time.time()) // 30)
    for step in (base, base - 1, base + 1):
        if hmac.compare_digest(t.at(step * 30), code):
            return step
    return None


def _hash_recovery(code: str) -> str:
    # Codes are high-entropy random values, so a fast keyed-free hash is appropriate (no dictionary).
    return hashlib.sha256(code.strip().upper().replace("-", "").encode("utf-8")).hexdigest()


def generate_recovery_codes() -> Tuple[List[str], List[str]]:
    """Returns (plaintext codes shown once, hashes to store)."""
    alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    codes = ["".join(secrets.choice(alphabet) for _ in range(10)) for _ in range(RECOVERY_CODE_COUNT)]
    shown = [f"{c[:5]}-{c[5:]}" for c in codes]
    return shown, [_hash_recovery(c) for c in codes]


def recovery_hash(code: str) -> str:
    return _hash_recovery(code)
