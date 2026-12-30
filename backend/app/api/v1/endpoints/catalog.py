import re
import uuid
from typing import Any, Dict, List, Optional
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, Header, HTTPException, status, Query
from motor.motor_asyncio import AsyncIOMotorDatabase
from pymongo.errors import DuplicateKeyError

from app.api.deps import get_tenant_context, require_permission
from app.db.mongodb import get_database
from app.services import inventory as inv
from app.services.authz import user_has_permission
from app.schemas.catalog import (
    CategoryCreate,
    CategoryResponse,
    ProductCreate,
    ProductUpdate,
    ProductResponse,
    ProductBulkRequest,
)

router = APIRouter()

ADJUSTMENT_TYPES = {"MANUAL_ADJUSTMENT", "DAMAGE_WRITE_OFF", "PURCHASE_RECEIPT", "STOCK_COUNT", "SUPPLIER_RETURN"}


def _sanitize_image_url(val: Optional[str]) -> str:
    s = (val or "").strip()
    if not s:
        return ""
    lower = s.lower()
    if lower.startswith("https://") or lower.startswith("http://") or lower.startswith("data:image/"):
        return s
    raise HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail="Product image must be an https://, http://, or data:image/ URL.",
    )


def _resp(doc: Dict[str, Any], user: dict) -> ProductResponse:
    """Purchase cost is only shown to users with catalog:view_cost (owners, and managers with catalog:*)."""
    return ProductResponse(
        product_id=doc["product_id"], tenant_id=doc["tenant_id"], category_id=doc.get("category_id", ""), sku=doc["sku"],
        barcode=doc.get("barcode", ""), name_en=doc["name_en"], name_secondary=doc.get("name_secondary", ""),
        unit=doc.get("unit", "PCS"), unit_price_cents=doc["unit_price_cents"],
        purchase_price_cents=doc.get("purchase_price_cents", 0) if user_has_permission(user, "catalog:view_cost") else 0,
        tax_rate_basis_points=doc.get("tax_rate_basis_points", 0), tax_inclusive=doc.get("tax_inclusive", True),
        stock_quantity=doc.get("stock_quantity", 0), min_stock_alert=doc.get("min_stock_alert", 10),
        is_active=doc.get("is_active", True), image_url=doc.get("image_url", ""),
        industry_attributes=doc.get("industry_attributes", {}),
        created_at=doc["created_at"], updated_at=doc.get("updated_at", doc["created_at"]),
    )


# ---------------- Categories ----------------

@router.get("/categories", response_model=List[CategoryResponse])
async def list_categories(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("catalog:read")),
):
    """Lists categories for the current tenant."""
    cursor = db.categories.find({"tenant_id": tenant_id}).sort("name", 1)
    cats = []
    async for c in cursor:
        cats.append(CategoryResponse(
            category_id=c["category_id"],
            tenant_id=c["tenant_id"],
            name=c["name"],
            description=c.get("description", ""),
            created_at=c["created_at"],
        ))
    return cats


@router.post("/categories", response_model=CategoryResponse, status_code=status.HTTP_201_CREATED)
async def create_category(
    payload: CategoryCreate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("catalog:write")),
):
    """Creates a new category scoped to the tenant."""
    cat_id = f"cat-{uuid.uuid4().hex[:8]}"
    now = datetime.now(timezone.utc)

    doc = {
        "category_id": cat_id,
        "tenant_id": tenant_id,
        "name": payload.name,
        "description": payload.description or "",
        "created_at": now,
    }
    await db.categories.insert_one(doc)
    return CategoryResponse(**doc)


# ---------------- Products ----------------

@router.get("/products", response_model=List[ProductResponse])
async def list_products(
    search: Optional[str] = Query(None, max_length=100),
    category_id: Optional[str] = Query(None, max_length=64),
    low_stock_only: bool = False,
    limit: int = Query(100, ge=1, le=200),
    skip: int = Query(0, ge=0, le=100_000),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("catalog:read")),
):
    """Lists active products for the tenant with search, category filter and low-stock filter."""
    query: Dict[str, Any] = {"tenant_id": tenant_id, "is_active": True}
    if category_id:
        query["category_id"] = category_id
    if search:
        safe = re.escape(search)  # user text is data, never a regex
        query["$or"] = [{f: {"$regex": safe, "$options": "i"}} for f in ("name_en", "name_secondary", "sku", "barcode")]
    if low_stock_only:
        query["$expr"] = {"$lte": ["$stock_quantity", "$min_stock_alert"]}
    cursor = db.products.find(query).skip(skip).limit(limit).sort("name_en", 1)
    return [_resp(p, current_user) async for p in cursor]


async def _barcode_taken(db, tenant_id: str, barcode: str, except_product: Optional[str] = None) -> bool:
    if not barcode:
        return False
    q: Dict[str, Any] = {"tenant_id": tenant_id, "barcode": barcode}
    if except_product:
        q["product_id"] = {"$ne": except_product}
    return await db.products.find_one(q, {"_id": 1}) is not None


@router.post("/products", response_model=ProductResponse, status_code=status.HTTP_201_CREATED)
async def create_product(
    payload: ProductCreate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("catalog:write")),
):
    """
    Creates a new product with industry-specific attributes.
    Enforces tenant uniqueness of SKU.
    """
    existing_sku = await db.products.find_one({
        "tenant_id": tenant_id,
        "sku": payload.sku.strip(),
    })
    if existing_sku:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"SKU '{payload.sku}' already exists in your inventory",
        )
    if await _barcode_taken(db, tenant_id, (payload.barcode or "").strip()):
        raise HTTPException(status_code=400, detail="This barcode already belongs to another product")

    # Subscription product limit (fail closed if the plan cannot be resolved)
    tenant = await db.tenants.find_one({"tenant_id": tenant_id}) or {}
    plan = await db.plans.find_one({"plan_id": tenant.get("plan_id") or "basic"})
    if not plan:
        raise HTTPException(status_code=503, detail="Your subscription plan could not be determined. Contact support.")
    max_products = int(plan.get("max_products", 0))
    if max_products and await db.products.count_documents({"tenant_id": tenant_id}) >= max_products:
        raise HTTPException(status_code=403, detail={"code": "SUBSCRIPTION_LIMIT_EXCEEDED",
                            "message": f"Plan limit reached: maximum {max_products} products. Upgrade your plan to add more."})

    product_id = f"prd-{uuid.uuid4().hex[:12]}"
    now = datetime.now(timezone.utc)
    image_url = _sanitize_image_url(payload.image_url)

    doc = {
        "product_id": product_id,
        "tenant_id": tenant_id,
        "category_id": payload.category_id or "",
        "sku": payload.sku.strip(),
        "barcode": (payload.barcode or "").strip(),
        "name_en": payload.name_en.strip(),
        "name_secondary": payload.name_secondary or "",
        "unit": payload.unit or "PCS",
        "unit_price_cents": payload.unit_price_cents,
        "purchase_price_cents": payload.purchase_price_cents,
        "tax_rate_basis_points": payload.tax_rate_basis_points,
        "tax_inclusive": payload.tax_inclusive,
        "stock_quantity": payload.stock_quantity,
        "min_stock_alert": payload.min_stock_alert,
        "is_active": True,
        "image_url": image_url,
        "industry_attributes": payload.industry_attributes or {},
        "created_at": now,
        "updated_at": now,
    }
    try:
        await db.products.insert_one(doc)
    except DuplicateKeyError:
        raise HTTPException(status_code=400, detail=f"SKU '{payload.sku}' already exists in your inventory")

    # Record initial stock audit log if quantity > 0
    if payload.stock_quantity > 0:
        await inv.record_movement(
            db, tenant_id=tenant_id, product_id=product_id, delta=payload.stock_quantity, movement_type="INITIAL",
            reference="INIT", invoice_id="", user_id=current_user["user_id"], notes="Initial inventory setup",
            idempotency_ref=f"{product_id}:INITIAL",
        )

    return _resp(doc, current_user)


@router.post("/products/bulk")
async def bulk_upsert_products(
    payload: ProductBulkRequest,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("catalog:write")),
):
    """
    Bulk-creates or updates products (with optional product images) in a single atomic batch.
    Supports duplicate_strategy: 'skip', 'update', or 'reject'.
    """
    existing_by_sku: Dict[str, Dict[str, Any]] = {}
    barcode_owner: Dict[str, str] = {}
    async for p in db.products.find({"tenant_id": tenant_id}, {"product_id": 1, "sku": 1, "barcode": 1, "stock_quantity": 1}):
        existing_by_sku[p.get("sku", "")] = p
        if p.get("barcode"):
            barcode_owner[p["barcode"]] = p.get("sku", "")

    errors: List[Dict[str, Any]] = []
    seen_skus = set()
    normalized_items: List[tuple] = []

    for idx, item in enumerate(payload.products, start=1):
        sku = item.sku.strip()
        barcode = (item.barcode or "").strip()
        if sku in seen_skus:
            errors.append({"row": idx, "field": "sku", "error": f"Duplicate SKU '{sku}' within upload batch"})
            continue
        seen_skus.add(sku)

        try:
            img = _sanitize_image_url(item.image_url)
        except HTTPException as exc:
            errors.append({"row": idx, "field": "image_url", "error": str(exc.detail)})
            continue

        owner = barcode_owner.get(barcode) if barcode else None
        if owner is not None and owner != sku:
            errors.append({"row": idx, "field": "barcode", "error": f"Barcode '{barcode}' already belongs to SKU '{owner}'"})
            continue

        ex = existing_by_sku.get(sku)
        if ex and payload.duplicate_strategy == "reject":
            errors.append({"row": idx, "field": "sku", "error": f"SKU '{sku}' already exists"})
            continue

        action = "skip" if (ex and payload.duplicate_strategy == "skip") else ("update" if ex else "insert")
        normalized_items.append((action, item, img, ex))

    if errors:
        return {
            "success": False,
            "total_rows": len(payload.products),
            "imported_count": 0,
            "updated_count": 0,
            "skipped_count": 0,
            "errors": errors,
        }

    to_insert = sum(1 for a, _, _, _ in normalized_items if a == "insert")
    to_update = sum(1 for a, _, _, _ in normalized_items if a == "update")
    to_skip = sum(1 for a, _, _, _ in normalized_items if a == "skip")

    tenant = await db.tenants.find_one({"tenant_id": tenant_id}) or {}
    plan = await db.plans.find_one({"plan_id": tenant.get("plan_id") or "basic"})
    if not plan:
        raise HTTPException(status_code=503, detail="Your subscription plan could not be determined. Contact support.")
    max_products = int(plan.get("max_products", 0))
    current_count = await db.products.count_documents({"tenant_id": tenant_id})
    if max_products and current_count + to_insert > max_products:
        raise HTTPException(
            status_code=403,
            detail={
                "code": "SUBSCRIPTION_LIMIT_EXCEEDED",
                "message": f"Plan limit reached: maximum {max_products} products (currently {current_count}, adding {to_insert}).",
            },
        )

    if payload.dry_run:
        return {
            "success": True,
            "dry_run": True,
            "total_rows": len(payload.products),
            "imported_count": to_insert,
            "updated_count": to_update,
            "skipped_count": to_skip,
            "errors": [],
        }

    now = datetime.now(timezone.utc)
    batch_id = f"blk-{uuid.uuid4().hex[:10]}"
    inserted_ids: List[str] = []

    try:
        for action, item, img, ex in normalized_items:
            if action == "skip":
                continue
            if action == "insert":
                pid = f"prd-{uuid.uuid4().hex[:12]}"
                doc = {
                    "product_id": pid,
                    "tenant_id": tenant_id,
                    "category_id": item.category_id or "",
                    "sku": item.sku.strip(),
                    "barcode": (item.barcode or "").strip(),
                    "name_en": item.name_en.strip(),
                    "name_secondary": item.name_secondary or "",
                    "unit": item.unit or "PCS",
                    "unit_price_cents": item.unit_price_cents,
                    "purchase_price_cents": item.purchase_price_cents,
                    "tax_rate_basis_points": item.tax_rate_basis_points,
                    "tax_inclusive": item.tax_inclusive,
                    "stock_quantity": item.stock_quantity,
                    "min_stock_alert": item.min_stock_alert,
                    "is_active": True,
                    "image_url": img,
                    "industry_attributes": item.industry_attributes or {},
                    "created_at": now,
                    "updated_at": now,
                }
                await db.products.insert_one(doc)
                inserted_ids.append(pid)
                if item.stock_quantity > 0:
                    await inv.record_movement(
                        db, tenant_id=tenant_id, product_id=pid, delta=item.stock_quantity, movement_type="INITIAL",
                        reference=batch_id, invoice_id=batch_id, user_id=current_user["user_id"],
                        notes=f"Bulk upload {batch_id}", idempotency_ref=f"{batch_id}:{pid}:INITIAL",
                    )
            else:
                fields: Dict[str, Any] = {
                    "name_en": item.name_en.strip(),
                    "name_secondary": item.name_secondary or "",
                    "unit": item.unit or "PCS",
                    "unit_price_cents": item.unit_price_cents,
                    "purchase_price_cents": item.purchase_price_cents,
                    "tax_rate_basis_points": item.tax_rate_basis_points,
                    "tax_inclusive": item.tax_inclusive,
                    "min_stock_alert": item.min_stock_alert,
                    "is_active": True,
                    "updated_at": now,
                }
                if (item.barcode or "").strip():
                    fields["barcode"] = item.barcode.strip()
                if img:
                    fields["image_url"] = img
                await db.products.update_one(
                    {"product_id": ex["product_id"], "tenant_id": tenant_id},
                    {"$set": fields},
                )
    except Exception as exc:
        for pid in inserted_ids:
            await db.products.delete_one({"product_id": pid, "tenant_id": tenant_id})
        raise HTTPException(status_code=409, detail=f"Bulk upload failed and was rolled back: {exc}")

    return {
        "success": True,
        "batch_id": batch_id,
        "total_rows": len(payload.products),
        "imported_count": to_insert,
        "updated_count": to_update,
        "skipped_count": to_skip,
        "errors": [],
    }


@router.put("/products/{product_id}", response_model=ProductResponse)
async def update_product(
    product_id: str,
    payload: ProductUpdate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("catalog:write")),
):
    """Updates product information. Stock is NOT editable here: use adjust-stock so every change is in the ledger."""
    update_data = {k: v for k, v in payload.model_dump().items() if v is not None}
    if not update_data:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No fields to update")
    if "barcode" in update_data:
        update_data["barcode"] = update_data["barcode"].strip()
        if await _barcode_taken(db, tenant_id, update_data["barcode"], except_product=product_id):
            raise HTTPException(status_code=400, detail="This barcode already belongs to another product")
    if "image_url" in update_data:
        update_data["image_url"] = _sanitize_image_url(update_data["image_url"])

    update_data["updated_at"] = datetime.now(timezone.utc)

    result = await db.products.find_one_and_update(
        {"product_id": product_id, "tenant_id": tenant_id},
        {"$set": update_data},
        return_document=True,
    )
    if not result:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Product not found in tenant")

    return _resp(result, current_user)


@router.get("/products/{product_id}", response_model=ProductResponse)
async def get_product(
    product_id: str,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("catalog:read")),
):
    """Retrieves single product details by product_id scoped to tenant."""
    prod = await db.products.find_one({"product_id": product_id, "tenant_id": tenant_id})
    if not prod:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Product not found")

    return _resp(prod, current_user)


@router.delete("/products/{product_id}")
async def delete_product(
    product_id: str,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("catalog:write")),
):
    """Soft-deletes a product by setting is_active=False."""
    result = await db.products.update_one(
        {"product_id": product_id, "tenant_id": tenant_id},
        {"$set": {"is_active": False, "updated_at": datetime.now(timezone.utc)}},
    )
    if result.matched_count == 0:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Product not found")
    return {"message": "Product deleted successfully", "product_id": product_id}


# ---------------- Stock Adjustments & Movements ----------------

@router.post("/products/{product_id}/adjust-stock", response_model=ProductResponse)
async def adjust_product_stock(
    product_id: str,
    quantity_delta: int = Query(..., description="Positive to add, negative to deduct", ge=-1_000_000_000, le=1_000_000_000),
    movement_type: str = Query("MANUAL_ADJUSTMENT", max_length=30),
    notes: str = Query("Stock count adjustment", max_length=300),
    idempotency_key: Optional[str] = Header(None, alias="Idempotency-Key", max_length=100),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("inventory:adjust")),
):
    """
    Atomic manual stock adjustment with an immutable ledger entry. A deduction is a conditional update that
    cannot take stock below zero (unless the tenant allows negative stock), and it can never overwrite a
    concurrent sale. Send an Idempotency-Key header to make retries safe.
    """
    if quantity_delta == 0:
        raise HTTPException(status_code=400, detail="Adjustment must be non-zero")
    mtype = movement_type.upper()
    if mtype not in ADJUSTMENT_TYPES:
        raise HTTPException(status_code=400, detail=f"movement_type must be one of {sorted(ADJUSTMENT_TYPES)}")
    prod = await db.products.find_one({"product_id": product_id, "tenant_id": tenant_id})
    if not prod:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Product not found")

    ref = f"{product_id}:ADJ:{idempotency_key}" if idempotency_key else None
    if ref and await db.stock_movements.find_one({"tenant_id": tenant_id, "idempotency_ref": ref}):
        return _resp(prod, current_user)  # retry of an adjustment that already happened

    cfg = await inv.tracking_config(db, tenant_id)
    if quantity_delta < 0:
        if not await inv.reserve_stock(db, tenant_id, product_id, -quantity_delta, cfg["allow_negative"]):
            fresh = await db.products.find_one({"product_id": product_id, "tenant_id": tenant_id}) or {}
            raise HTTPException(status_code=400, detail=f"Stock cannot be adjusted below zero (Current: {fresh.get('stock_quantity', 0)}, Delta: {quantity_delta}).")
        await inv.mark_out_of_stock_if_empty(db, tenant_id, product_id)
    else:
        await inv.release_stock(db, tenant_id, product_id, quantity_delta)

    now = datetime.now(timezone.utc)
    await inv.record_movement(
        db, tenant_id=tenant_id, product_id=product_id, delta=quantity_delta, movement_type=mtype,
        reference=f"ADJ-{now.strftime('%Y%m%d%H%M%S')}", invoice_id="", user_id=current_user["user_id"],
        notes=notes, idempotency_ref=ref,
    )
    updated = await db.products.find_one({"product_id": product_id, "tenant_id": tenant_id})
    return _resp(updated, current_user)


@router.get("/products/{product_id}/stock-movements")
async def get_product_stock_movements(
    product_id: str,
    limit: int = Query(50, ge=1, le=200),
    skip: int = Query(0, ge=0, le=100_000),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("inventory:view")),
):
    """Retrieves chronological stock audit movements for a specific product."""
    cursor = db.stock_movements.find({
        "product_id": product_id,
        "tenant_id": tenant_id,
    }).skip(skip).limit(limit).sort("created_at", -1)

    movements = []
    async for m in cursor:
        m["_id"] = str(m["_id"])
        movements.append(m)
    return movements


@router.get("/stock-movements")
async def list_all_stock_movements(
    limit: int = Query(50, ge=1, le=200),
    skip: int = Query(0, ge=0, le=100_000),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("inventory:view")),
):
    """Retrieves platform-wide stock audit movements for the tenant."""
    cursor = db.stock_movements.find({"tenant_id": tenant_id}).skip(skip).limit(limit).sort("created_at", -1)
    movements = []
    async for m in cursor:
        m["_id"] = str(m["_id"])
        movements.append(m)
    return movements

