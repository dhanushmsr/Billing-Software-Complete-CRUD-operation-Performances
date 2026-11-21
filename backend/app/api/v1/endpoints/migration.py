import hashlib
import json
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, status
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_tenant_context, require_vendor_owner
from app.db.mongodb import get_database
from app.schemas.migration import StandaloneMigrationPayload, StandaloneMigrationResponse

router = APIRouter()


@router.post("/import-standalone", response_model=StandaloneMigrationResponse)
async def import_standalone_data(
    payload: StandaloneMigrationPayload,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_vendor_owner),
):
    """
    Imports offline standalone SQLite backup data into the cloud SaaS tenant:
    1. Validates cryptographic SHA256 integrity seal.
    2. Maps categories, products, and invoices into tenant collection.
    3. Guarantees tenant isolation: all imported records tagged with tenant_id.
    """
    # 1. Cryptographic SHA256 Seal Verification
    payload_copy = {
        "version": payload.version,
        "exported_at": payload.exported_at,
        "business_profile": payload.business_profile,
        "categories": payload.categories,
        "products": payload.products,
        "invoices": payload.invoices,
    }
    canonical_json = json.dumps(payload_copy, sort_keys=True)
    computed_hash = hashlib.sha256(canonical_json.encode("utf-8")).hexdigest()

    if computed_hash != payload.checksum_sha256:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Integrity verification failed: Backup checksum mismatch. File may be corrupted or tampered.",
        )

    now = datetime.now(timezone.utc)
    categories_count = 0
    products_count = 0
    invoices_count = 0

    # 2. Import Categories
    for cat in payload.categories:
        cat_id = cat.get("id") or f"cat-{cat.get('name', '')[:10]}"
        cat_doc = {
            "category_id": cat_id,
            "tenant_id": tenant_id,
            "name": cat.get("name", "General"),
            "description": cat.get("description", ""),
            "created_at": now,
        }
        await db.categories.update_one(
            {"category_id": cat_id, "tenant_id": tenant_id},
            {"$set": cat_doc},
            upsert=True,
        )
        categories_count += 1

    # 3. Import Products
    for prod in payload.products:
        prod_id = prod.get("id") or f"prd-{prod.get('sku', '')}"
        sku = prod.get("sku") or prod.get("id") or f"SKU-{prod_id[:8]}"
        prod_doc = {
            "product_id": prod_id,
            "tenant_id": tenant_id,
            "category_id": prod.get("category_id", ""),
            "sku": sku,
            "barcode": prod.get("barcode", ""),
            "name_en": prod.get("name_en", "Product"),
            "name_secondary": prod.get("name_secondary", ""),
            "unit": prod.get("unit", "PCS"),
            "unit_price_cents": int(prod.get("unit_price_cents", 0)),
            "purchase_price_cents": int(prod.get("purchase_price_cents", 0)),
            "tax_rate_basis_points": int(prod.get("tax_rate_basis_points", 0)),
            "tax_inclusive": bool(prod.get("tax_inclusive", 1)),
            "stock_quantity": int(prod.get("stock_quantity", 0)),
            "min_stock_alert": int(prod.get("min_stock_alert", 10)),
            "is_active": bool(prod.get("is_active", 1)),
            "industry_attributes": json.loads(prod.get("industry_attributes_json", "{}"))
            if isinstance(prod.get("industry_attributes_json"), str)
            else (prod.get("industry_attributes") or {}),
            "created_at": now,
            "updated_at": now,
        }
        await db.products.update_one(
            {"product_id": prod_id, "tenant_id": tenant_id},
            {"$set": prod_doc},
            upsert=True,
        )
        products_count += 1

    # 4. Import Invoices
    for inv in payload.invoices:
        inv_id = inv.get("id") or f"inv-{inv.get('invoice_number')}"
        inv_doc = {
            "invoice_id": inv_id,
            "tenant_id": tenant_id,
            "branch_id": "",
            "invoice_number": inv.get("invoice_number", "INV-MIGRATED"),
            "customer_name": inv.get("customer_name", "Walk-in Customer"),
            "customer_phone": inv.get("customer_phone", ""),
            "customer_address": inv.get("customer_address", ""),
            "customer_tax_id": inv.get("customer_tax_id", ""),
            "payment_method": inv.get("payment_method", "CASH"),
            "payment_status": inv.get("payment_status", "PAID"),
            "subtotal_cents": int(inv.get("subtotal_cents", 0)),
            "tax_cents": int(inv.get("tax_cents", 0)),
            "discount_cents": int(inv.get("discount_cents", 0)),
            "total_cents": int(inv.get("total_cents", 0)),
            "paid_cents": int(inv.get("paid_cents", 0)),
            "change_cents": int(inv.get("change_cents", 0)),
            "status": inv.get("status", "ISSUED"),
            "items": [
                {
                    "product_id": it.get("product_id", ""),
                    "product_name": it.get("product_name", ""),
                    "product_name_secondary": it.get("product_name_secondary", ""),
                    "quantity": int(it.get("quantity", 1)),
                    "unit_price_cents": int(it.get("unit_price_cents", 0)),
                    "tax_rate_basis_points": int(it.get("tax_rate_basis_points", 0)),
                    "tax_cents": int(it.get("tax_cents", 0)),
                    "discount_cents": int(it.get("discount_cents", 0)),
                    "line_total_cents": int(it.get("line_total_cents", 0)),
                    "item_metadata": json.loads(it.get("item_metadata_json", "{}"))
                    if isinstance(it.get("item_metadata_json"), str)
                    else (it.get("item_metadata") or {}),
                }
                for it in inv.get("items", [])
            ],
            "created_by_user_id": current_user["user_id"],
            "created_at": now,
            "updated_at": now,
        }
        await db.invoices.update_one(
            {"invoice_id": inv_id, "tenant_id": tenant_id},
            {"$set": inv_doc},
            upsert=True,
        )
        invoices_count += 1

    return StandaloneMigrationResponse(
        success=True,
        tenant_id=tenant_id,
        categories_imported=categories_count,
        products_imported=products_count,
        invoices_imported=invoices_count,
        message=f"Successfully imported {products_count} products and {invoices_count} historical invoices.",
    )
