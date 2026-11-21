import uuid
from typing import List, Optional
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, status, Query
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_tenant_context, require_permission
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

        # 3. Decrement Product Stock Atomically
        if item.product_id:
            await db.products.update_one(
                {"product_id": item.product_id, "tenant_id": tenant_id},
                {"$inc": {"stock_quantity": -item.quantity}},
            )

            # 4. Stock Movement Audit Trail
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
