"""
Atomic stock operations, invoice numbering and idempotent, immutable stock movements.

Single-document updates in MongoDB are atomic, so stock reservation uses a conditional `$inc`
(`stock_quantity >= qty`) and cannot oversell under concurrency. Multi-document consistency
(stock + invoice + movements) is achieved with ordered steps and compensation, because this
service must also run where multi-document transactions are unavailable. The remaining crash
window is documented in docs/INVENTORY_AND_BILLING_INTEGRITY.md.
"""
import re
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from pymongo.errors import DuplicateKeyError


async def next_invoice_number(db, tenant_id: str) -> str:
    """
    Gap-free-on-success, collision-free numbering: INV-YYYYMM-XXXX from an atomic per-tenant,
    per-month counter. The counter is seeded from existing invoices the first time, so tenants
    that already have numbers continue their sequence.
    """
    now = datetime.now(timezone.utc)
    ym = now.strftime("%Y%m")
    prefix = f"INV-{ym}-"
    counter_id = f"inv:{tenant_id}:{ym}"

    async def bump():
        return await db.counters.find_one_and_update(
            {"_id": counter_id}, {"$inc": {"seq": 1}}, return_document=True
        )

    doc = await bump()
    if doc is None:
        latest = await db.invoices.find(
            {"tenant_id": tenant_id, "invoice_number": {"$regex": "^" + re.escape(prefix)}}
        ).sort("invoice_number", -1).limit(1).to_list(1)
        seed = 0
        if latest:
            try:
                seed = int(latest[0]["invoice_number"].replace(prefix, ""))
            except ValueError:
                seed = 0
        try:
            await db.counters.insert_one({"_id": counter_id, "seq": seed})
        except DuplicateKeyError:
            pass  # another request seeded it first
        doc = await bump()
    return f"{prefix}{int(doc['seq']):04d}"


async def tracking_config(db, tenant_id: str) -> Dict[str, Any]:
    s = (await db.tenant_settings.find_one({"tenant_id": tenant_id}) or {}).get("inventory_settings", {})
    return {
        "mode": str(s.get("tracking_mode", "ENABLED")).upper(),
        "allow_negative": bool(s.get("allow_negative_stock", False)),
        "auto_out_of_stock": bool(s.get("auto_out_of_stock", True)),
    }


def is_tracked(mode: str, product: Optional[Dict[str, Any]]) -> bool:
    """DISABLED: never. ENABLED: every catalog product. SELECTIVE: only products flagged track_inventory."""
    if product is None or mode == "DISABLED":
        return False
    if mode == "SELECTIVE":
        return bool(product.get("track_inventory", True))
    return True


async def reserve_stock(db, tenant_id: str, product_id: str, qty: int, allow_negative: bool) -> bool:
    """Atomically removes `qty`. Returns False (and changes nothing) if stock is insufficient."""
    flt: Dict[str, Any] = {"product_id": product_id, "tenant_id": tenant_id}
    if not allow_negative:
        flt["stock_quantity"] = {"$gte": qty}
    res = await db.products.update_one(flt, {"$inc": {"stock_quantity": -qty}})
    return res.modified_count == 1


async def release_stock(db, tenant_id: str, product_id: str, qty: int) -> None:
    await db.products.update_one({"product_id": product_id, "tenant_id": tenant_id}, {"$inc": {"stock_quantity": qty}})
    # a product that was auto-marked out of stock becomes sellable again
    await db.products.update_one(
        {"product_id": product_id, "tenant_id": tenant_id, "status": "OUT_OF_STOCK", "stock_quantity": {"$gt": 0}},
        {"$set": {"status": "ACTIVE"}},
    )


async def mark_out_of_stock_if_empty(db, tenant_id: str, product_id: str) -> None:
    await db.products.update_one(
        {"product_id": product_id, "tenant_id": tenant_id, "stock_quantity": {"$lte": 0}, "status": {"$ne": "OUT_OF_STOCK"}},
        {"$set": {"status": "OUT_OF_STOCK"}},
    )


async def record_movement(
    db, *, tenant_id: str, product_id: str, delta: int, movement_type: str, reference: str,
    invoice_id: str, user_id: str, branch_id: str = "", notes: str = "", idempotency_ref: Optional[str] = None,
) -> bool:
    """
    Writes an immutable stock movement. With `idempotency_ref`, the same logical movement can only be
    recorded once (unique index); returns False if it already existed.
    """
    doc = {
        "movement_id": f"sm-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "branch_id": branch_id,
        "product_id": product_id,
        "quantity_delta": delta,
        "movement_type": movement_type,
        "reference_id": reference,
        "invoice_id": invoice_id,
        "notes": notes,
        "user_id": user_id,
        "created_at": datetime.now(timezone.utc),
    }
    if idempotency_ref:
        doc["idempotency_ref"] = idempotency_ref
    try:
        await db.stock_movements.insert_one(doc)
        return True
    except DuplicateKeyError:
        return False


async def net_movements_for_invoice(db, tenant_id: str, invoice_number: str) -> Dict[str, int]:
    """
    Net stock effect already applied for an invoice, per product (sales negative, edits/returns positive).
    Reversing exactly this amount is correct whatever tracking mode applied at the time.
    """
    net: Dict[str, int] = {}
    async for m in db.stock_movements.find({"tenant_id": tenant_id, "reference_id": invoice_number}):
        net[m["product_id"]] = net.get(m["product_id"], 0) + int(m.get("quantity_delta", 0))
    return net
