from typing import Optional, List, Dict, Any
from datetime import datetime
import uuid
from fastapi import APIRouter, Depends, HTTPException, status, UploadFile, File, Query
from fastapi.responses import Response
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import (
    get_current_user,
    get_database,
    get_tenant_context,
    require_permission,
    require_feature,
)
from app.services.excel_service import (
    generate_product_template,
    parse_and_validate_products_excel,
    export_products_to_excel,
    export_invoices_to_excel,
)

router = APIRouter()


@router.get(
    "/products/template",
    summary="Download product import Excel template",
    dependencies=[Depends(require_feature("excel_import"))],
)
async def download_product_template(
    current_user: Dict[str, Any] = Depends(get_current_user),
):
    excel_bytes = generate_product_template()
    return Response(
        content=excel_bytes,
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": 'attachment; filename="products_import_template.xlsx"'},
    )


@router.post(
    "/products/import",
    summary="Import products from Excel (.xlsx) with duplicate resolution and audit",
    dependencies=[
        Depends(require_feature("excel_import")),
        Depends(require_permission("catalog:create")),
    ],
)
async def import_products_from_excel(
    file: UploadFile = File(...),
    duplicate_strategy: str = Query("skip", pattern="^(skip|update|reject)$"),
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    # Verify file name extension
    filename = file.filename or ""
    if not filename.lower().endswith(".xlsx"):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Strict format policy: Only Microsoft Excel .xlsx files are supported for import.",
        )

    content = await file.read()
    if len(content) > 10 * 1024 * 1024:  # 10MB limit
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="File size exceeds maximum allowed upload limit of 10MB.",
        )

    try:
        valid_rows, validation_errors = parse_and_validate_products_excel(content)
    except ValueError as e:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(e))

    if not valid_rows and validation_errors:
        return {
            "success": False,
            "total_rows": len(validation_errors),
            "imported_count": 0,
            "updated_count": 0,
            "skipped_count": 0,
            "errors": validation_errors,
        }

    # Query existing products for this tenant
    existing_products_cursor = db.products.find({"tenant_id": tenant_id})
    existing_by_sku: Dict[str, Dict[str, Any]] = {}
    async for p in existing_products_cursor:
        existing_by_sku[p.get("sku", "")] = p

    # If duplicate_strategy is reject, check if any SKU collision exists
    if duplicate_strategy == "reject":
        collision_errors = []
        for row in valid_rows:
            sku = row["sku"]
            if sku in existing_by_sku:
                collision_errors.append({
                    "row": row["row_number"],
                    "field": "sku",
                    "error": f"SKU '{sku}' already exists in catalog. Batch rejected under 'reject' duplicate policy.",
                })
        if collision_errors:
            return {
                "success": False,
                "total_rows": len(valid_rows),
                "imported_count": 0,
                "updated_count": 0,
                "skipped_count": 0,
                "errors": collision_errors + validation_errors,
            }

    # Check tenant max_products plan quota
    tenant_doc = await db.tenants.find_one({"tenant_id": tenant_id}) or {}
    plan_id = tenant_doc.get("subscription_plan_id", "basic")
    plan = await db.plans.find_one({"plan_id": plan_id}) or {}
    max_products = plan.get("max_products", 500)
    current_product_count = await db.products.count_documents({"tenant_id": tenant_id})

    # Read tenant inventory settings to know if stock tracking is active
    tenant_settings = await db.tenant_settings.find_one({"tenant_id": tenant_id}) or {}
    inv_settings = tenant_settings.get("inventory_settings", {})
    tracking_enabled = inv_settings.get("tracking_mode", "ENABLED") == "ENABLED"

    now = datetime.utcnow()
    imported_count = 0
    updated_count = 0
    skipped_count = 0

    for row in valid_rows:
        sku = row["sku"]
        existing = existing_by_sku.get(sku)

        if existing:
            if duplicate_strategy == "skip":
                skipped_count += 1
                continue
            elif duplicate_strategy == "update":
                update_fields = {
                    "name_en": row["name_en"],
                    "barcode": row["barcode"] or existing.get("barcode", ""),
                    "unit": row["unit"],
                    "unit_price_cents": row["unit_price_cents"],
                    "purchase_price_cents": row["purchase_price_cents"],
                    "tax_rate_basis_points": row["tax_rate_basis_points"],
                    "tax_inclusive": row["tax_inclusive"],
                    "min_stock_alert": row["min_stock_alert"],
                    "updated_at": now,
                }
                # If stock quantity changed and tracking is enabled, record adjustment
                new_stock = row["stock_quantity"]
                old_stock = existing.get("stock_quantity", 0)
                if new_stock != old_stock:
                    update_fields["stock_quantity"] = new_stock
                    if tracking_enabled:
                        await db.stock_movements.insert_one({
                            "movement_id": f"mov_{uuid.uuid4().hex[:12]}",
                            "tenant_id": tenant_id,
                            "product_id": existing.get("product_id"),
                            "change_type": "EXCEL_IMPORT_UPDATE",
                            "quantity_delta": new_stock - old_stock,
                            "previous_stock": old_stock,
                            "resulting_stock": new_stock,
                            "reference_id": f"import_{now.strftime('%Y%m%d%H%M')}",
                            "created_by_user_id": current_user.get("user_id"),
                            "created_at": now,
                        })

                await db.products.update_one(
                    {"product_id": existing["product_id"]},
                    {"$set": update_fields},
                )
                updated_count += 1
        else:
            # Check plan product capacity
            if current_product_count + imported_count >= max_products:
                validation_errors.append({
                    "row": row["row_number"],
                    "field": "plan_limit",
                    "error": f"Plan limit reached ({max_products} max products). Upgrade subscription plan to import more products.",
                })
                break

            product_id = f"prod_{uuid.uuid4().hex[:12]}"
            new_doc = {
                "product_id": product_id,
                "tenant_id": tenant_id,
                "category_id": "",
                "sku": sku,
                "barcode": row["barcode"],
                "name_en": row["name_en"],
                "name_secondary": "",
                "unit": row["unit"],
                "unit_price_cents": row["unit_price_cents"],
                "purchase_price_cents": row["purchase_price_cents"],
                "tax_rate_basis_points": row["tax_rate_basis_points"],
                "tax_inclusive": row["tax_inclusive"],
                "stock_quantity": row["stock_quantity"],
                "min_stock_alert": row["min_stock_alert"],
                "is_active": True,
                "industry_attributes": {"imported_from": "excel"},
                "created_at": now,
                "updated_at": now,
            }
            await db.products.insert_one(new_doc)
            existing_by_sku[sku] = new_doc
            imported_count += 1

            if tracking_enabled and row["stock_quantity"] > 0:
                await db.stock_movements.insert_one({
                    "movement_id": f"mov_{uuid.uuid4().hex[:12]}",
                    "tenant_id": tenant_id,
                    "product_id": product_id,
                    "change_type": "INITIAL_STOCK",
                    "quantity_delta": row["stock_quantity"],
                    "previous_stock": 0,
                    "resulting_stock": row["stock_quantity"],
                    "reference_id": f"import_{now.strftime('%Y%m%d%H%M')}",
                    "created_by_user_id": current_user.get("user_id"),
                    "created_at": now,
                })

    return {
        "success": True,
        "total_rows": len(valid_rows),
        "imported_count": imported_count,
        "updated_count": updated_count,
        "skipped_count": skipped_count,
        "errors": validation_errors,
    }


@router.get(
    "/products/export",
    summary="Export filtered products catalog to Excel (.xlsx)",
    dependencies=[
        Depends(require_feature("excel_export")),
        Depends(require_permission("catalog:read")),
    ],
)
async def export_products(
    category_id: Optional[str] = None,
    is_active: Optional[bool] = None,
    search: Optional[str] = None,
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    query: Dict[str, Any] = {"tenant_id": tenant_id}
    if category_id:
        query["category_id"] = category_id
    if is_active is not None:
        query["is_active"] = is_active
    if search:
        query["$or"] = [
            {"name_en": {"$regex": search, "$options": "i"}},
            {"sku": {"$regex": search, "$options": "i"}},
            {"barcode": {"$regex": search, "$options": "i"}},
        ]

    products = []
    cursor = db.products.find(query).sort("created_at", -1)
    async for p in cursor:
        products.append(p)

    excel_bytes = export_products_to_excel(products)
    filename = f"products_catalog_{datetime.utcnow().strftime('%Y%m%d_%H%M%S')}.xlsx"
    return Response(
        content=excel_bytes,
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )


@router.get(
    "/invoices/export",
    summary="Export filtered invoices ledger to Excel (.xlsx)",
    dependencies=[
        Depends(require_feature("excel_export")),
        Depends(require_permission("billing:read")),
    ],
)
async def export_invoices(
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
    payment_method: Optional[str] = None,
    payment_status: Optional[str] = None,
    status: Optional[str] = None,
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    query: Dict[str, Any] = {"tenant_id": tenant_id}
    if payment_method:
        query["payment_method"] = payment_method.upper()
    if payment_status:
        query["payment_status"] = payment_status.upper()
    if status:
        query["status"] = status.upper()

    date_filter = {}
    if start_date:
        try:
            date_filter["$gte"] = datetime.fromisoformat(start_date)
        except ValueError:
            pass
    if end_date:
        try:
            date_filter["$lte"] = datetime.fromisoformat(end_date)
        except ValueError:
            pass
    if date_filter:
        query["created_at"] = date_filter

    invoices = []
    cursor = db.invoices.find(query).sort("created_at", -1)
    async for inv in cursor:
        invoices.append(inv)

    excel_bytes = export_invoices_to_excel(invoices)
    filename = f"invoices_ledger_{datetime.utcnow().strftime('%Y%m%d_%H%M%S')}.xlsx"
    return Response(
        content=excel_bytes,
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )
