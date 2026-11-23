import uuid
from typing import List, Optional
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, status, Query
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_tenant_context, require_permission
from app.db.mongodb import get_database
from app.schemas.catalog import (
    CategoryCreate,
    CategoryResponse,
    ProductCreate,
    ProductUpdate,
    ProductResponse,
)

router = APIRouter()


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
    search: Optional[str] = None,
    category_id: Optional[str] = None,
    low_stock_only: bool = False,
    limit: int = 100,
    skip: int = 0,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("catalog:read")),
):
    """Lists products for current tenant with search, category filtering, and low stock alert."""
    query = {"tenant_id": tenant_id, "is_active": True}
    if category_id:
        query["category_id"] = category_id
    if search:
        query["$or"] = [
            {"name_en": {"$regex": search, "$options": "i"}},
            {"name_secondary": {"$regex": search, "$options": "i"}},
            {"sku": {"$regex": search, "$options": "i"}},
            {"barcode": {"$regex": search, "$options": "i"}},
        ]
    if low_stock_only:
        query["$expr"] = {"$lte": ["$stock_quantity", "$min_stock_alert"]}

    cursor = db.products.find(query).skip(skip).limit(limit).sort("name_en", 1)
    products = []
    async for p in cursor:
        products.append(ProductResponse(
            product_id=p["product_id"],
            tenant_id=p["tenant_id"],
            category_id=p.get("category_id", ""),
            sku=p["sku"],
            barcode=p.get("barcode", ""),
            name_en=p["name_en"],
            name_secondary=p.get("name_secondary", ""),
            unit=p.get("unit", "PCS"),
            unit_price_cents=p["unit_price_cents"],
            purchase_price_cents=p.get("purchase_price_cents", 0),
            tax_rate_basis_points=p.get("tax_rate_basis_points", 0),
            tax_inclusive=p.get("tax_inclusive", True),
            stock_quantity=p.get("stock_quantity", 0),
            min_stock_alert=p.get("min_stock_alert", 10),
            is_active=p.get("is_active", True),
            industry_attributes=p.get("industry_attributes", {}),
            created_at=p["created_at"],
            updated_at=p["updated_at"],
        ))
    return products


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

    product_id = f"prd-{uuid.uuid4().hex[:12]}"
    now = datetime.now(timezone.utc)

    doc = {
        "product_id": product_id,
        "tenant_id": tenant_id,
        "category_id": payload.category_id or "",
        "sku": payload.sku.strip(),
        "barcode": payload.barcode or "",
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
        "industry_attributes": payload.industry_attributes or {},
        "created_at": now,
        "updated_at": now,
    }
    await db.products.insert_one(doc)

    # Record initial stock audit log if quantity > 0
    if payload.stock_quantity > 0:
        await db.stock_movements.insert_one({
            "movement_id": f"sm-{uuid.uuid4().hex[:12]}",
            "tenant_id": tenant_id,
            "product_id": product_id,
            "quantity_delta": payload.stock_quantity,
            "movement_type": "INITIAL",
            "reference_id": "INIT",
            "notes": "Initial inventory setup",
            "user_id": current_user["user_id"],
            "created_at": now,
        })

    return ProductResponse(**doc)


@router.put("/products/{product_id}", response_model=ProductResponse)
async def update_product(
    product_id: str,
    payload: ProductUpdate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("catalog:write")),
):
    """Updates product information and industry attributes."""
    update_data = {k: v for k, v in payload.model_dump().items() if v is not None}
    if not update_data:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No fields to update")

    update_data["updated_at"] = datetime.now(timezone.utc)

    result = await db.products.find_one_and_update(
        {"product_id": product_id, "tenant_id": tenant_id},
        {"$set": update_data},
        return_document=True,
    )
    if not result:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Product not found in tenant")

    return ProductResponse(
        product_id=result["product_id"],
        tenant_id=result["tenant_id"],
        category_id=result.get("category_id", ""),
        sku=result["sku"],
        barcode=result.get("barcode", ""),
        name_en=result["name_en"],
        name_secondary=result.get("name_secondary", ""),
        unit=result.get("unit", "PCS"),
        unit_price_cents=result["unit_price_cents"],
        purchase_price_cents=result.get("purchase_price_cents", 0),
        tax_rate_basis_points=result.get("tax_rate_basis_points", 0),
        tax_inclusive=result.get("tax_inclusive", True),
        stock_quantity=result.get("stock_quantity", 0),
        min_stock_alert=result.get("min_stock_alert", 10),
        is_active=result.get("is_active", True),
        industry_attributes=result.get("industry_attributes", {}),
        created_at=result["created_at"],
        updated_at=result["updated_at"],
    )


@router.get("/products/{product_id}", response_model=ProductResponse)
async def get_product(
    product_id: str,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("catalog:read")),
):
    """Retrieves single product details by product_id scoped to tenant."""
    prod = await db.products.find_one({"product_id": product_id, "tenant_id": tenant_id})
    if not prod:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Product not found")

    return ProductResponse(
        product_id=prod["product_id"],
        tenant_id=prod["tenant_id"],
        category_id=prod.get("category_id", ""),
        sku=prod["sku"],
        barcode=prod.get("barcode", ""),
        name_en=prod["name_en"],
        name_secondary=prod.get("name_secondary", ""),
        unit=prod.get("unit", "PCS"),
        unit_price_cents=prod["unit_price_cents"],
        purchase_price_cents=prod.get("purchase_price_cents", 0),
        tax_rate_basis_points=prod.get("tax_rate_basis_points", 0),
        tax_inclusive=prod.get("tax_inclusive", True),
        stock_quantity=prod.get("stock_quantity", 0),
        min_stock_alert=prod.get("min_stock_alert", 10),
        is_active=prod.get("is_active", True),
        industry_attributes=prod.get("industry_attributes", {}),
        created_at=prod["created_at"],
        updated_at=prod.get("updated_at", prod["created_at"]),
    )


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
    quantity_delta: int = Query(..., description="Positive to add, negative to deduct"),
    movement_type: str = Query("MANUAL_ADJUSTMENT", description="MANUAL_ADJUSTMENT, DAMAGE_WRITE_OFF, PURCHASE_RECEIPT"),
    notes: str = Query("Stock count adjustment"),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("inventory:adjust")),
):
    """
    Vendor Owner / Authorized Staff: Manually adjusts stock quantities with immutable audit tracking.
    """
    prod = await db.products.find_one({"product_id": product_id, "tenant_id": tenant_id})
    if not prod:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Product not found")

    new_stock = prod.get("stock_quantity", 0) + quantity_delta
    now = datetime.now(timezone.utc)

    # Check negative stock settings
    settings_doc = await db.tenant_settings.find_one({"tenant_id": tenant_id}) or {}
    allow_negative = settings_doc.get("inventory_settings", {}).get("allow_negative_stock", False)
    if new_stock < 0 and not allow_negative:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Stock cannot be adjusted below zero (Current: {prod.get('stock_quantity', 0)}, Delta: {quantity_delta}).",
        )

    new_status = "OUT_OF_STOCK" if new_stock <= 0 else "ACTIVE"

    updated = await db.products.find_one_and_update(
        {"product_id": product_id, "tenant_id": tenant_id},
        {"$set": {
            "stock_quantity": new_stock,
            "status": new_status,
            "updated_at": now,
        }},
        return_document=True,
    )

    # Record Movement
    await db.stock_movements.insert_one({
        "movement_id": f"sm-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "product_id": product_id,
        "quantity_delta": quantity_delta,
        "movement_type": movement_type.upper(),
        "reference_id": f"ADJ-{now.strftime('%Y%m%d%H%M')}",
        "notes": notes,
        "user_id": current_user["user_id"],
        "created_at": now,
    })

    return ProductResponse(**updated)


@router.get("/products/{product_id}/stock-movements")
async def get_product_stock_movements(
    product_id: str,
    limit: int = 50,
    skip: int = 0,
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
    limit: int = 50,
    skip: int = 0,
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

