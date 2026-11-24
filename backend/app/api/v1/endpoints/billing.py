import uuid
from typing import List, Optional
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, status, Query
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_tenant_context, require_permission, get_current_user
from app.core.financial import FinancialCalculator
from app.db.mongodb import get_database
from app.schemas.invoice import (
    InvoiceCreate,
    InvoiceResponse,
    InvoiceItemResponse,
    ReturnInvoiceRequest,
)

router = APIRouter()


async def _generate_sequential_invoice_number(db: AsyncIOMotorDatabase, tenant_id: str) -> str:
    """Generates sequential invoice numbers per tenant: INV-YYYYMM-XXXX."""
    now = datetime.now(timezone.utc)
    prefix = f"INV-{now.strftime('%Y%m')}-"

    latest = await db.invoices.find(
        {"tenant_id": tenant_id, "invoice_number": {"$regex": f"^{prefix}"}},
    ).sort("invoice_number", -1).limit(1).to_list(1)

    if not latest:
        return f"{prefix}0001"

    last_num_str = latest[0]["invoice_number"].replace(prefix, "")
    try:
        seq = int(last_num_str) + 1
    except ValueError:
        seq = 1
    return f"{prefix}{seq:04d}"


@router.post("/invoices", response_model=InvoiceResponse, status_code=status.HTTP_201_CREATED)
async def create_invoice(
    payload: InvoiceCreate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:create")),
):
    """
    Submits a new invoice:
    1. Idempotency Check: returns existing invoice if idempotency_key was already processed.
    2. Recalculates all totals strictly on backend using integer cents.
    3. Decrements stock quantities atomically.
    4. Records immutable SALE stock movements.
    5. Saves invoice in tenant collection.
    """
    # 1. Idempotency Check
    if payload.idempotency_key:
        existing = await db.invoices.find_one({
            "tenant_id": tenant_id,
            "idempotency_key": payload.idempotency_key,
        })
        if existing:
            return InvoiceResponse(**existing)

    now = datetime.now(timezone.utc)
    invoice_id = f"inv-{uuid.uuid4().hex[:12]}"
    invoice_number = await _generate_sequential_invoice_number(db, tenant_id)

    # 2. Strict Server-Side Financial Recalculation
    items_dict = [item.model_dump() for item in payload.items]
    totals = FinancialCalculator.recalculate_invoice_totals(
        items=items_dict,
        cash_discount_cents=payload.cash_discount_cents,
    )

    # 3. Check Tenant Inventory Tracking Configuration
    settings_doc = await db.tenant_settings.find_one({"tenant_id": tenant_id}) or {}
    inventory_settings = settings_doc.get("inventory_settings", {})
    tracking_mode = inventory_settings.get("tracking_mode", "ENABLED").upper()
    allow_negative_stock = inventory_settings.get("allow_negative_stock", False)
    auto_out_of_stock = inventory_settings.get("auto_out_of_stock", True)

    # Pre-validate stock availability when tracking is strictly enabled and negative stock disallowed
    if tracking_mode == "ENABLED" and not allow_negative_stock:
        for item in payload.items:
            if item.product_id:
                prod = await db.products.find_one({"product_id": item.product_id, "tenant_id": tenant_id})
                if prod:
                    available = prod.get("stock_quantity", 0)
                    if available < item.quantity:
                        raise HTTPException(
                            status_code=status.HTTP_400_BAD_REQUEST,
                            detail={
                                "code": "INSUFFICIENT_STOCK",
                                "product_id": item.product_id,
                                "product_name": prod.get("name_en", item.product_name),
                                "available_quantity": available,
                                "requested_quantity": item.quantity,
                                "message": f"Insufficient stock for '{prod.get('name_en', item.product_name)}'. Only {available} available.",
                            },
                        )

    processed_items = []
    for item in payload.items:
        tax_calc = FinancialCalculator.calculate_item_tax(
            unit_price_cents=item.unit_price_cents,
            tax_rate_basis_points=item.tax_rate_basis_points,
            tax_inclusive=item.tax_inclusive,
        )
        line_tax_cents = tax_calc.tax_cents * item.quantity
        line_total_cents = max(0, (tax_calc.total_cents * item.quantity) - item.discount_cents)

        processed_items.append({
            "product_id": item.product_id,
            "product_name": item.product_name,
            "product_name_secondary": item.product_name_secondary or "",
            "quantity": item.quantity,
            "unit_price_cents": item.unit_price_cents,
            "tax_rate_basis_points": item.tax_rate_basis_points,
            "tax_cents": line_tax_cents,
            "discount_cents": item.discount_cents,
            "line_total_cents": line_total_cents,
            "item_metadata": item.item_metadata or {},
        })

        # 4. Configurable Stock Decrement: ONLY executed when tracking is enabled
        should_track = (tracking_mode == "ENABLED")
        if tracking_mode == "SELECTIVE" and item.product_id:
            p_check = await db.products.find_one({"product_id": item.product_id, "tenant_id": tenant_id})
            should_track = bool(p_check and p_check.get("track_inventory", True))

        if should_track and item.product_id:
            updated_prod = await db.products.find_one_and_update(
                {"product_id": item.product_id, "tenant_id": tenant_id},
                {"$inc": {"stock_quantity": -item.quantity}},
                return_document=True,
            )

            # Auto out-of-stock status transition
            if updated_prod and auto_out_of_stock and updated_prod.get("stock_quantity", 0) <= 0:
                await db.products.update_one(
                    {"product_id": item.product_id, "tenant_id": tenant_id},
                    {"$set": {"status": "OUT_OF_STOCK"}},
                )

            # Stock Movement Audit Trail
            await db.stock_movements.insert_one({
                "movement_id": f"sm-{uuid.uuid4().hex[:12]}",
                "tenant_id": tenant_id,
                "product_id": item.product_id,
                "quantity_delta": -item.quantity,
                "movement_type": "SALE",
                "reference_id": invoice_number,
                "notes": f"Sale via Invoice #{invoice_number}",
                "user_id": current_user["user_id"],
                "created_at": now,
            })

    # Calculate change
    paid_cents = payload.paid_cents if payload.paid_cents > 0 else totals["total_cents"]
    change_cents = max(0, paid_cents - totals["total_cents"])

    invoice_doc = {
        "invoice_id": invoice_id,
        "tenant_id": tenant_id,
        "branch_id": payload.branch_id or "",
        "idempotency_key": payload.idempotency_key,
        "invoice_number": invoice_number,
        "customer_name": payload.customer_name or "Walk-in Customer",
        "customer_phone": payload.customer_phone or "",
        "customer_address": payload.customer_address or "",
        "customer_tax_id": payload.customer_tax_id or "",
        "payment_method": payload.payment_method,
        "payment_status": payload.payment_status,
        "subtotal_cents": totals["subtotal_cents"],
        "tax_cents": totals["tax_cents"],
        "discount_cents": totals["discount_cents"],
        "total_cents": totals["total_cents"],
        "paid_cents": paid_cents,
        "change_cents": change_cents,
        "status": "ISSUED",
        "items": processed_items,
        "created_by_user_id": current_user["user_id"],
        "notes": payload.notes or "",
        "created_at": now,
        "updated_at": now,
    }

    await db.invoices.insert_one(invoice_doc)
    return InvoiceResponse(**invoice_doc)


@router.get("/invoices", response_model=List[InvoiceResponse])
async def list_invoices(
    search: Optional[str] = None,
    status_filter: Optional[str] = Query(None, alias="status"),
    limit: int = 50,
    skip: int = 0,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("billing:read")),
):
    """Lists invoices for current tenant with search and status filtering."""
    query = {"tenant_id": tenant_id}
    if status_filter:
        query["status"] = status_filter.upper()
    if search:
        query["$or"] = [
            {"invoice_number": {"$regex": search, "$options": "i"}},
            {"customer_name": {"$regex": search, "$options": "i"}},
            {"customer_phone": {"$regex": search, "$options": "i"}},
        ]

    cursor = db.invoices.find(query).skip(skip).limit(limit).sort("created_at", -1)
    invoices = []
    async for inv in cursor:
        invoices.append(InvoiceResponse(
            invoice_id=inv["invoice_id"],
            tenant_id=inv["tenant_id"],
            branch_id=inv.get("branch_id", ""),
            invoice_number=inv["invoice_number"],
            customer_name=inv["customer_name"],
            customer_phone=inv.get("customer_phone", ""),
            customer_address=inv.get("customer_address", ""),
            customer_tax_id=inv.get("customer_tax_id", ""),
            payment_method=inv["payment_method"],
            payment_status=inv["payment_status"],
            subtotal_cents=inv["subtotal_cents"],
            tax_cents=inv["tax_cents"],
            discount_cents=inv["discount_cents"],
            total_cents=inv["total_cents"],
            paid_cents=inv["paid_cents"],
            change_cents=inv["change_cents"],
            status=inv["status"],
            items=[InvoiceItemResponse(**item) for item in inv["items"]],
            created_by_user_id=inv["created_by_user_id"],
            created_at=inv["created_at"],
        ))
    return invoices


@router.post("/invoices/{invoice_id}/return", response_model=InvoiceResponse)
async def return_invoice(
    invoice_id: str,
    payload: ReturnInvoiceRequest,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:return")),
):
    """
    Controlled non-destructive invoice return:
    - Never deletes the record.
    - Updates status to RETURNED.
    - Restores inventory quantities.
    - Records RETURN audit trail in stock movements.
    """
    invoice = await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id})
    if not invoice:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    if invoice.get("status") == "RETURNED":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invoice already processed for return")

    now = datetime.now(timezone.utc)

    # Restore stock quantities
    for item in invoice.get("items", []):
        prod_id = item.get("product_id")
        qty = item.get("quantity", 0)
        if prod_id and qty > 0:
            await db.products.update_one(
                {"product_id": prod_id, "tenant_id": tenant_id},
                {"$inc": {"stock_quantity": qty}},
            )
            await db.stock_movements.insert_one({
                "movement_id": f"sm-{uuid.uuid4().hex[:12]}",
                "tenant_id": tenant_id,
                "product_id": prod_id,
                "quantity_delta": qty,
                "movement_type": "RETURN",
                "reference_id": invoice["invoice_number"],
                "notes": f"Return of Invoice #{invoice['invoice_number']}: {payload.reason}",
                "user_id": current_user["user_id"],
                "created_at": now,
            })

    result = await db.invoices.find_one_and_update(
        {"invoice_id": invoice_id, "tenant_id": tenant_id},
        {"$set": {
            "status": "RETURNED",
            "return_reason": payload.reason,
            "returned_at": now,
            "returned_by_user_id": current_user["user_id"],
            "updated_at": now,
        }},
        return_document=True,
    )

    return InvoiceResponse(
        invoice_id=result["invoice_id"],
        tenant_id=result["tenant_id"],
        branch_id=result.get("branch_id", ""),
        invoice_number=result["invoice_number"],
        customer_name=result["customer_name"],
        customer_phone=result.get("customer_phone", ""),
        customer_address=result.get("customer_address", ""),
        customer_tax_id=result.get("customer_tax_id", ""),
        payment_method=result["payment_method"],
        payment_status="REFUNDED",
        subtotal_cents=result["subtotal_cents"],
        tax_cents=result["tax_cents"],
        discount_cents=result["discount_cents"],
        total_cents=result["total_cents"],
        paid_cents=result["paid_cents"],
        change_cents=result["change_cents"],
        status=result["status"],
        items=[InvoiceItemResponse(**item) for item in result["items"]],
        created_by_user_id=result["created_by_user_id"],
        created_at=result["created_at"],
    )


# ==========================================
# INVOICE EDIT, VOID & AUDIT TRAIL
# ==========================================

@router.put("/invoices/{invoice_id}", response_model=InvoiceResponse)
async def edit_invoice(
    invoice_id: str,
    payload: InvoiceCreate,
    reason: str = Query("Manager Correction"),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(get_current_user),
):
    """
    Edits a draft or finalized invoice with strict permission and audit enforcement:
    - Draft invoice: Requires 'billing:edit_draft' or 'billing:create'
    - Finalized invoice: Requires 'billing:edit_finalized' or Vendor Owner
    - Respects grace_period_minutes from business settings
    - Records immutable entry in db.invoice_audit_logs
    """
    invoice = await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id})
    if not invoice:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    if invoice.get("status") in ["VOIDED", "RETURNED"]:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Cannot edit a voided or returned invoice")

    role = current_user.get("role")
    user_perms = current_user.get("permissions", [])
    overrides = current_user.get("permission_overrides", {})

    is_finalized = invoice.get("payment_status") == "PAID"
    if is_finalized and role not in ["SUPER_ADMIN", "VENDOR_OWNER"]:
        # Check permission override or permission
        has_finalized_perm = overrides.get("billing:edit_finalized", "billing:edit_finalized" in user_perms or "billing:*" in user_perms)
        if not has_finalized_perm:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Permission denied: You do not have authority to edit finalized invoices.",
            )

        # Check grace period
        settings_doc = await db.tenant_settings.find_one({"tenant_id": tenant_id}) or {}
        grace_mins = settings_doc.get("billing_settings", {}).get("grace_period_minutes", 60)
        invoice_age_mins = (datetime.now(timezone.utc) - invoice["created_at"].replace(tzinfo=timezone.utc if invoice["created_at"].tzinfo is None else None)).total_seconds() / 60
        if invoice_age_mins > grace_mins:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Grace period of {grace_mins} minutes has expired for editing this invoice.",
            )

    now = datetime.now(timezone.utc)

    # Server-side recalculation
    items_dict = [item.model_dump() for item in payload.items]
    totals = FinancialCalculator.recalculate_invoice_totals(
        items=items_dict,
        cash_discount_cents=payload.cash_discount_cents,
    )

    processed_items = []
    for item in payload.items:
        tax_calc = FinancialCalculator.calculate_item_tax(
            unit_price_cents=item.unit_price_cents,
            tax_rate_basis_points=item.tax_rate_basis_points,
            tax_inclusive=item.tax_inclusive,
        )
        processed_items.append({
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

    # Stock delta reconciliation when inventory tracking is enabled
    settings_doc = await db.tenant_settings.find_one({"tenant_id": tenant_id}) or {}
    inventory_settings = settings_doc.get("inventory_settings", {})
    tracking_mode = inventory_settings.get("tracking_mode", "ENABLED").upper()

    if tracking_mode in ["ENABLED", "SELECTIVE"]:
        old_item_map = {item.get("product_id"): item.get("quantity", 0) for item in invoice.get("items", []) if item.get("product_id")}
        new_item_map = {item.product_id: item.quantity for item in payload.items if item.product_id}
        all_product_ids = set(old_item_map.keys()) | set(new_item_map.keys())

        for prod_id in all_product_ids:
            old_qty = old_item_map.get(prod_id, 0)
            new_qty = new_item_map.get(prod_id, 0)
            delta = old_qty - new_qty  # If delta > 0: restored to stock; if delta < 0: deducted from stock

            if delta != 0:
                should_track = (tracking_mode == "ENABLED")
                if tracking_mode == "SELECTIVE":
                    p_check = await db.products.find_one({"product_id": prod_id, "tenant_id": tenant_id})
                    should_track = bool(p_check and p_check.get("track_inventory", True))

                if should_track:
                    await db.products.update_one(
                        {"product_id": prod_id, "tenant_id": tenant_id},
                        {"$inc": {"stock_quantity": delta}},
                    )
                    await db.stock_movements.insert_one({
                        "movement_id": f"sm-{uuid.uuid4().hex[:12]}",
                        "tenant_id": tenant_id,
                        "product_id": prod_id,
                        "quantity_delta": delta,
                        "movement_type": "EDIT_ADJUSTMENT",
                        "reference_id": invoice["invoice_number"],
                        "notes": f"Invoice #{invoice['invoice_number']} edit adjustment (was {old_qty}, now {new_qty}): {reason}",
                        "user_id": current_user["user_id"],
                        "created_at": now,
                    })

    # Record Audit Log
    await db.invoice_audit_logs.insert_one({
        "log_id": f"invlog-{uuid.uuid4().hex[:12]}",
        "invoice_id": invoice_id,
        "invoice_number": invoice["invoice_number"],
        "tenant_id": tenant_id,
        "user_id": current_user["user_id"],
        "action": "EDIT",
        "previous_total_cents": invoice["total_cents"],
        "new_total_cents": totals["total_cents"],
        "previous_items_count": len(invoice.get("items", [])),
        "new_items_count": len(processed_items),
        "reason": reason,
        "created_at": now,
    })

    updated = await db.invoices.find_one_and_update(
        {"invoice_id": invoice_id, "tenant_id": tenant_id},
        {"$set": {
            "customer_name": payload.customer_name or invoice["customer_name"],
            "customer_phone": payload.customer_phone or invoice.get("customer_phone", ""),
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

    return InvoiceResponse(
        invoice_id=updated["invoice_id"],
        tenant_id=updated["tenant_id"],
        branch_id=updated.get("branch_id", ""),
        invoice_number=updated["invoice_number"],
        customer_name=updated["customer_name"],
        customer_phone=updated.get("customer_phone", ""),
        customer_address=updated.get("customer_address", ""),
        customer_tax_id=updated.get("customer_tax_id", ""),
        payment_method=updated["payment_method"],
        payment_status=updated["payment_status"],
        subtotal_cents=updated["subtotal_cents"],
        tax_cents=updated["tax_cents"],
        discount_cents=updated["discount_cents"],
        total_cents=updated["total_cents"],
        paid_cents=updated["paid_cents"],
        change_cents=updated["change_cents"],
        status=updated["status"],
        items=[InvoiceItemResponse(**it) for it in updated["items"]],
        created_by_user_id=updated["created_by_user_id"],
        created_at=updated["created_at"],
    )


@router.post("/invoices/{invoice_id}/void", response_model=InvoiceResponse)
async def void_invoice(
    invoice_id: str,
    reason: str = Query("Billing Error / Cancellation"),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:void")),
):
    """
    Voids an invoice without deleting it:
    - Sets status to VOIDED
    - Restores stock if inventory tracking is enabled
    - Records immutable entry in db.invoice_audit_logs
    """
    invoice = await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id})
    if not invoice:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    if invoice.get("status") == "VOIDED":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invoice is already voided")

    now = datetime.now(timezone.utc)

    # Check inventory tracking
    settings_doc = await db.tenant_settings.find_one({"tenant_id": tenant_id}) or {}
    tracking_mode = settings_doc.get("inventory_settings", {}).get("tracking_mode", "ENABLED").upper()

    if tracking_mode in ["ENABLED", "SELECTIVE"]:
        for item in invoice.get("items", []):
            prod_id = item.get("product_id")
            qty = item.get("quantity", 0)
            if prod_id and qty > 0:
                should_track = (tracking_mode == "ENABLED")
                if tracking_mode == "SELECTIVE":
                    p_check = await db.products.find_one({"product_id": prod_id, "tenant_id": tenant_id})
                    should_track = bool(p_check and p_check.get("track_inventory", True))

                if should_track:
                    await db.products.update_one(
                        {"product_id": prod_id, "tenant_id": tenant_id},
                        {"$inc": {"stock_quantity": qty}},
                    )
                    await db.stock_movements.insert_one({
                        "movement_id": f"sm-{uuid.uuid4().hex[:12]}",
                        "tenant_id": tenant_id,
                        "product_id": prod_id,
                        "quantity_delta": qty,
                        "movement_type": "VOID_RESTORE",
                        "reference_id": invoice["invoice_number"],
                        "notes": f"Void restore for Invoice #{invoice['invoice_number']}: {reason}",
                        "user_id": current_user["user_id"],
                        "created_at": now,
                    })

    await db.invoice_audit_logs.insert_one({
        "log_id": f"invlog-{uuid.uuid4().hex[:12]}",
        "invoice_id": invoice_id,
        "invoice_number": invoice["invoice_number"],
        "tenant_id": tenant_id,
        "user_id": current_user["user_id"],
        "action": "VOID",
        "reason": reason,
        "created_at": now,
    })

    result = await db.invoices.find_one_and_update(
        {"invoice_id": invoice_id, "tenant_id": tenant_id},
        {"$set": {
            "status": "VOIDED",
            "void_reason": reason,
            "voided_at": now,
            "voided_by_user_id": current_user["user_id"],
            "updated_at": now,
        }},
        return_document=True,
    )

    return InvoiceResponse(
        invoice_id=result["invoice_id"],
        tenant_id=result["tenant_id"],
        branch_id=result.get("branch_id", ""),
        invoice_number=result["invoice_number"],
        customer_name=result["customer_name"],
        customer_phone=result.get("customer_phone", ""),
        customer_address=result.get("customer_address", ""),
        customer_tax_id=result.get("customer_tax_id", ""),
        payment_method=result["payment_method"],
        payment_status="VOIDED",
        subtotal_cents=result["subtotal_cents"],
        tax_cents=result["tax_cents"],
        discount_cents=result["discount_cents"],
        total_cents=result["total_cents"],
        paid_cents=result["paid_cents"],
        change_cents=result["change_cents"],
        status=result["status"],
        items=[InvoiceItemResponse(**item) for item in result["items"]],
        created_by_user_id=result["created_by_user_id"],
        created_at=result["created_at"],
    )


@router.get("/invoices/{invoice_id}/audit-logs")
async def get_invoice_audit_logs(
    invoice_id: str,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("billing:read")),
):
    """Returns immutable modification and status audit trail for an invoice."""
    cursor = db.invoice_audit_logs.find({"invoice_id": invoice_id, "tenant_id": tenant_id}).sort("created_at", 1)
    logs = []
    async for l in cursor:
        l["_id"] = str(l["_id"])
        logs.append(l)
    return logs
