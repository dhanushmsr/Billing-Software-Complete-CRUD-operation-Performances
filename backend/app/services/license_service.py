"""
Offline license issuing using Ed25519 digital signatures.

The private signing key lives only on the server (LICENSE_SIGNING_PRIVATE_KEY). Clients embed
public verification keys only, so a copy of the client cannot be used to forge licenses.

Token format:  SBL2.<base64url(canonical JSON payload)>.<base64url(Ed25519 signature)>
The signature covers the exact payload bytes that are transmitted, so no canonicalization
ambiguity exists on the verifier. Payload JSON is still produced canonically (sorted keys,
compact separators) so issuing is deterministic.
"""
import base64
import json
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import (
    Ed25519PrivateKey,
    Ed25519PublicKey,
)

from app.core.config import settings

LICENSE_PREFIX = "SBL2"
LICENSE_SCHEMA_VERSION = 1


def _b64u(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _b64u_decode(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def normalize_machine_id(machine_fingerprint: str) -> str:
    return machine_fingerprint.replace("MCH-", "").replace("-", "").strip().upper()


class LicenseSigningError(RuntimeError):
    pass


def generate_keypair() -> Dict[str, str]:
    """Returns {'private_key', 'public_key'} (raw 32-byte values, base64url)."""
    priv = Ed25519PrivateKey.generate()
    return {
        "private_key": _b64u(priv.private_bytes(
            serialization.Encoding.Raw,
            serialization.PrivateFormat.Raw,
            serialization.NoEncryption(),
        )),
        "public_key": _b64u(priv.public_key().public_bytes(
            serialization.Encoding.Raw, serialization.PublicFormat.Raw
        )),
    }


def public_key_from_private(private_key_b64: str) -> str:
    priv = Ed25519PrivateKey.from_private_bytes(_b64u_decode(private_key_b64))
    return _b64u(priv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw))


class LicenseService:
    def __init__(self, private_key_b64: Optional[str] = None, key_id: Optional[str] = None):
        self._private_key_b64 = private_key_b64
        self._key_id = key_id

    def _load_private_key(self) -> Ed25519PrivateKey:
        raw = (self._private_key_b64 or settings.LICENSE_SIGNING_PRIVATE_KEY or "").strip()
        if not raw:
            raise LicenseSigningError("License signing key is not configured on the server.")
        try:
            return Ed25519PrivateKey.from_private_bytes(_b64u_decode(raw))
        except Exception as exc:
            raise LicenseSigningError("License signing key is malformed.") from exc

    @property
    def key_id(self) -> str:
        return self._key_id or settings.LICENSE_SIGNING_KEY_ID

    def issue_license(
        self,
        machine_fingerprint: str,
        license_type: str = "LIFETIME",
        owner_ref: str = "",
        features: Optional[List[str]] = None,
        expires_at: Optional[datetime] = None,
        max_devices: int = 1,
        license_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        """Signs a license for one machine. Returns {'token', 'payload'}."""
        now = datetime.now(timezone.utc)
        payload: Dict[str, Any] = {
            "v": LICENSE_SCHEMA_VERSION,
            "kid": self.key_id,
            "lid": license_id or f"lic-{uuid.uuid4().hex[:12]}",
            "typ": license_type,
            "edition": "standalone",
            "owner": owner_ref,
            "mch": normalize_machine_id(machine_fingerprint),
            "fpv": 1,  # machine fingerprint algorithm version
            "iat": int(now.timestamp()),
            # Lifetime licenses carry no expiry; time-limited ones carry a signed one.
            "exp": int(expires_at.timestamp()) if expires_at else None,
            "feat": sorted(features or ["billing.core", "inventory.core"]),
            "maxd": max_devices,
        }
        body = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
        signature = self._load_private_key().sign(body)
        token = f"{LICENSE_PREFIX}.{_b64u(body)}.{_b64u(signature)}"
        return {"token": token, "payload": payload}

    @staticmethod
    def verify_token(token: str, trusted_public_keys: Dict[str, str]) -> Optional[Dict[str, Any]]:
        """
        Verifies a token against {key_id: public_key_b64}. Returns the payload when the
        signature is valid, else None. (Machine binding / expiry checks are the caller's.)
        """
        try:
            prefix, body_b64, sig_b64 = token.strip().split(".")
            if prefix != LICENSE_PREFIX:
                return None
            body = _b64u_decode(body_b64)
            sig = _b64u_decode(sig_b64)
            payload = json.loads(body)
            pub_b64 = trusted_public_keys.get(payload.get("kid", ""))
            if not pub_b64:
                return None
            Ed25519PublicKey.from_public_bytes(_b64u_decode(pub_b64)).verify(sig, body)
            return payload
        except (InvalidSignature, ValueError, KeyError, TypeError):
            return None
        except Exception:
            return None


license_service = LicenseService()
