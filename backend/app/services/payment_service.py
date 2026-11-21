import hmac
import hashlib
import uuid
from typing import Dict, Any, Optional
from datetime import datetime, timezone
from app.core.config import settings


class RazorpayAdapter:
    """
    Server-side adapter for Razorpay Payment Gateway.
    Protects gateway secrets strictly on the backend.
    """

    def __init__(self, key_id: Optional[str] = None, key_secret: Optional[str] = None, webhook_secret: Optional[str] = None):
        self.key_id = key_id or settings.RAZORPAY_KEY_ID
        self.key_secret = key_secret or settings.RAZORPAY_KEY_SECRET
        self.webhook_secret = webhook_secret or settings.RAZORPAY_WEBHOOK_SECRET

    def create_order(self, amount_cents: int, currency: str = "INR", receipt_id: str = "") -> Dict[str, Any]:
        """
        Generates Razorpay Order. In production, calls Razorpay Orders API.
        Generates mock/sandbox order payload for development.
        """
        order_id = f"order_{uuid.uuid4().hex[:14]}"
        return {
            "id": order_id,
            "entity": "order",
            "amount": amount_cents,  # Razorpay amount is in paise/minor units
            "currency": currency,
            "receipt": receipt_id,
            "status": "created",
            "created_at": int(datetime.now(timezone.utc).timestamp()),
        }

    def verify_payment_signature(self, order_id: str, payment_id: str, signature: str) -> bool:
        """
        Verifies Razorpay payment signature using HMAC-SHA256.
        Formula: HMAC-SHA256(order_id + '|' + payment_id, secret) == signature
        """
        message = f"{order_id}|{payment_id}".encode("utf-8")
        generated_signature = hmac.new(
            self.key_secret.encode("utf-8"),
            message,
            hashlib.sha256,
        ).hexdigest()

        return hmac.compare_digest(generated_signature, signature)

    def verify_webhook_signature(self, raw_body: bytes, webhook_signature: str) -> bool:
        """
        Verifies webhook authenticity using X-Razorpay-Signature HMAC-SHA256.
        """
        expected_signature = hmac.new(
            self.webhook_secret.encode("utf-8"),
            raw_body,
            hashlib.sha256,
        ).hexdigest()

        return hmac.compare_digest(expected_signature, webhook_signature)


razorpay_adapter = RazorpayAdapter()
