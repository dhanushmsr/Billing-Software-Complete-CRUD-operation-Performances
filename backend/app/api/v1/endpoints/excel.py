import hashlib
import io
import re
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

import openpyxl
from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile, status
from fastapi.responses import Response
from motor.motor_asyncio import AsyncIOMotorDatabase
from pymongo.errors import DuplicateKeyError

from app.api.deps import (
    get_current_user,
    get_database,
    get_tenant_context,
    require_feature,
    require_permission,
)
from app.core.rate_limit import rate_limit
from app.services import inventory as inv
from app.core import field_crypto as fc
from app.services import xlsx_safety as xs
from app.services.excel_service import (
    export_invoices_to_excel,
    export_products_to_excel,
    generate_product_template,
    parse_and_validate_products_excel,
)

router = APIRouter()

XLSX = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
MAX_EXPORT_ROWS = 50_000
NO_STORE = {"Cache-Control": "no-store"}


def _download(content: bytes, filename: str) -> Response:
    return Response(content=content, media_type=XLSX,
                    headers={"Content-Disposition": f'attachment; filename="{filename}"', **NO_STORE})


@router.get(
    "/products/template",
    summary="Download product import Excel template",
    dependencies=[Depends(require_feature("excel_import")), Depends(require_permission("catalog:create"))],
)
async def download_product_template(current_user: Dict[str, Any] = Depends(get_current_user)):
    return _download(generate_product_template(), "products_import_template.xlsx")


async def _read_upload(file: UploadFile) -> bytes:
    """Reads in chunks and aborts as soon as the limit is exceeded (never buffers an oversized upload)."""
    chunks, size = [], 0
    while True:
        chunk = await file.read(256 * 1024)
        if not chunk:
            break
        size += len(chunk)
        if size > xs.MAX_UPLOAD_BYTES:
            raise HTTPException(status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                                detail="File size exceeds maximum allowed upload limit of 10MB.")
        chunks.append(chunk)
    return b"".join(chunks)


def _result(success: bool, rows: int, imported=0, updated=0, skipped=0, errors=None, **extra):
    return {"success": success, "total_rows": rows, "imported_count": imported, "updated_count": updated,
            "skipped_count": skipped, "errors": errors or [], **extra}


@router.post(
    "/products/import",
    summary="Import products from Excel (.xlsx). Use dry_run=true to preview without writing anything.",
    dependencies=[
        Depends(require_feature("excel_import")),
        Depends(require_permission("catalog:create")),
        Depends(rate_limit("xlsx_import", 20, 3600)),
    ],
)
async def import_products_from_excel(
    file: UploadFile = File(...),
    duplicate_strategy: str = Query("skip", pattern="^(skip|update|reject)$"),
    dry_run: bool = Query(False, description="Validate and report what WOULD happen; writes nothing"),
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    All-or-nothing: if any row is invalid (or, under 'reject', collides with the catalog) NOTHING is written.
    The plan limit is checked before any write. Applied changes are rolled back if a later step fails.
    """
    filename = (file.filename or "")[:200]
    if not filename.lower().endswith(".xlsx"):
        raise HTTPException(status_code=400, detail="Strict format policy: Only Microsoft Excel .xlsx files are supported for import.")
    content = await _read_upload(file)
    sha = hashlib.sha256(content).hexdigest()

    try:
        valid_rows, validation_errors = parse_and_validate_products_excel(content)
    except ValueError as e:  # messages from the parser are client-safe by construction
        raise HTTPException(status_code=400, detail=str(e))

    now = datetime.now(timezone.utc)
    import_id = f"imp-{uuid.uuid4().hex[:12]}"
    job = {"import_id": import_id, "tenant_id": tenant_id, "user_id": current_user.get("user_id"), "filename": filename,
           "sha256": sha, "strategy": duplicate_strategy, "dry_run": dry_run, "created_at": now}

    async def finish(res: Dict[str, Any], status_text: str) -> Dict[str, Any]:
        await db.import_jobs.insert_one({**job, "status": status_text, "total_rows": res["total_rows"],
                                         "imported_count": res["imported_count"], "updated_count": res["updated_count"],
                                         "skipped_count": res["skipped_count"], "error_count": len(res["errors"]),
                                         "errors": res["errors"][:500]})
        return {**res, "import_id": import_id, "dry_run": dry_run}

    total = len(valid_rows) + len({e["row"] for e in validation_errors})
    if validation_errors:
        return await finish(_result(False, total, errors=validation_errors), "REJECTED_INVALID_ROWS")

    existing_by_sku: Dict[str, Dict[str, Any]] = {}
    barcode_owner: Dict[str, str] = {}
    async for p in db.products.find({"tenant_id": tenant_id}, {"product_id": 1, "sku": 1, "barcode": 1, "stock_quantity": 1}):
        existing_by_sku[p.get("sku", "")] = p
        if p.get("barcode"):
            barcode_owner[p["barcode"]] = p.get("sku", "")

    errors: List[Dict[str, Any]] = []
    for row in valid_rows:
        owner = barcode_owner.get(row["barcode"]) if row["barcode"] else None
        if owner is not None and owner != row["sku"]:
            errors.append({"row": row["row_number"], "field": "barcode", "error": f"Barcode '{row['barcode'][:30]}' already belongs to SKU '{owner[:40]}'"})
        if duplicate_strategy == "reject" and row["sku"] in existing_by_sku:
            errors.append({"row": row["row_number"], "field": "sku", "error": f"SKU '{row['sku'][:40]}' already exists (duplicate policy: reject)"})
    if errors:
        return await finish(_result(False, total, errors=errors), "REJECTED_CONFLICTS")

    plan = []
    for row in valid_rows:
        ex = existing_by_sku.get(row["sku"])
        plan.append(("skip", row, ex) if ex and duplicate_strategy == "skip" else ("update", row, ex) if ex else ("insert", row, None))
    to_insert = sum(1 for a, _, _ in plan if a == "insert")
    to_update = sum(1 for a, _, _ in plan if a == "update")
    to_skip = sum(1 for a, _, _ in plan if a == "skip")

    tenant_doc = await db.tenants.find_one({"tenant_id": tenant_id}) or {}
    plan_doc = await db.plans.find_one({"plan_id": tenant_doc.get("plan_id") or tenant_doc.get("subscription_plan_id") or "basic"})
    if not plan_doc:
        raise HTTPException(status_code=503, detail="Your subscription plan could not be determined. Contact support.")
    max_products = int(plan_doc.get("max_products", 0))
    current_count = await db.products.count_documents({"tenant_id": tenant_id})
    if max_products and current_count + to_insert > max_products:
        err = [{"row": 0, "field": "plan_limit", "error": f"Plan limit: {max_products} products max; you have {current_count} and are adding {to_insert}."}]
        return await finish(_result(False, total, errors=err), "REJECTED_PLAN_LIMIT")

    if dry_run:
        return await finish(_result(True, total, to_insert, to_update, to_skip), "PREVIEW")

    inserted_ids: List[str] = []
    updated: List[Dict[str, Any]] = []
    movements: List[Dict[str, Any]] = []
    try:
        for action, row, ex in plan:
            if action == "skip":
                continue
            if action == "insert":
                pid = f"prod_{uuid.uuid4().hex[:12]}"
                await db.products.insert_one({
                    "product_id": pid, "tenant_id": tenant_id, "category_id": "", "sku": row["sku"], "barcode": row["barcode"],
                    "name_en": row["name_en"], "name_secondary": "", "unit": row["unit"],
                    "unit_price_cents": row["unit_price_cents"], "purchase_price_cents": row["purchase_price_cents"],
                    "tax_rate_basis_points": row["tax_rate_basis_points"], "tax_inclusive": row["tax_inclusive"],
                    "stock_quantity": row["stock_quantity"], "min_stock_alert": row["min_stock_alert"], "is_active": True,
                    "image_url": row.get("image_url", ""),
                    "industry_attributes": {"imported_from": "excel", "import_id": import_id, "category": row["category_name"]},
                    "created_at": now, "updated_at": now,
                })
                inserted_ids.append(pid)
                if row["stock_quantity"] > 0:
                    movements.append({"pid": pid, "delta": row["stock_quantity"], "type": "INITIAL_STOCK"})
            else:
                fields = {"name_en": row["name_en"], "barcode": row["barcode"] or ex.get("barcode", ""), "unit": row["unit"],
                          "unit_price_cents": row["unit_price_cents"], "purchase_price_cents": row["purchase_price_cents"],
                          "tax_rate_basis_points": row["tax_rate_basis_points"], "tax_inclusive": row["tax_inclusive"],
                          "min_stock_alert": row["min_stock_alert"], "updated_at": now}
                if row.get("image_url"):
                    fields["image_url"] = row["image_url"]
                for _attempt in range(4):
                    fresh = await db.products.find_one({"product_id": ex["product_id"], "tenant_id": tenant_id})
                    if fresh is None:
                        raise RuntimeError("product vanished during import")
                    delta = row["stock_quantity"] - int(fresh.get("stock_quantity", 0))
                    # compare-and-set on the stock we just read: a concurrent sale makes this miss and retry
                    res = await db.products.update_one(
                        {"product_id": ex["product_id"], "tenant_id": tenant_id, "stock_quantity": fresh.get("stock_quantity", 0)},
                        {"$set": fields, **({"$inc": {"stock_quantity": delta}} if delta else {})},
                    )
                    if res.modified_count == 1 or (res.matched_count == 1):
                        break
                else:
                    raise RuntimeError("stock changed concurrently")
                updated.append({"pid": ex["product_id"], "before": {k: fresh.get(k) for k in fields}, "delta": delta})
                if delta:
                    movements.append({"pid": ex["product_id"], "delta": delta, "type": "IMPORT_ADJUSTMENT"})

        if max_products and await db.products.count_documents({"tenant_id": tenant_id}) > max_products:
            raise RuntimeError("plan limit exceeded by a concurrent change")
    except Exception as exc:
        # Roll back everything this import changed, so a failure never leaves a half-applied catalog.
        for pid in inserted_ids:
            await db.products.delete_one({"product_id": pid, "tenant_id": tenant_id})
        for u in updated:
            await db.products.update_one({"product_id": u["pid"], "tenant_id": tenant_id},
                                         {"$set": u["before"], **({"$inc": {"stock_quantity": -u["delta"]}} if u["delta"] else {})})
        msg = "A product with this SKU was created while importing. Nothing was imported; please retry." if isinstance(exc, DuplicateKeyError) \
            else "The import could not be completed and was rolled back. Nothing was imported."
        res = _result(False, total, errors=[{"row": 0, "field": "import", "error": msg}])
        await finish(res, "ROLLED_BACK")
        raise HTTPException(status_code=409, detail=msg)

    for m in movements:  # immutable ledger rows, always written (whatever the tracking mode), idempotent per import
        await inv.record_movement(
            db, tenant_id=tenant_id, product_id=m["pid"], delta=m["delta"], movement_type=m["type"],
            reference=import_id, invoice_id=import_id, user_id=current_user.get("user_id", ""),
            notes=f"Excel import {import_id}", idempotency_ref=f"{import_id}:{m['pid']}:{m['type']}",
        )
    return await finish(_result(True, total, to_insert, to_update, to_skip), "COMMITTED")


@router.get("/products/imports", dependencies=[Depends(require_feature("excel_import")), Depends(require_permission("catalog:read"))],
            summary="Import history for this business")
async def list_imports(limit: int = Query(20, ge=1, le=100), tenant_id: str = Depends(get_tenant_context),
                       db: AsyncIOMotorDatabase = Depends(get_database)):
    out = []
    async for j in db.import_jobs.find({"tenant_id": tenant_id}, {"_id": 0, "errors": 0}).sort("created_at", -1).limit(limit):
        out.append(j)
    return out


@router.get("/products/imports/{import_id}/errors", dependencies=[Depends(require_feature("excel_import")), Depends(require_permission("catalog:read"))],
            summary="Download the row-level error report for an import")
async def import_error_report(import_id: str, tenant_id: str = Depends(get_tenant_context),
                              db: AsyncIOMotorDatabase = Depends(get_database)):
    job = await db.import_jobs.find_one({"import_id": import_id, "tenant_id": tenant_id})
    if not job:
        raise HTTPException(status_code=404, detail="Import not found")
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "Import errors"
    ws.append(["Row", "Field", "Error"])
    for e in job.get("errors", []):
        ws.append([e.get("row"), e.get("field"), e.get("error")])
    xs.sanitize_workbook(wb)
    bio = io.BytesIO()
    wb.save(bio)
    return _download(bio.getvalue(), f"{import_id}_errors.xlsx")


def _parse_date(value: str, end_of_day: bool) -> datetime:
    try:
        d = datetime.fromisoformat(value)
    except ValueError:
        raise HTTPException(status_code=400, detail=f"Invalid date '{value[:30]}'. Use YYYY-MM-DD or ISO 8601.")
    if d.tzinfo is None:
        d = d.replace(tzinfo=timezone.utc)
    if end_of_day and len(value) <= 10:
        d = d + timedelta(days=1)  # date-only end bound includes the whole day (exclusive next midnight)
    return d


@router.get(
    "/products/export",
    summary="Export filtered products catalog to Excel (.xlsx)",
    dependencies=[Depends(require_feature("excel_export")), Depends(require_permission("catalog:read"))],
)
async def export_products(
    category_id: Optional[str] = Query(None, max_length=64),
    is_active: Optional[bool] = None,
    search: Optional[str] = Query(None, max_length=100),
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
        safe = re.escape(search)
        query["$or"] = [{f: {"$regex": safe, "$options": "i"}} for f in ("name_en", "sku", "barcode")]
    products = [p async for p in db.products.find(query).sort("created_at", -1).limit(MAX_EXPORT_ROWS + 1)]
    if len(products) > MAX_EXPORT_ROWS:
        raise HTTPException(status_code=400, detail=f"Too many rows to export (max {MAX_EXPORT_ROWS}). Narrow your filters.")
    return _download(export_products_to_excel(products), f"products_catalog_{datetime.now(timezone.utc).strftime('%Y%m%d_%H%M%S')}.xlsx")


@router.get(
    "/invoices/export",
    summary="Export filtered invoices ledger to Excel (.xlsx)",
    dependencies=[Depends(require_feature("excel_export")), Depends(require_permission("billing:read"))],
)
async def export_invoices(
    start_date: Optional[str] = Query(None, max_length=40),
    end_date: Optional[str] = Query(None, max_length=40),
    payment_method: Optional[str] = Query(None, max_length=20),
    payment_status: Optional[str] = Query(None, max_length=20),
    status: Optional[str] = Query(None, max_length=20),
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    from app.services.authz import allowed_branch_ids

    query: Dict[str, Any] = {"tenant_id": tenant_id}
    allowed = allowed_branch_ids(current_user)
    if allowed is not None:  # branch-restricted staff export only their branches
        query["branch_id"] = {"$in": allowed}
    if payment_method:
        query["payment_method"] = payment_method.upper()
    if payment_status:
        query["payment_status"] = payment_status.upper()
    if status:
        query["status"] = status.upper()
    date_filter: Dict[str, Any] = {}
    if start_date:
        date_filter["$gte"] = _parse_date(start_date, False)
    if end_date:
        date_filter["$lt" if len(end_date) <= 10 else "$lte"] = _parse_date(end_date, True)
    if date_filter:
        query["created_at"] = date_filter
    invoices = [i async for i in db.invoices.find(query).sort("created_at", -1).limit(MAX_EXPORT_ROWS + 1)]
    if len(invoices) > MAX_EXPORT_ROWS:
        raise HTTPException(status_code=400, detail=f"Too many rows to export (max {MAX_EXPORT_ROWS}). Narrow your filters.")
    invoices = [fc.decrypt_invoice_pii(i) for i in invoices]  # customer PII is encrypted at rest
    return _download(export_invoices_to_excel(invoices), f"invoices_ledger_{datetime.now(timezone.utc).strftime('%Y%m%d_%H%M%S')}.xlsx")
