"""
Per-business payment gateways.

The platform holds NO payment-gateway credentials. Each business owner saves their own gateway keys; they are
encrypted at rest (envelope encryption, bound to business + provider + field) and used only for that business.
Each business also gets its own webhook address (unguessable token) and its own webhook signing secret, so a
webhook for one business can never settle another business's invoice.

Providers are pluggable: add a class with the same four methods and register it in `PROVIDERS`.
"""
import hashlib
import hmac
import secrets
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, Optional, Tuple

import httpx

from app.core import crypto
from app.core.config import settings


class PaymentConfigError(RuntimeError):
    """Gateway credentials are missing or unusable: payment operations must fail closed."""


def _safe_equal(a: str, b: str) -> bool:
    # bytes comparison: str-compare_digest raises on non-ASCII input
    return hmac.compare_digest(a.encode("utf-8"), b.encode("utf-8"))


class RazorpayAdapter:
    provider = "RAZORPAY"

    def __init__(self, key_id: str, key_secret: str, webhook_secret: str):
        self.key_id, self.key_secret, self.webhook_secret = key_id, key_secret, webhook_secret

    @staticmethod
    def mode_of(key_id: str) -> str:
        return "live" if key_id.startswith("rzp_live_") else "test"

    @staticmethod
    async def validate_credentials(key_id: str, key_secret: str) -> None:
        """Proves the keys work by asking Razorpay for one order. Skipped only in dev/test mock mode."""
        if settings.RAZORPAY_MOCK_ORDERS and not settings.is_production:
            return
        try:
            async with httpx.AsyncClient(timeout=15) as client:
                r = await client.get("https://api.razorpay.com/v1/orders", auth=(key_id, key_secret), params={"count": 1})
        except httpx.HTTPError:
            raise PaymentConfigError("Could not reach Razorpay to check these keys. Try again.")
        if r.status_code in (401, 403):
            raise PaymentConfigError("Razorpay rejected these keys. Check the Key ID and Key Secret.")
        if r.status_code != 200:
            raise PaymentConfigError(f"Razorpay returned an unexpected response ({r.status_code}).")

    async def create_order(self, amount_cents: int, currency: str = "INR", receipt_id: str = "") -> Dict[str, Any]:
        """Creates a real order through the business's own Razorpay account (mock only in dev/test mock mode)."""
        if settings.RAZORPAY_MOCK_ORDERS and not settings.is_production:
            return {
                "id": f"order_{uuid.uuid4().hex[:14]}", "entity": "order", "amount": amount_cents,
                "currency": currency, "receipt": receipt_id, "status": "created",
                "created_at": int(datetime.now(timezone.utc).timestamp()),
            }
        async with httpx.AsyncClient(timeout=15) as client:
            r = await client.post(
                "https://api.razorpay.com/v1/orders", auth=(self.key_id, self.key_secret),
                json={"amount": amount_cents, "currency": currency, "receipt": receipt_id[:40]},
            )
        if r.status_code != 200:
            raise PaymentConfigError(f"Razorpay order creation failed ({r.status_code}).")
        order = r.json()
        if order.get("amount") != amount_cents or not order.get("id"):
            raise PaymentConfigError("Razorpay returned an unexpected order.")
        return order

    def verify_payment_signature(self, order_id: str, payment_id: str, signature: str) -> bool:
        """HMAC-SHA256(order_id|payment_id, key_secret) == signature."""
        generated = hmac.new(self.key_secret.encode("utf-8"), f"{order_id}|{payment_id}".encode("utf-8"), hashlib.sha256).hexdigest()
        return _safe_equal(generated, signature or "")

    def verify_webhook_signature(self, raw_body: bytes, webhook_signature: str) -> bool:
        expected = hmac.new(self.webhook_secret.encode("utf-8"), raw_body, hashlib.sha256).hexdigest()
        return _safe_equal(expected, webhook_signature or "")


PROVIDERS = {"RAZORPAY": RazorpayAdapter}


def _aad(tenant_id: str, provider: str, field: str) -> str:
    return f"payment_gateways:{tenant_id}:{provider}:{field}"


def seal(tenant_id: str, provider: str, field: str, value: str) -> Dict[str, Any]:
    return crypto.encrypt(value, _aad(tenant_id, provider, field))


def _open(doc: Dict[str, Any], field: str) -> str:
    try:
        return crypto.decrypt_str(doc[field], _aad(doc["tenant_id"], doc["provider"], field))
    except crypto.CryptoError:
        raise PaymentConfigError("Stored gateway credentials could not be read. Re-enter them in payment settings.")


def adapter_from_doc(doc: Dict[str, Any]) -> RazorpayAdapter:
    cls = PROVIDERS.get(doc["provider"])
    if cls is None:
        raise PaymentConfigError("Unsupported payment provider.")
    return cls(doc["key_id"], _open(doc, "key_secret"), _open(doc, "webhook_secret"))


async def adapter_for_tenant(db, tenant_id: str) -> RazorpayAdapter:
    doc = await db.payment_gateways.find_one({"tenant_id": tenant_id, "is_active": True})
    if not doc:
        raise PaymentConfigError("This business has not set up online payments.")
    return adapter_from_doc(doc)


async def gateway_for_webhook(db, token: str) -> Optional[Tuple[str, RazorpayAdapter]]:
    doc = await db.payment_gateways.find_one({"webhook_token": token, "is_active": True})
    if not doc:
        return None
    return doc["tenant_id"], adapter_from_doc(doc)


def new_webhook_token() -> str:
    return secrets.token_urlsafe(24)


def new_webhook_secret() -> str:
    return secrets.token_urlsafe(32)
