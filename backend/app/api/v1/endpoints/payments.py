import hashlib
import json
import uuid
from app.services.audit import append as _audit_append
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional

from fastapi import APIRouter, Depends, HTTPException, Header, Request, status
from motor.motor_asyncio import AsyncIOMotorDatabase
from pymongo.errors import DuplicateKeyError

from app.api.deps import get_tenant_context, require_permission, require_vendor_owner
from app.core.rate_limit import rate_limit
from app.db.mongodb import get_database
from app.services.authz import allowed_branch_ids
from app.services import ledger
from app.services import payment_service as ps
from app.services.payment_service import PaymentConfigError
from app.services.audit import append as _audit_append2
from pydantic import BaseModel, Field
from typing import Literal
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
        adapter = await ps.adapter_for_tenant(db, tenant_id)
        order = await adapter.create_order(
            amount_cents=payload.amount_cents, currency=payload.currency.upper(), receipt_id=invoice["invoice_number"],
        )
    except PaymentConfigError:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="Online payments are not set up for this business. Ask the owner to add payment gateway keys in payment settings.")

    now = datetime.now(timezone.utc)
    await db.payments.insert_one({
        "payment_id": f"pay-{uuid.uuid4().hex[:12]}", "tenant_id": tenant_id, "invoice_id": payload.invoice_id,
        "gateway_order_id": order["id"], "gateway_payment_id": None, "amount_cents": payload.amount_cents,
        "currency": payload.currency.upper(), "provider": "RAZORPAY", "status": "CREATED",
        "created_by_user_id": current_user["user_id"], "created_at": now, "updated_at": now,
    })
    return RazorpayOrderResponse(
        order_id=order["id"], invoice_id=payload.invoice_id, amount_cents=payload.amount_cents,
        currency=payload.currency.upper(), key_id=adapter.key_id,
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
    try:
        adapter = await ps.adapter_for_tenant(db, tenant_id)
    except PaymentConfigError:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="Online payments are not set up for this business.")
    if not adapter.verify_payment_signature(payload.order_id, payload.payment_id, payload.signature):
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


@router.post("/webhook/razorpay/{token}", dependencies=[Depends(rate_limit("pay_webhook", 600, 60))])
async def razorpay_webhook(
    token: str,
    request: Request,
    x_razorpay_signature: str = Header(..., alias="X-Razorpay-Signature"),
    x_razorpay_event_id: Optional[str] = Header(None, alias="X-Razorpay-Event-Id"),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    Per-business webhook (the token in the URL selects the business and its signing secret).
    Order of checks: token -> signature -> parse -> replay claim -> payment must belong to THAT business
    -> amount/currency/invoice-state checks -> exactly-once settlement. A processing failure releases the claim
    so the gateway's retry can succeed. An unknown token looks exactly like a missing route.
    """
    found = await ps.gateway_for_webhook(db, token) if 8 <= len(token) <= 80 else None
    if not found:
        raise HTTPException(status_code=404, detail="Not found")
    tenant_id_hook, adapter = found
    body = await request.body()
    if not adapter.verify_webhook_signature(body, x_razorpay_signature):
        await _audit(db, tenant_id_hook, "WEBHOOK_HMAC_SIGNATURE_REJECTED", "Untrusted webhook rejected: signature mismatch.", "denied")
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid webhook cryptographic HMAC signature")

    try:
        payload = json.loads(body)
        if not isinstance(payload, dict):
            raise ValueError
    except ValueError:
        raise HTTPException(status_code=400, detail="Malformed webhook body")

    event_id = f"{tenant_id_hook}:" + (x_razorpay_event_id or payload.get("id") or hashlib.sha256(body).hexdigest())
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
            payment = await db.payments.find_one({"gateway_order_id": order_id, "tenant_id": tenant_id_hook})
            if payment is None:
                await _audit(db, tenant_id_hook, "WEBHOOK_UNKNOWN_ORDER", f"Event {event_id[-12:]} references an unknown order.", "denied")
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


# ---------------- each business's own gateway settings ----------------

class GatewayConfig(BaseModel):
    provider: Literal["RAZORPAY"] = "RAZORPAY"
    key_id: str = Field(..., pattern=r"^rzp_(live|test)_[A-Za-z0-9]{6,40}$")
    key_secret: str = Field(..., min_length=8, max_length=100)
    webhook_secret: Optional[str] = Field(None, min_length=12, max_length=100,
                                          description="Leave empty to have one generated (shown once)")


def _gateway_view(doc: dict) -> dict:
    return {
        "configured": True, "provider": doc["provider"], "key_id": doc["key_id"],
        "mode": ps.RazorpayAdapter.mode_of(doc["key_id"]),
        "webhook_url_path": f"/api/v1/payments/webhook/razorpay/{doc['webhook_token']}",
        "updated_at": doc.get("updated_at"),
    }


@router.put("/gateway")
async def save_gateway(
    payload: GatewayConfig,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_vendor_owner),
):
    """
    Owner saves THEIR OWN gateway keys. The keys are checked with the provider, then stored encrypted; they can
    never be read back through the API. Returns the webhook address to register in the provider's dashboard and,
    if the secret was generated here, that secret (shown once).
    """
    if tenant_id == "platform":
        raise HTTPException(status_code=400, detail="Payment gateways belong to a business account.")
    try:
        await ps.RazorpayAdapter.validate_credentials(payload.key_id, payload.key_secret)
    except PaymentConfigError as e:
        raise HTTPException(status_code=400, detail=str(e))

    existing = await db.payment_gateways.find_one({"tenant_id": tenant_id, "provider": payload.provider})
    generated_secret = None
    webhook_secret = payload.webhook_secret
    if not webhook_secret:
        generated_secret = webhook_secret = ps.new_webhook_secret()
    now = datetime.now(timezone.utc)
    doc = {
        "tenant_id": tenant_id, "provider": payload.provider, "key_id": payload.key_id,
        "key_secret": ps.seal(tenant_id, payload.provider, "key_secret", payload.key_secret),
        "webhook_secret": ps.seal(tenant_id, payload.provider, "webhook_secret", webhook_secret),
        "webhook_token": existing["webhook_token"] if existing else ps.new_webhook_token(),
        "is_active": True, "updated_at": now, "updated_by": current_user["user_id"],
    }
    await db.payment_gateways.update_one({"tenant_id": tenant_id, "provider": payload.provider},
                                         {"$set": doc, "$setOnInsert": {"created_at": now}}, upsert=True)
    await _audit_append2(db, "audit_logs", {
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "PAYMENT_GATEWAY_SAVED", "resource": "payments",
        "outcome": "success", "details": f"{payload.provider} {ps.RazorpayAdapter.mode_of(payload.key_id)} keys saved", "created_at": now,
    })
    out = _gateway_view(doc)
    if generated_secret:
        out["webhook_secret_shown_once"] = generated_secret
    out["next_step"] = ("In your Razorpay dashboard (Settings > Webhooks) add this URL with your site's domain in front, "
                        "choose the payment.captured and payment.failed events, and use the webhook secret above.")
    return out


@router.get("/gateway")
async def get_gateway(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
):
    doc = await db.payment_gateways.find_one({"tenant_id": tenant_id, "is_active": True})
    return _gateway_view(doc) if doc else {"configured": False}


@router.delete("/gateway")
async def delete_gateway(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_vendor_owner),
):
    """Removes the stored keys and webhook address. Payments already recorded are untouched."""
    res = await db.payment_gateways.delete_many({"tenant_id": tenant_id})
    await _audit_append2(db, "audit_logs", {
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "PAYMENT_GATEWAY_REMOVED", "resource": "payments",
        "outcome": "success", "details": "Gateway keys removed", "created_at": datetime.now(timezone.utc),
    })
    return {"removed": res.deleted_count > 0}


@router.get("/methods")
async def payment_methods(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("billing:read")),
):
    """What this business accepts: its own chosen offline methods plus online payments when a gateway is set up."""
    s = await db.tenant_settings.find_one({"tenant_id": tenant_id}) or {}
    offline = s.get("billing_settings", {}).get("payment_methods") or ["CASH", "UPI", "CARD", "BANK_TRANSFER"]
    gw = await db.payment_gateways.find_one({"tenant_id": tenant_id, "is_active": True})
    return {"offline_methods": offline, "online_gateway": gw["provider"] if gw else None}
