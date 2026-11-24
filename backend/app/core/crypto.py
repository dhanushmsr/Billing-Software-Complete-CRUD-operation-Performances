"""
Application-level envelope encryption.

Each value is encrypted with a fresh random 256-bit data key (DEK) using AES-256-GCM; the DEK is
wrapped by a key-encryption key (KEK) from the keyring, also with AES-256-GCM. Every encryption
uses new random 96-bit nonces, so a nonce is never reused with the same key in practice (random
nonces under a per-record DEK; the KEK only ever wraps 32-byte DEKs).

Stored envelope (JSON-serialisable dict):
  {"v": 1, "kid": <KEK id>, "wdek": <wrapped DEK>, "wn": <wrap nonce>, "n": <data nonce>, "ct": <ciphertext+tag>}
all binary fields base64url. `aad` (e.g. "users:<user_id>:mfa_secret") binds a ciphertext to its
context so it cannot be moved to another record or field.

Rotation: add a new KEK id to DATA_KEYRING, set DATA_ACTIVE_KEY_ID, then call `rewrap()` on stored
envelopes (cheap: only the DEK is re-encrypted). Old KEK ids must stay in the keyring until every
record has been re-wrapped.
"""
import base64
import json
import os
from typing import Any, Dict, Optional

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from app.core.config import settings

ENVELOPE_VERSION = 1


class CryptoError(Exception):
    """Decryption failed: wrong key, tampered data, or wrong context."""


def _b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode("ascii")


def _unb64(s: str) -> bytes:
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


_EPHEMERAL_KEYRING: Optional[Dict[str, bytes]] = None


def _keyring() -> Dict[str, bytes]:
    global _EPHEMERAL_KEYRING
    raw = (settings.DATA_KEYRING or "").strip()
    if raw:
        try:
            ring = {kid: _unb64(v) for kid, v in json.loads(raw).items()}
        except Exception as exc:
            raise CryptoError("DATA_KEYRING is malformed") from exc
        if any(len(k) != 32 for k in ring.values()):
            raise CryptoError("every key in DATA_KEYRING must be 32 bytes")
        return ring
    if settings.is_production:
        raise CryptoError("DATA_KEYRING is required in production")
    # development/test: ephemeral keys, data does not survive a restart
    if _EPHEMERAL_KEYRING is None:
        _EPHEMERAL_KEYRING = {settings.DATA_ACTIVE_KEY_ID: os.urandom(32)}
    return _EPHEMERAL_KEYRING


def generate_kek() -> str:
    """A new base64url 32-byte key for the keyring."""
    return _b64(os.urandom(32))


def encrypt(plaintext: bytes | str, aad: str) -> Dict[str, Any]:
    data = plaintext.encode("utf-8") if isinstance(plaintext, str) else plaintext
    ring = _keyring()
    kid = settings.DATA_ACTIVE_KEY_ID
    if kid not in ring:
        raise CryptoError("active key id is not in the keyring")
    aad_b = aad.encode("utf-8")
    dek = os.urandom(32)
    nonce, wrap_nonce = os.urandom(12), os.urandom(12)
    ct = AESGCM(dek).encrypt(nonce, data, aad_b)
    wdek = AESGCM(ring[kid]).encrypt(wrap_nonce, dek, aad_b + b"|dek")
    return {"v": ENVELOPE_VERSION, "kid": kid, "wdek": _b64(wdek), "wn": _b64(wrap_nonce), "n": _b64(nonce), "ct": _b64(ct)}


def decrypt(envelope: Dict[str, Any], aad: str) -> bytes:
    try:
        if envelope.get("v") != ENVELOPE_VERSION:
            raise CryptoError("unsupported envelope version")
        ring = _keyring()
        kek = ring.get(envelope["kid"])
        if kek is None:
            raise CryptoError("unknown key id")
        aad_b = aad.encode("utf-8")
        dek = AESGCM(kek).decrypt(_unb64(envelope["wn"]), _unb64(envelope["wdek"]), aad_b + b"|dek")
        return AESGCM(dek).decrypt(_unb64(envelope["n"]), _unb64(envelope["ct"]), aad_b)
    except CryptoError:
        raise
    except (InvalidTag, KeyError, ValueError, TypeError) as exc:
        raise CryptoError("decryption failed") from exc


def decrypt_str(envelope: Dict[str, Any], aad: str) -> str:
    return decrypt(envelope, aad).decode("utf-8")


def rewrap(envelope: Dict[str, Any], aad: str) -> Dict[str, Any]:
    """Re-encrypts only the DEK under the active KEK (key rotation). Data ciphertext is unchanged."""
    ring = _keyring()
    aad_b = aad.encode("utf-8")
    dek = AESGCM(ring[envelope["kid"]]).decrypt(_unb64(envelope["wn"]), _unb64(envelope["wdek"]), aad_b + b"|dek")
    new_nonce = os.urandom(12)
    active = settings.DATA_ACTIVE_KEY_ID
    return {**envelope, "kid": active, "wn": _b64(new_nonce),
            "wdek": _b64(AESGCM(ring[active]).encrypt(new_nonce, dek, aad_b + b"|dek"))}
