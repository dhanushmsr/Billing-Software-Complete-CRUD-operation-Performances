import uuid
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, Header, Request, status
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_tenant_context, require_permission
from app.core.config import settings
from app.db.mongodb import get_database
from app.services.payment_service import razorpay_adapter
from app.schemas.payment import (
    RazorpayOrderCreate,
    RazorpayOrderResponse,
    RazorpayPaymentVerify,
    PaymentTransactionResponse,
)

router = APIRouter()


@router.post("/razorpay/create-order", response_model=RazorpayOrderResponse)
async def create_razorpay_order(
    payload: RazorpayOrderCreate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("billing:create")),
):
    """
    Creates Razorpay payment order for an invoice.
    Stores payment transaction in CREATED state.
    """
    invoice = await db.invoices.find_one({"invoice_id": payload.invoice_id, "tenant_id": tenant_id})
    if not invoice:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")

    order = razorpay_adapter.create_order(
        amount_cents=payload.amount_cents,
        currency=payload.currency,
        receipt_id=invoice["invoice_number"],
    )

    now = datetime.now(timezone.utc)
    payment_doc = {
        "payment_id": f"pay-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "invoice_id": payload.invoice_id,
        "gateway_order_id": order["id"],
        "gateway_payment_id": None,
        "amount_cents": payload.amount_cents,
        "currency": payload.currency,
        "provider": "RAZORPAY",
        "status": "CREATED",
        "created_at": now,
        "updated_at": now,
    }
    await db.payments.insert_one(payment_doc)

    return RazorpayOrderResponse(
        order_id=order["id"],
        invoice_id=payload.invoice_id,
        amount_cents=payload.amount_cents,
        currency=payload.currency,
        key_id=settings.RAZORPAY_KEY_ID,
    )


@router.post("/razorpay/verify")
async def verify_razorpay_payment(
    payload: RazorpayPaymentVerify,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    Cryptographically verifies Razorpay payment signature and protects against underpayment attacks.
    Only updates invoice status to PAID upon valid HMAC-SHA256 signature match and exact amount verification.
    """
    is_valid = razorpay_adapter.verify_payment_signature(
        order_id=payload.order_id,
        payment_id=payload.payment_id,
        signature=payload.signature,
    )
    if not is_valid:
        # Audit log verification failure
        await db.audit_logs.insert_one({
            "log_id": f"aud-{uuid.uuid4().hex[:12]}",
            "tenant_id": tenant_id,
            "action": "PAYMENT_HMAC_VERIFICATION_FAILED",
            "resource": "payments",
            "details": f"Invalid HMAC signature for order {payload.order_id}, payment {payload.payment_id}",
            "created_at": datetime.now(timezone.utc),
        })
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Payment verification failed: Invalid cryptographic HMAC signature",
        )

    now = datetime.now(timezone.utc)
    payment = await db.payments.find_one({"gateway_order_id": payload.order_id, "tenant_id": tenant_id})
    if not payment:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Payment record not found")

    invoice = await db.invoices.find_one({"invoice_id": payment["invoice_id"], "tenant_id": tenant_id})
    if not invoice:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Associated invoice not found")

    # Anti-Fraud Underpayment Check: Verify authorized payment amount matches full invoice total
    if payment["amount_cents"] < invoice["total_cents"]:
        await db.payments.update_one(
            {"payment_id": payment["payment_id"]},
            {"$set": {"status": "UNDERPAID_ALERT", "updated_at": now}},
        )
        await db.audit_logs.insert_one({
            "log_id": f"aud-{uuid.uuid4().hex[:12]}",
            "tenant_id": tenant_id,
            "action": "PAYMENT_UNDERPAID_BLOCKED",
            "resource": "payments",
            "details": f"Payment amount {payment['amount_cents']} is less than invoice total {invoice['total_cents']}",
            "created_at": now,
        })
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Payment verification rejected: Underpayment detected. Paid amount does not match invoice total.",
        )

    # Update payment transaction
    await db.payments.update_one(
        {"payment_id": payment["payment_id"]},
        {"$set": {
            "gateway_payment_id": payload.payment_id,
            "status": "CAPTURED",
            "updated_at": now,
        }},
    )

    # Update invoice status
    await db.invoices.update_one(
        {"invoice_id": payment["invoice_id"], "tenant_id": tenant_id},
        {"$set": {
            "payment_status": "PAID",
            "payment_method": "ONLINE_RAZORPAY",
            "paid_cents": invoice["total_cents"],
            "updated_at": now,
        }},
    )

    # Audit success
    await db.audit_logs.insert_one({
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "action": "PAYMENT_VERIFIED_CAPTURED",
        "resource": "payments",
        "details": f"Invoice {invoice['invoice_number']} verified and marked PAID via Razorpay HMAC validation.",
        "created_at": now,
    })

    return {
        "verified": True,
        "payment_id": payload.payment_id,
        "status": "CAPTURED",
    }


@router.post("/webhook/razorpay")
async def razorpay_webhook(
    request: Request,
    x_razorpay_signature: str = Header(..., alias="X-Razorpay-Signature"),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    Public webhook receiver with strict HMAC-SHA256 signature verification,
    replay attack deduplication, and underpayment validation.
    """
    body_bytes = await request.body()
    is_valid = razorpay_adapter.verify_webhook_signature(body_bytes, x_razorpay_signature)
    if not is_valid:
        await db.audit_logs.insert_one({
            "log_id": f"aud-{uuid.uuid4().hex[:12]}",
            "tenant_id": "system",
            "action": "WEBHOOK_HMAC_SIGNATURE_REJECTED",
            "resource": "payments",
            "details": "Untrusted webhook rejected: Signature mismatch.",
            "created_at": datetime.now(timezone.utc),
        })
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid webhook cryptographic HMAC signature",
        )

    import hashlib
    payload = await request.json()
    event_id = payload.get("id") or hashlib.sha256(body_bytes).hexdigest()

    # Replay Attack Prevention: check if event has already been processed
    existing_event = await db.webhook_events.find_one({"event_id": event_id})
    if existing_event:
        return {"status": "already_processed", "event_id": event_id, "message": "Duplicate webhook event ignored"}

    now = datetime.now(timezone.utc)
    # Record webhook receipt for idempotency
    await db.webhook_events.insert_one({
        "event_id": event_id,
        "event_type": payload.get("event"),
        "created_at": now,
    })

    event = payload.get("event")

    if event == "payment.captured":
        payment_entity = payload.get("payload", {}).get("payment", {}).get("entity", {})
        order_id = payment_entity.get("order_id")
        payment_id = payment_entity.get("id")
        amount_captured = payment_entity.get("amount", 0)

        if order_id:
            payment = await db.payments.find_one({"gateway_order_id": order_id})
            if payment:
                invoice = await db.invoices.find_one({"invoice_id": payment["invoice_id"]})
                if invoice:
                    # Validate captured amount matches invoice amount
                    if amount_captured >= invoice["total_cents"]:
                        await db.payments.update_one(
                            {"payment_id": payment["payment_id"]},
                            {"$set": {
                                "gateway_payment_id": payment_id,
                                "status": "CAPTURED",
                                "updated_at": now,
                            }},
                        )
                        await db.invoices.update_one(
                            {"invoice_id": payment["invoice_id"]},
                            {"$set": {
                                "payment_status": "PAID",
                                "payment_method": "ONLINE_RAZORPAY",
                                "paid_cents": invoice["total_cents"],
                                "updated_at": now,
                            }},
                        )

    return {"status": "ok", "event_id": event_id, "received_event": event}
