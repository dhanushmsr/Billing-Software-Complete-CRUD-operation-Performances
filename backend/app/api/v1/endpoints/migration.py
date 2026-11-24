import hashlib
import json
import re
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List

from fastapi import APIRouter, Depends, HTTPException, Query, status
from motor.motor_asyncio import AsyncIOMotorDatabase
from pydantic import ValidationError

from app.api.deps import get_tenant_context, require_vendor_owner
from app.core.rate_limit import rate_limit
from app.db.mongodb import get_database
from app.schemas.migration import (
    MigCategory, MigInvoice, MigProduct,
    StandaloneMigrationPayload, StandaloneMigrationResponse,
)
from app.services import inventory as inv
from app.core import field_crypto as fc
from app.services.audit import append as audit_append

router = APIRouter()

MAX_PRODUCT_BATCH = 20000


def _checksum(payload: StandaloneMigrationPayload) -> str:
    body = {
        "version": payload.version, "exported_at": payload.exported_at, "business_profile": payload.business_profile,
        "categories": payload.categories, "products": payload.products, "invoices": payload.invoices,
    }
    return hashlib.sha256(json.dumps(body, sort_keys=True).encode("utf-8")).hexdigest()


def _validate(models, raw_list, label) -> tuple:
    ok, errors = [], []
    for i, raw in enumerate(raw_list):
        try:
            ok.append(models.model_validate(raw))
        except ValidationError as e:
            first = e.errors()[0]
            errors.append({"record": f"{label}[{i}]", "field": ".".join(str(x) for x in first["loc"]), "error": first["msg"][:120]})
        if len(errors) >= 50:
            break
    return ok, errors


@router.post("/import-standalone", response_model=StandaloneMigrationResponse,
             dependencies=[Depends(rate_limit("migration", 10, 3600))])
async def import_standalone_data(
    payload: StandaloneMigrationPayload,
    dry_run: bool = Query(False, description="Validate and report conflicts without writing anything"),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_vendor_owner),
):
    """
    Offline -> cloud migration, additive and all-or-nothing:
      * the SHA-256 seal is a corruption check only (the client computes it, so it is not authenticity);
        trust comes from strict server-side validation of every record;
      * existing cloud records (same id / SKU / invoice number) are NEVER overwritten: they are skipped and reported;
      * product quota is enforced; invoice numbers are protected by bumping the counter; opening stock is ledgered;
      * any invalid record rejects the whole batch (422) before a single write; a write failure is rolled back.
    Use dry_run=true first to preview counts and conflicts.
    """
    if tenant_id == "platform":
        raise HTTPException(status_code=400, detail="Migration must be run by a business owner account.")
    if _checksum(payload) != payload.checksum_sha256:
        raise HTTPException(status_code=400, detail="Integrity verification failed: Backup checksum mismatch. File may be corrupted or tampered.")

    cats, e1 = _validate(MigCategory, payload.categories, "categories")
    prods, e2 = _validate(MigProduct, payload.products, "products")
    invs, e3 = _validate(MigInvoice, payload.invoices, "invoices")
    problems = e1 + e2 + e3
    if problems:
        raise HTTPException(status_code=422, detail={"message": "Backup contains invalid records; nothing was imported.", "errors": problems[:50]})

    now = datetime.now(timezone.utc)
    migration_id = f"mig-{payload.checksum_sha256[:16]}"
    conflicts: List[Dict[str, Any]] = []

    # ---- plan: what already exists in the cloud ----
    ex_cat = {c["category_id"] async for c in db.categories.find({"tenant_id": tenant_id}, {"category_id": 1})}
    ex_prod_ids, ex_skus, ex_barcodes = set(), set(), set()
    async for p in db.products.find({"tenant_id": tenant_id}, {"product_id": 1, "sku": 1, "barcode": 1}):
        ex_prod_ids.add(p["product_id"]); ex_skus.add(p.get("sku"));
        if p.get("barcode"):
            ex_barcodes.add(p["barcode"])
    ex_inv_nums = {i["invoice_number"] async for i in db.invoices.find({"tenant_id": tenant_id}, {"invoice_number": 1})}
    ex_inv_ids = {i["invoice_id"] async for i in db.invoices.find({"tenant_id": tenant_id}, {"invoice_id": 1})}

    new_cats, new_prods, new_invs = [], [], []
    seen = set()
    for c in cats:
        cid = c.id or "cat-" + hashlib.sha256(c.name.encode()).hexdigest()[:12]
        if cid in ex_cat or ("c", cid) in seen:
            conflicts.append({"type": "category", "id": cid, "reason": "already exists"})
            continue
        seen.add(("c", cid)); new_cats.append((cid, c))
    for p in prods:
        sku = p.sku or p.id or f"SKU-{uuid.uuid4().hex[:8]}"
        pid = p.id or "prd-" + hashlib.sha256(sku.encode()).hexdigest()[:12]
        reason = ("id already exists" if pid in ex_prod_ids else "SKU already exists" if sku in ex_skus
                  else "barcode already exists" if p.barcode and p.barcode in ex_barcodes
                  else "duplicate within backup" if ("p", pid) in seen or ("s", sku) in seen else None)
        if reason:
            conflicts.append({"type": "product", "id": pid, "sku": sku[:40], "reason": reason})
            continue
        seen.update({("p", pid), ("s", sku)}); new_prods.append((pid, sku, p))
    for iv in invs:
        iid = iv.id or "inv-" + hashlib.sha256(iv.invoice_number.encode()).hexdigest()[:12]
        if iv.invoice_number in ex_inv_nums or iid in ex_inv_ids or ("i", iv.invoice_number) in seen:
            conflicts.append({"type": "invoice", "id": iid, "invoice_number": iv.invoice_number, "reason": "already exists or duplicate"})
            continue
        seen.add(("i", iv.invoice_number)); new_invs.append((iid, iv))

    # ---- plan limit (fail closed) ----
    tenant = await db.tenants.find_one({"tenant_id": tenant_id}) or {}
    plan = await db.plans.find_one({"plan_id": tenant.get("plan_id") or "basic"})
    if not plan:
        raise HTTPException(status_code=503, detail="Your subscription plan could not be determined. Contact support.")
    max_products = int(plan.get("max_products", 0))
    if max_products and len(ex_prod_ids) + len(new_prods) > max_products:
        raise HTTPException(status_code=403, detail={"code": "SUBSCRIPTION_LIMIT_EXCEEDED",
                            "message": f"Plan allows {max_products} products; you have {len(ex_prod_ids)} and are importing {len(new_prods)}."})

    summary = dict(tenant_id=tenant_id, categories_imported=len(new_cats), products_imported=len(new_prods),
                   invoices_imported=len(new_invs), skipped=len(conflicts), conflicts=conflicts[:100], migration_id=migration_id)
    if dry_run:
        return StandaloneMigrationResponse(success=True, dry_run=True, message="Preview only: nothing was written.", **summary)

    done = {"categories": [], "products": [], "invoices": []}
    try:
        for cid, c in new_cats:
            await db.categories.insert_one({"category_id": cid, "tenant_id": tenant_id, "name": c.name, "description": c.description,
                                            "source": "migration", "migration_id": migration_id, "created_at": now})
            done["categories"].append(cid)
        for pid, sku, p in new_prods:
            await db.products.insert_one({
                "product_id": pid, "tenant_id": tenant_id, "category_id": p.category_id or "", "sku": sku, "barcode": p.barcode or "",
                "name_en": p.name_en, "name_secondary": p.name_secondary or "", "unit": p.unit,
                "unit_price_cents": p.unit_price_cents, "purchase_price_cents": p.purchase_price_cents,
                "tax_rate_basis_points": p.tax_rate_basis_points, "tax_inclusive": p.tax_inclusive,
                "stock_quantity": p.stock_quantity, "min_stock_alert": p.min_stock_alert, "is_active": p.is_active,
                "industry_attributes": p.industry_attributes, "source": "migration", "migration_id": migration_id,
                "created_at": now, "updated_at": now,
            })
            done["products"].append(pid)
        for iid, iv in new_invs:
            await db.invoices.insert_one(fc.encrypt_invoice_pii({
                "invoice_id": iid, "tenant_id": tenant_id, "branch_id": "", "invoice_number": iv.invoice_number,
                "customer_name": iv.customer_name, "customer_phone": iv.customer_phone or "",
                "customer_address": iv.customer_address or "", "customer_tax_id": iv.customer_tax_id or "",
                "payment_method": iv.payment_method, "payment_status": iv.payment_status,
                "subtotal_cents": iv.subtotal_cents, "tax_cents": iv.tax_cents, "discount_cents": iv.discount_cents,
                "total_cents": iv.total_cents, "paid_cents": iv.paid_cents, "change_cents": iv.change_cents, "status": iv.status,
                "items": [it.model_dump() for it in iv.items], "created_by_user_id": current_user["user_id"],
                "source": "migration", "migration_id": migration_id, "created_at": now, "updated_at": now,
            }))
            done["invoices"].append(iid)
    except Exception:
        # all-or-nothing: remove what this migration created (ids are ours and tenant-scoped)
        await db.invoices.delete_many({"tenant_id": tenant_id, "invoice_id": {"$in": done["invoices"]}, "migration_id": migration_id})
        await db.products.delete_many({"tenant_id": tenant_id, "product_id": {"$in": done["products"]}, "migration_id": migration_id})
        await db.categories.delete_many({"tenant_id": tenant_id, "category_id": {"$in": done["categories"]}, "migration_id": migration_id})
        raise HTTPException(status_code=409, detail="The migration could not be completed and was rolled back. Nothing was imported.")

    # opening stock in the immutable ledger, and keep new invoice numbers ahead of migrated ones
    for pid, _sku, p in new_prods:
        if p.stock_quantity > 0:
            await inv.record_movement(db, tenant_id=tenant_id, product_id=pid, delta=p.stock_quantity, movement_type="OPENING_BALANCE",
                                      reference=migration_id, invoice_id=migration_id, user_id=current_user["user_id"],
                                      notes="Opening balance from standalone migration", idempotency_ref=f"{migration_id}:{pid}:OPENING")
    highest: Dict[str, int] = {}
    for _iid, iv in new_invs:
        m = re.match(r"^INV-(\d{6})-(\d+)$", iv.invoice_number)
        if m:
            highest[m.group(1)] = max(highest.get(m.group(1), 0), int(m.group(2)))
    for ym, n in highest.items():
        cid = f"inv:{tenant_id}:{ym}"
        cur = await db.counters.find_one({"_id": cid})
        if cur is None:
            await db.counters.update_one({"_id": cid}, {"$setOnInsert": {"seq": n}}, upsert=True)
        elif cur.get("seq", 0) < n:
            await db.counters.update_one({"_id": cid, "seq": {"$lt": n}}, {"$set": {"seq": n}})

    await audit_append(db, "audit_logs", {
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "STANDALONE_MIGRATION", "resource": "migration",
        "outcome": "success", "details": f"{len(new_prods)} products, {len(new_invs)} invoices imported, {len(conflicts)} skipped ({migration_id})",
        "created_at": now,
    })
    return StandaloneMigrationResponse(
        success=True, message=f"Imported {len(new_prods)} products and {len(new_invs)} historical invoices; {len(conflicts)} existing records were left untouched.",
        **summary,
    )
