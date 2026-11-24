import hmac
import hashlib
import uuid
from typing import Dict, Any, Optional
from datetime import datetime, timezone

import httpx

from app.core.config import settings


class PaymentConfigError(RuntimeError):
    """Gateway credentials are missing: payment operations must fail closed."""


def _safe_equal(a: str, b: str) -> bool:
    # bytes comparison: str-compare_digest raises on non-ASCII input
    return hmac.compare_digest(a.encode("utf-8"), b.encode("utf-8"))


class RazorpayAdapter:
    """
    Server-side adapter for Razorpay. Secrets stay on the backend; every verification fails closed
    when its secret is not configured.
    """

    def __init__(self, key_id: Optional[str] = None, key_secret: Optional[str] = None, webhook_secret: Optional[str] = None):
        self._key_id = key_id
        self._key_secret = key_secret
        self._webhook_secret = webhook_secret

    # read lazily so configuration changes (and tests) are honoured
    @property
    def key_id(self) -> Optional[str]:
        return self._key_id or settings.RAZORPAY_KEY_ID

    @property
    def key_secret(self) -> Optional[str]:
        return self._key_secret or settings.RAZORPAY_KEY_SECRET

    @property
    def webhook_secret(self) -> Optional[str]:
        return self._webhook_secret or settings.RAZORPAY_WEBHOOK_SECRET

    async def create_order(self, amount_cents: int, currency: str = "INR", receipt_id: str = "") -> Dict[str, Any]:
        """
        Creates a real order through the Razorpay Orders API. Only when RAZORPAY_MOCK_ORDERS is on
        (development/test, never production) a local stand-in order is returned instead.
        """
        if settings.RAZORPAY_MOCK_ORDERS and not settings.is_production:
            return {
                "id": f"order_{uuid.uuid4().hex[:14]}", "entity": "order", "amount": amount_cents,
                "currency": currency, "receipt": receipt_id, "status": "created",
                "created_at": int(datetime.now(timezone.utc).timestamp()),
            }
        if not (self.key_id and self.key_secret):
            raise PaymentConfigError("Razorpay credentials are not configured.")
        async with httpx.AsyncClient(timeout=15) as client:
            r = await client.post(
                "https://api.razorpay.com/v1/orders",
                auth=(self.key_id, self.key_secret),
                json={"amount": amount_cents, "currency": currency, "receipt": receipt_id[:40]},
            )
        if r.status_code != 200:
            raise PaymentConfigError(f"Razorpay order creation failed ({r.status_code}).")
        order = r.json()
        if order.get("amount") != amount_cents or not order.get("id"):
            raise PaymentConfigError("Razorpay returned an unexpected order.")
        return order

    def verify_payment_signature(self, order_id: str, payment_id: str, signature: str) -> bool:
        """HMAC-SHA256(order_id|payment_id, key_secret) == signature. False if no secret is configured."""
        secret = self.key_secret
        if not secret:
            return False
        generated = hmac.new(secret.encode("utf-8"), f"{order_id}|{payment_id}".encode("utf-8"), hashlib.sha256).hexdigest()
        return _safe_equal(generated, signature or "")

    def verify_webhook_signature(self, raw_body: bytes, webhook_signature: str) -> bool:
        """HMAC-SHA256 of the raw body with the webhook secret. Raises PaymentConfigError if none is set."""
        secret = self.webhook_secret
        if not secret:
            raise PaymentConfigError("Webhook secret is not configured.")
        expected = hmac.new(secret.encode("utf-8"), raw_body, hashlib.sha256).hexdigest()
        return _safe_equal(expected, webhook_signature or "")


razorpay_adapter = RazorpayAdapter()
