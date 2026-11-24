"""
Application-level encryption for personal data fields, built on the envelope encryption in core/crypto.py,
plus HMAC "blind indexes" so exact-match lookups (e.g. by phone number) still work without storing the value.

* Encrypted value: the envelope dict from `crypto.encrypt`, bound by AAD to "collection:record_id:field".
* Blind index: HMAC-SHA256 under a SEPARATE key (DATA_BLIND_INDEX_KEY). It supports exact match only,
  deliberately NOT prefix/partial search, and is not reversible without the key. Low-entropy values such as
  phone numbers could be brute-forced by someone holding BOTH the database and this key, which is why the key
  is independent from the encryption keys and must live in the secret manager.
* Legacy plaintext (strings stored before encryption existed) is read transparently and encrypted on next write
  or by `python -m app.cli encrypt-existing`.
"""
import base64
import hashlib
import hmac
import logging
import os
import re
from typing import Any, Dict, Optional

from app.core import crypto
from app.core.config import settings

logger = logging.getLogger("app.field_crypto")

_EPHEMERAL_BLIND: Optional[bytes] = None


def _blind_key() -> bytes:
    global _EPHEMERAL_BLIND
    raw = (settings.DATA_BLIND_INDEX_KEY or "").strip()
    if raw:
        key = base64.urlsafe_b64decode(raw + "=" * (-len(raw) % 4))
        if len(key) < 32:
            raise crypto.CryptoError("DATA_BLIND_INDEX_KEY must be at least 32 bytes")
        return key
    if settings.is_production:
        raise crypto.CryptoError("DATA_BLIND_INDEX_KEY is required in production")
    if _EPHEMERAL_BLIND is None:
        _EPHEMERAL_BLIND = os.urandom(32)
    return _EPHEMERAL_BLIND


def generate_blind_key() -> str:
    return base64.urlsafe_b64encode(os.urandom(32)).rstrip(b"=").decode()


def normalize(kind: str, value: str) -> str:
    v = (value or "").strip()
    if kind == "phone":
        return re.sub(r"\D", "", v)[-10:]  # national number: +91 98765 43210 and 98765 43210 are the same customer
    if kind == "email":
        return v.lower()
    return v.upper()


def blind_index(kind: str, value: Optional[str]) -> Optional[str]:
    norm = normalize(kind, value or "")
    if not norm:
        return None
    return hmac.new(_blind_key(), f"{kind}:{norm}".encode("utf-8"), hashlib.sha256).hexdigest()


def _aad(collection: str, record_id: str, field: str) -> str:
    return f"{collection}:{record_id}:{field}"


def enc(collection: str, record_id: str, field: str, value: Optional[str]) -> Any:
    """Encrypts a non-empty string; empty values stay empty strings (nothing to protect)."""
    if value is None or value == "":
        return ""
    return crypto.encrypt(str(value), _aad(collection, record_id, field))


def dec(collection: str, record_id: str, field: str, stored: Any) -> str:
    if stored in (None, ""):
        return ""
    if isinstance(stored, str):
        return stored  # legacy plaintext
    try:
        return crypto.decrypt_str(stored, _aad(collection, record_id, field))
    except crypto.CryptoError:
        logger.error("Could not decrypt %s.%s for %s", collection, field, record_id)
        return ""  # never fail a whole page because one field is unreadable


INVOICE_PII = (("customer_phone", "phone"), ("customer_address", None), ("customer_tax_id", "tax"))


def encrypt_invoice_pii(doc: Dict[str, Any]) -> Dict[str, Any]:
    """Returns doc with customer PII encrypted and a blind index for the phone number."""
    out = dict(doc)
    rid = out["invoice_id"]
    for field, _kind in INVOICE_PII:
        out[field] = enc("invoices", rid, field, doc.get(field))
    out["customer_phone_idx"] = blind_index("phone", doc.get("customer_phone"))
    return out


def decrypt_invoice_pii(doc: Dict[str, Any]) -> Dict[str, Any]:
    out = dict(doc)
    rid = out.get("invoice_id", "")
    for field, _kind in INVOICE_PII:
        out[field] = dec("invoices", rid, field, doc.get(field))
    return out


CUSTOMER_PII = ("phone", "email", "address", "tax_id")


def encrypt_customer(doc: Dict[str, Any]) -> Dict[str, Any]:
    out = dict(doc)
    rid = out["customer_id"]
    for f in CUSTOMER_PII:
        out[f] = enc("customers", rid, f, doc.get(f))
    out["phone_idx"] = blind_index("phone", doc.get("phone"))
    out["email_idx"] = blind_index("email", doc.get("email"))
    return out


def decrypt_customer(doc: Dict[str, Any]) -> Dict[str, Any]:
    out = dict(doc)
    rid = out.get("customer_id", "")
    for f in CUSTOMER_PII:
        out[f] = dec("customers", rid, f, doc.get(f))
    return out
