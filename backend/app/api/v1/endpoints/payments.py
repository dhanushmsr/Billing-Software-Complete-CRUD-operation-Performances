import hashlib
import json
import uuid
from app.services.audit import append as _audit_append
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional

from fastapi import APIRouter, Depends, HTTPException, Header, Request, status
from motor.motor_asyncio import AsyncIOMotorDatabase
from pymongo.errors import DuplicateKeyError

from app.api.deps import get_tenant_context, require_permission
from app.core.rate_limit import rate_limit
from app.db.mongodb import get_database
from app.services.authz import allowed_branch_ids
from app.services import ledger
from app.services.payment_service import razorpay_adapter, PaymentConfigError
from app.schemas.payment import (
    RazorpayOrderCreate,
    RazorpayOrderResponse,
    RazorpayPaymentVerify,
)

router = APIRouter()

PAYABLE_INVOICE = {"status": "ISSUED"}


async def _audit(db, tenant_id: Optional[str], action: str, details: str, outcome: str = "success") -> None:
    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}", "tenant_id": tenant_id, "action": action,
        "resource": "payments", "outcome": outcome, "details": details, "created_at": datetime.now(timezone.utc),
    })


def _balance(invoice: Dict[str, Any]) -> int:
    return max(0, int(invoice["total_cents"]) - int(invoice.get("paid_cents", 0)))


async def _settle(db, payment: Dict[str, Any], gateway_payment_id: str, now: datetime) -> str:
    """
    Applies a verified, fully-paid capture exactly once. Returns one of:
    CAPTURED | ALREADY | NEEDS_REVIEW | UNDERPAID.
    All writes are scoped to the payment's own tenant and invoice, and guarded by atomic conditions.
    """
    tenant_id = payment["tenant_id"]
    claim = await db.payments.find_one_and_update(
        {"payment_id": payment["payment_id"], "tenant_id": tenant_id, "status": {"$in": ["CREATED", "CAPTURING"]}},
        {"$set": {"status": "CAPTURING", "gateway_payment_id": gateway_payment_id, "updated_at": now}},
        return_document=True,
    )
    if claim is None:
        return "ALREADY" if payment.get("status") == "CAPTURED" else "NEEDS_REVIEW"

    invoice = await db.invoices.find_one({"invoice_id": payment["invoice_id"], "tenant_id": tenant_id})
    if not invoice or invoice.get("status") != "ISSUED":
        await db.payments.update_one({"payment_id": payment["payment_id"], "tenant_id": tenant_id}, {"$set": {"status": "NEEDS_REVIEW", "updated_at": now}})
        await _audit(db, tenant_id, "PAYMENT_FOR_INACTIVE_INVOICE", f"Payment {gateway_payment_id} received for an invoice that is no longer payable; refund review required.", "denied")
        return "NEEDS_REVIEW"
    if invoice.get("payment_status") == "PAID":
        await db.payments.update_one({"payment_id": payment["payment_id"], "tenant_id": tenant_id}, {"$set": {"status": "NEEDS_REVIEW", "updated_at": now}})
        await _audit(db, tenant_id, "PAYMENT_FOR_ALREADY_PAID_INVOICE", f"Payment {gateway_payment_id} received for an already-paid invoice; refund review required.", "denied")
        return "NEEDS_REVIEW"
    await ledger.ensure_ledger(db, tenant_id, invoice)
    net, _, _ = await ledger.totals(db, tenant_id, invoice["invoice_id"])
    required = int(invoice["total_cents"]) - net
    if payment["amount_cents"] < required:
        await db.payments.update_one({"payment_id": payment["payment_id"], "tenant_id": tenant_id}, {"$set": {"status": "UNDERPAID_ALERT", "updated_at": now}})
        await _audit(db, tenant_id, "PAYMENT_UNDERPAID_BLOCKED",
                     f"Payment amount {payment['amount_cents']} is less than the outstanding balance {required}", "denied")
        return "UNDERPAID"

    await ledger.add_entry(db, tenant_id=tenant_id, invoice=invoice, amount_cents=required, kind="PAYMENT", method="ONLINE_RAZORPAY",
                           user_id="gateway", reference=gateway_payment_id, idempotency_key=f"gw:{gateway_payment_id}")
    updated = await ledger.apply_to_invoice(db, tenant_id, invoice["invoice_id"], {"payment_method": "ONLINE_RAZORPAY"})
    if updated.get("payment_status") != "PAID":
        await db.payments.update_one({"payment_id": payment["payment_id"], "tenant_id": tenant_id}, {"$set": {"status": "NEEDS_REVIEW", "updated_at": now}})
        return "NEEDS_REVIEW"
    await db.payments.update_one({"payment_id": payment["payment_id"], "tenant_id": tenant_id}, {"$set": {"status": "CAPTURED", "updated_at": now}})
    await _audit(db, tenant_id, "PAYMENT_VERIFIED_CAPTURED", f"Invoice {invoice['invoice_number']} marked PAID after verified gateway capture.")
    return "CAPTURED"


@router.post("/razorpay/create-order", response_model=RazorpayOrderResponse, dependencies=[Depends(rate_limit("pay_order", 30, 60))])
async def create_razorpay_order(
    payload: RazorpayOrderCreate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:create")),
):
    """Creates a gateway order for an unpaid, issued invoice. The amount must equal the invoice balance."""
    invoice = await db.invoices.find_one({"invoice_id": payload.invoice_id, "tenant_id": tenant_id})
    allowed = allowed_branch_ids(current_user)
    if not invoice or (allowed is not None and invoice.get("branch_id", "") not in allowed):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    if invoice.get("status") != "ISSUED" or invoice.get("payment_status") == "PAID":
        raise HTTPException(status_code=400, detail="Invoice is not payable (already paid, voided or returned).")
    tenant = await db.tenants.find_one({"tenant_id": tenant_id}) or {}
    if payload.currency.upper() != str(tenant.get("currency_code", "INR")).upper():
        raise HTTPException(status_code=400, detail="Currency does not match the business currency.")
    if payload.amount_cents != _balance(invoice):
        raise HTTPException(status_code=400, detail="Amount must equal the invoice balance.")

    try:
        order = await razorpay_adapter.create_order(
            amount_cents=payload.amount_cents, currency=payload.currency.upper(), receipt_id=invoice["invoice_number"],
        )
    except PaymentConfigError:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="Online payments are not available right now.")

    now = datetime.now(timezone.utc)
    await db.payments.insert_one({
        "payment_id": f"pay-{uuid.uuid4().hex[:12]}", "tenant_id": tenant_id, "invoice_id": payload.invoice_id,
        "gateway_order_id": order["id"], "gateway_payment_id": None, "amount_cents": payload.amount_cents,
        "currency": payload.currency.upper(), "provider": "RAZORPAY", "status": "CREATED",
        "created_by_user_id": current_user["user_id"], "created_at": now, "updated_at": now,
    })
    return RazorpayOrderResponse(
        order_id=order["id"], invoice_id=payload.invoice_id, amount_cents=payload.amount_cents,
        currency=payload.currency.upper(), key_id=razorpay_adapter.key_id or "",
    )


@router.post("/razorpay/verify", dependencies=[Depends(rate_limit("pay_verify", 30, 60))])
async def verify_razorpay_payment(
    payload: RazorpayPaymentVerify,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:create")),
):
    """
    Marks an invoice PAID only after a valid gateway signature for an order that THIS tenant created.
    Idempotent: verifying the same payment again returns the existing result without changing anything.
    """
    if not razorpay_adapter.verify_payment_signature(payload.order_id, payload.payment_id, payload.signature):
        await _audit(db, tenant_id, "PAYMENT_HMAC_VERIFICATION_FAILED", f"Invalid signature for order {payload.order_id}", "denied")
        raise HTTPException(status_code=400, detail="Payment verification failed: Invalid cryptographic HMAC signature")

    payment = await db.payments.find_one({"gateway_order_id": payload.order_id, "tenant_id": tenant_id})
    if not payment:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Payment record not found")
    now = datetime.now(timezone.utc)
    result = await _settle(db, payment, payload.payment_id, now)
    if result == "UNDERPAID":
        raise HTTPException(status_code=400, detail="Payment verification rejected: Underpayment detected. Paid amount does not match invoice total.")
    if result == "NEEDS_REVIEW":
        raise HTTPException(status_code=409, detail="Payment could not be applied to this invoice and needs review.")
    return {"verified": True, "payment_id": payload.payment_id, "status": "CAPTURED"}


@router.post("/webhook/razorpay")
async def razorpay_webhook(
    request: Request,
    x_razorpay_signature: str = Header(..., alias="X-Razorpay-Signature"),
    x_razorpay_event_id: Optional[str] = Header(None, alias="X-Razorpay-Event-Id"),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    Public webhook. Order of checks: signature (fails closed with 503 if no secret) -> parse -> replay claim
    -> tenant resolved from OUR payment record (never from the payload) -> amount/currency/invoice-state checks
    -> exactly-once settlement. If processing fails the claim is released so the gateway's retry can succeed.
    """
    body = await request.body()
    try:
        valid = razorpay_adapter.verify_webhook_signature(body, x_razorpay_signature)
    except PaymentConfigError:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="Webhook receiver not configured")
    if not valid:
        await _audit(db, None, "WEBHOOK_HMAC_SIGNATURE_REJECTED", "Untrusted webhook rejected: signature mismatch.", "denied")
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid webhook cryptographic HMAC signature")

    try:
        payload = json.loads(body)
        if not isinstance(payload, dict):
            raise ValueError
    except ValueError:
        raise HTTPException(status_code=400, detail="Malformed webhook body")

    event_id = x_razorpay_event_id or payload.get("id") or hashlib.sha256(body).hexdigest()
    event = payload.get("event")
    now = datetime.now(timezone.utc)

    try:
        await db.webhook_events.insert_one({"event_id": event_id, "event_type": event, "status": "PROCESSING", "created_at": now})
    except DuplicateKeyError:
        prior = await db.webhook_events.find_one({"event_id": event_id}) or {}
        if prior.get("status") == "DONE":
            return {"status": "already_processed", "event_id": event_id, "message": "Duplicate webhook event ignored"}
        reclaimed = await db.webhook_events.find_one_and_update(
            {"event_id": event_id, "$or": [{"status": "FAILED"}, {"status": "PROCESSING", "created_at": {"$lt": now - timedelta(minutes=5)}}]},
            {"$set": {"status": "PROCESSING", "created_at": now}},
        )
        if reclaimed is None:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Event is being processed")

    try:
        entity = payload.get("payload", {}).get("payment", {}).get("entity", {}) or {}
        order_id, payment_id = entity.get("order_id"), entity.get("id")
        if event in ("payment.captured", "payment.failed") and order_id and payment_id:
            payment = await db.payments.find_one({"gateway_order_id": order_id})
            if payment is None:
                await _audit(db, None, "WEBHOOK_UNKNOWN_ORDER", f"Event {event_id} references an unknown order.", "denied")
            elif event == "payment.captured":
                if entity.get("currency") != payment.get("currency") or entity.get("amount") != payment["amount_cents"]:
                    await _audit(db, payment["tenant_id"], "WEBHOOK_AMOUNT_MISMATCH",
                                 f"Captured amount/currency does not match order {order_id}.", "denied")
                else:
                    await _settle(db, payment, payment_id, now)
            else:
                await db.payments.update_one(
                    {"payment_id": payment["payment_id"], "tenant_id": payment["tenant_id"], "status": "CREATED"},
                    {"$set": {"status": "FAILED", "updated_at": now}},
                )
        await db.webhook_events.update_one({"event_id": event_id}, {"$set": {"status": "DONE", "processed_at": datetime.now(timezone.utc)}})
    except Exception:
        await db.webhook_events.update_one({"event_id": event_id}, {"$set": {"status": "FAILED"}})
        raise

    return {"status": "ok", "event_id": event_id, "received_event": event}
