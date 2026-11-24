import re
import uuid
from app.services.audit import append as _audit_append
from typing import Any, Dict, List, Optional
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, status, Query
from motor.motor_asyncio import AsyncIOMotorDatabase
from pymongo.errors import DuplicateKeyError

from app.api.deps import get_tenant_context, require_permission, get_current_user
from app.core.financial import FinancialCalculator
from app.db.mongodb import get_database
from app.schemas.invoice import (
    InvoiceCreate,
    InvoiceResponse,
    InvoiceItemResponse,
    ReturnInvoiceRequest,
    PaymentCreate,
    RefundCreate,
)
from app.services import inventory as inv
from app.services import ledger
from app.core import field_crypto as fc
from app.services.audit import append as audit_append
from app.services.authz import user_has_permission, allowed_branch_ids, branch_allowed

router = APIRouter()


def _to_response(doc: Dict[str, Any], payment_status: Optional[str] = None) -> InvoiceResponse:
    doc = fc.decrypt_invoice_pii(doc)
    return InvoiceResponse(
        customer_id=doc.get("customer_id"),
        balance_cents=max(0, int(doc["total_cents"]) - int(doc.get("paid_cents", 0))) if doc.get("status") == "ISSUED" else 0,
        refund_due_cents=int(doc.get("refund_due_cents", 0)),
        invoice_id=doc["invoice_id"],
        tenant_id=doc["tenant_id"],
        branch_id=doc.get("branch_id", ""),
        invoice_number=doc["invoice_number"],
        customer_name=doc["customer_name"],
        customer_phone=doc.get("customer_phone", ""),
        customer_address=doc.get("customer_address", ""),
        customer_tax_id=doc.get("customer_tax_id", ""),
        payment_method=doc["payment_method"],
        payment_status=payment_status or doc["payment_status"],
        subtotal_cents=doc["subtotal_cents"],
        tax_cents=doc["tax_cents"],
        discount_cents=doc["discount_cents"],
        total_cents=doc["total_cents"],
        paid_cents=doc["paid_cents"],
        change_cents=doc["change_cents"],
        status=doc["status"],
        items=[InvoiceItemResponse(**item) for item in doc["items"]],
        created_by_user_id=doc["created_by_user_id"],
        created_at=doc["created_at"],
    )


def _denied(code: str, message: str, **extra) -> HTTPException:
    return HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail={"code": code, "message": message, **extra})


async def _resolve_branch(db, tenant_id: str, user: dict, requested: Optional[str]) -> str:
    """The branch must exist in this tenant and be one the user may act in. Never trusted from the client as-is."""
    requested = (requested or "").strip()
    allowed = allowed_branch_ids(user)
    if not requested:
        if allowed is not None:
            if len(allowed) == 1:
                return allowed[0]
            raise HTTPException(status_code=400, detail={"code": "BRANCH_REQUIRED", "message": "Select a branch for this invoice."})
        return ""
    tenant = await db.tenants.find_one({"tenant_id": tenant_id}) or {}
    valid = {b.get("branch_id") for b in tenant.get("branches", [])}
    if requested not in valid:
        raise HTTPException(status_code=400, detail={"code": "INVALID_BRANCH", "message": "Unknown branch for this business."})
    if not branch_allowed(user, requested):
        raise _denied("BRANCH_FORBIDDEN", "You are not assigned to this branch.")
    return requested


def _require_invoice_branch(user: dict, invoice: Dict[str, Any]) -> None:
    allowed = allowed_branch_ids(user)
    if allowed is not None and invoice.get("branch_id", "") not in allowed:
        # Same response as a missing invoice: do not reveal that it exists in another branch.
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")


async def _build_lines(db, tenant_id: str, payload: InvoiceCreate, user: dict):
    """
    Resolves catalog products and enforces who may deviate from catalog prices/tax or give discounts.
    Returns (items_for_totals, processed_items, products_by_id).
    """
    ids = list({i.product_id for i in payload.items if i.product_id})
    products = {p["product_id"]: p async for p in db.products.find({"tenant_id": tenant_id, "product_id": {"$in": ids}})}
    can_override = user_has_permission(user, "billing:override_price")
    can_discount = user_has_permission(user, "billing:apply_discount")

    if payload.cash_discount_cents > 0 and not can_discount:
        raise _denied("DISCOUNT_NOT_ALLOWED", "You do not have permission to apply discounts.")

    processed: List[Dict[str, Any]] = []
    for item in payload.items:
        p = products.get(item.product_id)
        if item.discount_cents > 0 and not can_discount:
            raise _denied("DISCOUNT_NOT_ALLOWED", "You do not have permission to apply discounts.", product_id=item.product_id)
        # Catalog is authoritative for price and tax. Ad-hoc lines (no catalog product) count as overrides.
        if p is None or item.unit_price_cents != p.get("unit_price_cents") or item.tax_rate_basis_points != p.get("tax_rate_basis_points", 0):
            if not can_override:
                raise _denied(
                    "PRICE_OVERRIDE_NOT_ALLOWED",
                    "Price or tax differs from the catalog and you do not have permission to override it.",
                    product_id=item.product_id,
                )
        tax_calc = FinancialCalculator.calculate_item_tax(
            unit_price_cents=item.unit_price_cents,
            tax_rate_basis_points=item.tax_rate_basis_points,
            tax_inclusive=item.tax_inclusive,
        )
        processed.append({
            "product_id": item.product_id,
            "product_name": item.product_name,
            "product_name_secondary": item.product_name_secondary or "",
            "quantity": item.quantity,
            "unit_price_cents": item.unit_price_cents,
            "tax_rate_basis_points": item.tax_rate_basis_points,
            "tax_cents": tax_calc.tax_cents * item.quantity,
            "discount_cents": item.discount_cents,
            "line_total_cents": max(0, (tax_calc.total_cents * item.quantity) - item.discount_cents),
            "item_metadata": item.item_metadata or {},
        })
    items_dict = [item.model_dump() for item in payload.items]
    totals = FinancialCalculator.recalculate_invoice_totals(items=items_dict, cash_discount_cents=payload.cash_discount_cents)
    return totals, processed, products


@router.post("/invoices", response_model=InvoiceResponse, status_code=status.HTTP_201_CREATED)
async def create_invoice(
    payload: InvoiceCreate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:create")),
):
    """
    Order of operations (each step is atomic; failures roll back earlier steps):
      1. idempotency replay  2. server-side totals/price checks  3. atomic conditional stock reservation
      4. atomic invoice number  5. invoice insert (unique idempotency index)  6. immutable stock movements.
    """
    if payload.idempotency_key:
        existing = await db.invoices.find_one({"tenant_id": tenant_id, "idempotency_key": payload.idempotency_key})
        if existing:
            return _to_response(existing)

    branch_id = await _resolve_branch(db, tenant_id, current_user, payload.branch_id)
    cust = {"name": payload.customer_name or "Walk-in Customer", "phone": payload.customer_phone or "",
            "address": payload.customer_address or "", "tax_id": payload.customer_tax_id or ""}
    if payload.customer_id:
        saved = await db.customers.find_one({"customer_id": payload.customer_id, "tenant_id": tenant_id, "is_active": True})
        if not saved:
            raise HTTPException(status_code=404, detail="Customer not found")
        plain = fc.decrypt_customer(saved)
        cust = {"name": plain["name"], "phone": plain.get("phone", ""), "address": plain.get("address", ""), "tax_id": plain.get("tax_id", "")}
    totals, processed_items, products = await _build_lines(db, tenant_id, payload, current_user)
    cfg = await inv.tracking_config(db, tenant_id)

    # 3. Reserve stock atomically; if any line cannot be satisfied, return what was taken and refuse.
    reserved: List[tuple] = []
    for item in processed_items:
        p = products.get(item["product_id"])
        if not inv.is_tracked(cfg["mode"], p):
            continue
        if await inv.reserve_stock(db, tenant_id, item["product_id"], item["quantity"], cfg["allow_negative"]):
            reserved.append((item["product_id"], item["quantity"]))
            if cfg["auto_out_of_stock"]:
                await inv.mark_out_of_stock_if_empty(db, tenant_id, item["product_id"])
        else:
            for pid, qty in reserved:
                await inv.release_stock(db, tenant_id, pid, qty)
            fresh = await db.products.find_one({"product_id": item["product_id"], "tenant_id": tenant_id}) or {}
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INSUFFICIENT_STOCK",
                    "product_id": item["product_id"],
                    "product_name": fresh.get("name_en", item["product_name"]),
                    "available_quantity": fresh.get("stock_quantity", 0),
                    "requested_quantity": item["quantity"],
                    "message": f"Insufficient stock for '{fresh.get('name_en', item['product_name'])}'. Only {fresh.get('stock_quantity', 0)} available.",
                },
            )

    now = datetime.now(timezone.utc)
    total = totals["total_cents"]
    if payload.payment_status == "PAID":
        paid_cents = payload.paid_cents if payload.paid_cents > 0 else total
        if paid_cents < total:
            for pid, qty in reserved:
                await inv.release_stock(db, tenant_id, pid, qty)
            raise HTTPException(status_code=400, detail={"code": "UNDERPAID", "message": "A PAID invoice must be paid in full; use PENDING for partial payment."})
    else:
        paid_cents = payload.paid_cents  # a deposit may be stated on a PENDING invoice: that makes it PARTIAL
    applied_cents = min(paid_cents, total) if payload.payment_status != "FAILED" else 0
    final_status = ledger.derive_status(total, applied_cents, False, payload.payment_status) if payload.payment_status != "PAID" else "PAID"
    paid_cents = applied_cents if payload.payment_status != "PAID" else paid_cents
    change_cents = max(0, paid_cents - total)

    invoice_id = f"inv-{uuid.uuid4().hex[:12]}"
    try:
        invoice_number = await inv.next_invoice_number(db, tenant_id)
        invoice_doc = {
            "invoice_id": invoice_id,
            "tenant_id": tenant_id,
            "branch_id": branch_id,
            "invoice_number": invoice_number,
            "customer_id": payload.customer_id or None,
            "customer_name": cust["name"],
            "customer_phone": cust["phone"],
            "customer_address": cust["address"],
            "customer_tax_id": cust["tax_id"],
            "payment_method": payload.payment_method,
            "payment_status": final_status,
            "subtotal_cents": totals["subtotal_cents"],
            "tax_cents": totals["tax_cents"],
            "discount_cents": totals["discount_cents"],
            "total_cents": total,
            "paid_cents": min(paid_cents, total) if payload.payment_status == "PAID" else paid_cents,
            "change_cents": change_cents,
            "status": "ISSUED",
            "items": processed_items,
            "created_by_user_id": current_user["user_id"],
            "notes": payload.notes or "",
            "created_at": now,
            "updated_at": now,
        }
        if payload.idempotency_key:  # only stored when present so the unique index ignores keyless invoices
            invoice_doc["idempotency_key"] = payload.idempotency_key
        await db.invoices.insert_one(fc.encrypt_invoice_pii(invoice_doc))  # customer PII is encrypted at rest
    except DuplicateKeyError:
        # A concurrent request with the same idempotency key won: undo our stock reservation, return its invoice.
        for pid, qty in reserved:
            await inv.release_stock(db, tenant_id, pid, qty)
        existing = await db.invoices.find_one({"tenant_id": tenant_id, "idempotency_key": payload.idempotency_key})
        if existing:
            return _to_response(existing)
        raise
    except Exception:
        for pid, qty in reserved:
            await inv.release_stock(db, tenant_id, pid, qty)
        raise

    for pid, qty in reserved:
        await inv.record_movement(
            db, tenant_id=tenant_id, product_id=pid, delta=-qty, movement_type="SALE",
            reference=invoice_number, invoice_id=invoice_id, user_id=current_user["user_id"], branch_id=branch_id,
            notes=f"Sale via Invoice #{invoice_number}", idempotency_ref=f"{invoice_id}:{pid}:SALE:{qty}:{len(reserved)}",
        )
    if applied_cents > 0:  # the opening payment is the first ledger entry
        await ledger.add_entry(db, tenant_id=tenant_id, invoice=invoice_doc, amount_cents=applied_cents, kind="PAYMENT",
                               method=payload.payment_method, user_id=current_user["user_id"], reference="at billing",
                               idempotency_key=f"init:{invoice_id}")
    return _to_response(invoice_doc)


@router.get("/invoices", response_model=List[InvoiceResponse])
async def list_invoices(
    search: Optional[str] = Query(None, max_length=100),
    status_filter: Optional[str] = Query(None, alias="status"),
    limit: int = Query(50, ge=1, le=100),
    skip: int = Query(0, ge=0, le=100_000),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:read")),
):
    """Lists invoices for the current tenant (and only the user's branches, if restricted)."""
    query: Dict[str, Any] = {"tenant_id": tenant_id}
    allowed = allowed_branch_ids(current_user)
    if allowed is not None:
        query["branch_id"] = {"$in": allowed}
    if status_filter:
        query["status"] = status_filter.upper()
    if search:
        safe = re.escape(search)  # user text is data, never a regex
        terms = [
            {"invoice_number": {"$regex": safe, "$options": "i"}},
            {"customer_name": {"$regex": safe, "$options": "i"}},
        ]
        # Phone numbers are encrypted at rest: they are found by exact match on a keyed hash, not by substring.
        if len(re.sub(r"\D", "", search)) >= 6:
            idx = fc.blind_index("phone", search)
            if idx:
                terms.append({"customer_phone_idx": idx})
        query["$or"] = terms

    cursor = db.invoices.find(query).sort("created_at", -1).skip(skip).limit(limit)
    return [_to_response(doc) async for doc in cursor]


@router.get("/invoices/{invoice_id}", response_model=InvoiceResponse)
async def get_invoice(
    invoice_id: str,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:read")),
):
    """One invoice, scoped to the caller's tenant and branches (404 otherwise, never 403, to avoid confirming existence)."""
    invoice = await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id})
    if not invoice:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    _require_invoice_branch(current_user, invoice)
    return _to_response(invoice)


@router.post("/invoices/{invoice_id}/return", response_model=InvoiceResponse)
async def return_invoice(
    invoice_id: str,
    payload: ReturnInvoiceRequest,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:return")),
):
    """
    Non-destructive return. The invoice is claimed atomically (ISSUED -> RETURNED) so a duplicate or
    concurrent request cannot restore stock twice, and a voided/returned invoice cannot be returned.
    Stock restored = exactly the net amount previously deducted for this invoice.
    """
    existing = await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id})
    if not existing:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    _require_invoice_branch(current_user, existing)

    now = datetime.now(timezone.utc)
    invoice = await db.invoices.find_one_and_update(
        {"invoice_id": invoice_id, "tenant_id": tenant_id, "status": "ISSUED"},
        {"$set": {"status": "RETURNED", "return_reason": payload.reason, "returned_at": now,
                  "returned_by_user_id": current_user["user_id"], "updated_at": now}},
        return_document=True,
    )
    if invoice is None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invoice already returned or voided")

    await _reverse_stock(db, tenant_id, invoice, "RETURN", payload.reason, current_user)
    await ledger.ensure_ledger(db, tenant_id, invoice)
    invoice = await ledger.apply_to_invoice(db, tenant_id, invoice_id)
    await _audit_append(db, "invoice_audit_logs", {
        "log_id": f"invlog-{uuid.uuid4().hex[:12]}", "invoice_id": invoice_id, "invoice_number": invoice["invoice_number"],
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "RETURN", "reason": payload.reason, "created_at": now,
    })
    return _to_response(invoice, payment_status="REFUND_DUE" if invoice.get("refund_due_cents", 0) > 0 else "REFUNDED")


async def _reverse_stock(db, tenant_id: str, invoice: Dict[str, Any], kind: str, reason: str, user: dict) -> None:
    net = await inv.net_movements_for_invoice(db, tenant_id, invoice["invoice_number"])
    for pid, applied in net.items():
        restore = -applied  # applied is negative for net sales
        if restore <= 0:
            continue
        inserted = await inv.record_movement(
            db, tenant_id=tenant_id, product_id=pid, delta=restore, movement_type="RETURN" if kind == "RETURN" else "VOID_RESTORE",
            reference=invoice["invoice_number"], invoice_id=invoice["invoice_id"], user_id=user["user_id"],
            branch_id=invoice.get("branch_id", ""), notes=f"{kind.title()} of Invoice #{invoice['invoice_number']}: {reason}",
            idempotency_ref=f"{invoice['invoice_id']}:{pid}:{kind}",
        )
        if inserted:  # a retry after a partial failure never restores the same product twice
            await inv.release_stock(db, tenant_id, pid, restore)


# ==========================================
# INVOICE EDIT, VOID & AUDIT TRAIL
# ==========================================

@router.put("/invoices/{invoice_id}", response_model=InvoiceResponse)
async def edit_invoice(
    invoice_id: str,
    payload: InvoiceCreate,
    reason: str = Query("Manager Correction", max_length=300),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(get_current_user),
):
    """
    Edits an issued invoice with permission, grace-period, branch and audit enforcement:
    - unpaid invoice: billing:edit_draft or billing:create
    - paid (finalized) invoice: billing:edit_finalized (owners always) and within the grace period
    - optimistic concurrency: a concurrent change makes this edit fail with 409 instead of overwriting it
    """
    invoice = await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id})
    if not invoice:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    _require_invoice_branch(current_user, invoice)
    if invoice.get("status") != "ISSUED":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Cannot edit a voided or returned invoice")

    is_finalized = invoice.get("payment_status") == "PAID"
    if is_finalized:
        if not user_has_permission(current_user, "billing:edit_finalized"):
            raise _denied("EDIT_FINALIZED_FORBIDDEN", "You do not have authority to edit finalized invoices.")
        if current_user.get("role") not in ("SUPER_ADMIN", "VENDOR_OWNER"):
            settings_doc = await db.tenant_settings.find_one({"tenant_id": tenant_id}) or {}
            grace_mins = settings_doc.get("billing_settings", {}).get("grace_period_minutes", 60)
            created = invoice["created_at"]
            created = created if created.tzinfo else created.replace(tzinfo=timezone.utc)
            if (datetime.now(timezone.utc) - created).total_seconds() / 60 > grace_mins:
                raise HTTPException(status_code=400, detail=f"Grace period of {grace_mins} minutes has expired for editing this invoice.")
    elif not (user_has_permission(current_user, "billing:edit_draft") or user_has_permission(current_user, "billing:create")):
        raise _denied("EDIT_FORBIDDEN", "You do not have permission to edit invoices.")

    now = datetime.now(timezone.utc)
    totals, processed_items, products = await _build_lines(db, tenant_id, payload, current_user)
    cfg = await inv.tracking_config(db, tenant_id)

    old = {}
    for it in invoice.get("items", []):
        if it.get("product_id"):
            old[it["product_id"]] = old.get(it["product_id"], 0) + it.get("quantity", 0)
    new = {}
    for it in processed_items:
        if it.get("product_id"):
            new[it["product_id"]] = new.get(it["product_id"], 0) + it["quantity"]
    extra = [pid for pid in new if pid not in products]
    if extra:  # products only in the old invoice still need resolving for tracking decisions
        pass
    old_only = [pid for pid in old if pid not in products]
    if old_only:
        async for p in db.products.find({"tenant_id": tenant_id, "product_id": {"$in": old_only}}):
            products[p["product_id"]] = p

    applied: List[tuple] = []  # (product_id, delta) already applied, for compensation
    try:
        for pid in set(old) | set(new):
            if not inv.is_tracked(cfg["mode"], products.get(pid)):
                continue
            delta = old.get(pid, 0) - new.get(pid, 0)  # >0 returns stock, <0 takes more
            if delta == 0:
                continue
            if delta < 0:
                if not await inv.reserve_stock(db, tenant_id, pid, -delta, cfg["allow_negative"]):
                    raise HTTPException(status_code=400, detail={"code": "INSUFFICIENT_STOCK", "product_id": pid,
                                                                 "message": "Not enough stock for the increased quantity."})
            else:
                await inv.release_stock(db, tenant_id, pid, delta)
            applied.append((pid, delta))

        updated = await db.invoices.find_one_and_update(
            {"invoice_id": invoice_id, "tenant_id": tenant_id, "status": "ISSUED", "updated_at": invoice["updated_at"]},
            {"$set": {
                "customer_name": payload.customer_name or invoice["customer_name"],
                "customer_phone": fc.enc("invoices", invoice_id, "customer_phone",
                                         payload.customer_phone or fc.dec("invoices", invoice_id, "customer_phone", invoice.get("customer_phone"))),
                "customer_phone_idx": fc.blind_index("phone", payload.customer_phone) if payload.customer_phone else invoice.get("customer_phone_idx"),
                "payment_method": payload.payment_method,
                "subtotal_cents": totals["subtotal_cents"],
                "tax_cents": totals["tax_cents"],
                "discount_cents": totals["discount_cents"],
                "total_cents": totals["total_cents"],
                "items": processed_items,
                "notes": payload.notes or invoice.get("notes", ""),
                "updated_at": now,
                "last_edited_by_user_id": current_user["user_id"],
            }},
            return_document=True,
        )
        if updated is None:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Invoice was changed by someone else. Reload and retry.")
        await ledger.ensure_ledger(db, tenant_id, updated)
        updated = await ledger.apply_to_invoice(db, tenant_id, invoice_id)  # status follows the new total
    except Exception:
        for pid, delta in applied:  # undo stock changes made for this failed edit
            if delta < 0:
                await inv.release_stock(db, tenant_id, pid, -delta)
            else:
                await inv.reserve_stock(db, tenant_id, pid, delta, True)
        raise

    for pid, delta in applied:
        await inv.record_movement(
            db, tenant_id=tenant_id, product_id=pid, delta=delta, movement_type="EDIT_ADJUSTMENT",
            reference=invoice["invoice_number"], invoice_id=invoice_id, user_id=current_user["user_id"],
            branch_id=invoice.get("branch_id", ""), notes=f"Invoice #{invoice['invoice_number']} edit adjustment: {reason}",
            idempotency_ref=f"{invoice_id}:{pid}:EDIT:{int(now.timestamp() * 1000)}",
        )
    await _audit_append(db, "invoice_audit_logs", {
        "log_id": f"invlog-{uuid.uuid4().hex[:12]}", "invoice_id": invoice_id, "invoice_number": invoice["invoice_number"],
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "EDIT",
        "previous_total_cents": invoice["total_cents"], "new_total_cents": totals["total_cents"],
        "previous_items_count": len(invoice.get("items", [])), "new_items_count": len(processed_items),
        "reason": reason, "created_at": now,
    })
    return _to_response(updated)


@router.post("/invoices/{invoice_id}/void", response_model=InvoiceResponse)
async def void_invoice(
    invoice_id: str,
    reason: str = Query("Billing Error / Cancellation", max_length=300),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:void")),
):
    """Voids an issued invoice (never deletes). Atomic claim: only an ISSUED invoice can be voided, once."""
    existing = await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id})
    if not existing:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    _require_invoice_branch(current_user, existing)

    now = datetime.now(timezone.utc)
    invoice = await db.invoices.find_one_and_update(
        {"invoice_id": invoice_id, "tenant_id": tenant_id, "status": "ISSUED"},
        {"$set": {"status": "VOIDED", "void_reason": reason, "voided_at": now,
                  "voided_by_user_id": current_user["user_id"], "updated_at": now}},
        return_document=True,
    )
    if invoice is None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invoice is already voided or returned")

    await _reverse_stock(db, tenant_id, invoice, "VOID", reason, current_user)
    await ledger.ensure_ledger(db, tenant_id, invoice)
    invoice = await ledger.apply_to_invoice(db, tenant_id, invoice_id)
    await _audit_append(db, "invoice_audit_logs", {
        "log_id": f"invlog-{uuid.uuid4().hex[:12]}", "invoice_id": invoice_id, "invoice_number": invoice["invoice_number"],
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "VOID", "reason": reason, "created_at": now,
    })
    return _to_response(invoice, payment_status="VOIDED" if invoice.get("refund_due_cents", 0) == 0 else "REFUND_DUE")


async def _payable_invoice(db, tenant_id: str, invoice_id: str, user: dict, require_issued: bool) -> Dict[str, Any]:
    invoice = await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id})
    if not invoice:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    _require_invoice_branch(user, invoice)
    if require_issued and invoice.get("status") != "ISSUED":
        raise HTTPException(status_code=400, detail="Payments can only be taken on an issued invoice")
    return invoice


@router.get("/invoices/{invoice_id}/payments")
async def list_invoice_payments(
    invoice_id: str,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:read")),
):
    """The append-only payment/refund ledger of one invoice."""
    invoice = await _payable_invoice(db, tenant_id, invoice_id, current_user, False)
    await ledger.ensure_ledger(db, tenant_id, invoice)
    rows = []
    async for e in db.invoice_payments.find({"tenant_id": tenant_id, "invoice_id": invoice_id}).sort("created_at", 1):
        e.pop("_id", None)
        rows.append(e)
    net, paid, refunded = await ledger.totals(db, tenant_id, invoice_id)
    return {"entries": rows, "net_paid_cents": net, "total_paid_cents": paid, "total_refunded_cents": refunded,
            "balance_cents": max(0, int(invoice["total_cents"]) - net) if invoice.get("status") == "ISSUED" else 0}


@router.post("/invoices/{invoice_id}/payments", response_model=InvoiceResponse, status_code=status.HTTP_201_CREATED)
async def record_payment(
    invoice_id: str,
    payload: PaymentCreate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:create")),
):
    """
    Records a (partial) payment. The amount can never exceed the outstanding balance, a retried request with the
    same idempotency_key is a no-op, and the invoice's paid amount/status are re-derived from the ledger.
    """
    invoice = await _payable_invoice(db, tenant_id, invoice_id, current_user, True)
    await ledger.ensure_ledger(db, tenant_id, invoice)
    net, _, _ = await ledger.totals(db, tenant_id, invoice_id)
    if payload.amount_cents > int(invoice["total_cents"]) - net:
        raise HTTPException(status_code=400, detail={"code": "OVERPAYMENT", "message": "Amount exceeds the outstanding balance.",
                                                     "balance_cents": int(invoice["total_cents"]) - net})
    key = f"pay:{payload.idempotency_key}" if payload.idempotency_key else None
    entry = await ledger.add_entry(db, tenant_id=tenant_id, invoice=invoice, amount_cents=payload.amount_cents, kind="PAYMENT",
                                   method=payload.method, user_id=current_user["user_id"], reference=payload.reference or "", idempotency_key=key)
    if entry is None:  # replay of the same request
        return _to_response(await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id}))
    net_after, _, _ = await ledger.totals(db, tenant_id, invoice_id)
    if net_after > int(invoice["total_cents"]):  # lost a race with another payment: undo ours
        await ledger.remove_entry(db, tenant_id, entry["entry_id"])
        raise HTTPException(status_code=409, detail="Another payment was recorded at the same time. Reload and retry.")
    updated = await ledger.apply_to_invoice(db, tenant_id, invoice_id)
    await audit_append(db, "invoice_audit_logs", {
        "log_id": f"invlog-{uuid.uuid4().hex[:12]}", "invoice_id": invoice_id, "invoice_number": invoice["invoice_number"],
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "PAYMENT", "reason": payload.method,
        "new_total_cents": payload.amount_cents, "created_at": datetime.now(timezone.utc),
    })
    return _to_response(updated)


@router.post("/invoices/{invoice_id}/refunds", response_model=InvoiceResponse, status_code=status.HTTP_201_CREATED)
async def record_refund(
    invoice_id: str,
    payload: RefundCreate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:return")),
):
    """Refunds money actually received. Never more than the net paid amount; allowed on issued, returned and voided invoices."""
    invoice = await _payable_invoice(db, tenant_id, invoice_id, current_user, False)
    await ledger.ensure_ledger(db, tenant_id, invoice)
    net, _, _ = await ledger.totals(db, tenant_id, invoice_id)
    if payload.amount_cents > net:
        raise HTTPException(status_code=400, detail={"code": "REFUND_EXCEEDS_PAID", "message": "Refund exceeds the amount paid.", "refundable_cents": max(0, net)})
    key = f"refund:{payload.idempotency_key}" if payload.idempotency_key else None
    entry = await ledger.add_entry(db, tenant_id=tenant_id, invoice=invoice, amount_cents=payload.amount_cents, kind="REFUND",
                                   method=payload.method, user_id=current_user["user_id"], reason=payload.reason, idempotency_key=key)
    if entry is None:
        return _to_response(await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id}))
    net_after, _, _ = await ledger.totals(db, tenant_id, invoice_id)
    if net_after < 0:  # concurrent refunds together exceeded what was paid
        await ledger.remove_entry(db, tenant_id, entry["entry_id"])
        raise HTTPException(status_code=409, detail="Another refund was recorded at the same time. Reload and retry.")
    updated = await ledger.apply_to_invoice(db, tenant_id, invoice_id)
    await audit_append(db, "invoice_audit_logs", {
        "log_id": f"invlog-{uuid.uuid4().hex[:12]}", "invoice_id": invoice_id, "invoice_number": invoice["invoice_number"],
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "REFUND", "reason": payload.reason,
        "new_total_cents": payload.amount_cents, "created_at": datetime.now(timezone.utc),
    })
    return _to_response(updated)


@router.get("/invoices/{invoice_id}/audit-logs")
async def get_invoice_audit_logs(
    invoice_id: str,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:read")),
):
    """Modification and status audit trail for an invoice (tenant- and branch-scoped)."""
    invoice = await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id})
    if not invoice:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    _require_invoice_branch(current_user, invoice)
    logs = []
    async for l in db.invoice_audit_logs.find({"invoice_id": invoice_id, "tenant_id": tenant_id}).sort("created_at", 1):
        l["_id"] = str(l["_id"])
        logs.append(l)
    return logs
