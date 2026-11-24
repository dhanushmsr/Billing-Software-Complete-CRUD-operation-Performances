"""
Invoice payment ledger: append-only PAYMENT / REFUND entries. An invoice's paid amount and payment status are
always DERIVED from its ledger, so partial payments, refunds, gateway captures and corrections cannot drift apart.
"""
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, Optional, Tuple

from pymongo.errors import DuplicateKeyError


def derive_status(total: int, net_paid: int, had_refund: bool, current: str = "PENDING") -> str:
    if current == "FAILED" and net_paid <= 0:
        return "FAILED"
    if net_paid <= 0:
        return "REFUNDED" if had_refund else "PENDING"
    if net_paid >= total:
        return "PAID"
    return "PARTIAL"


async def totals(db, tenant_id: str, invoice_id: str) -> Tuple[int, int, int]:
    """Returns (net_paid, total_paid, total_refunded) from the ledger."""
    paid = refunded = 0
    async for e in db.invoice_payments.find({"tenant_id": tenant_id, "invoice_id": invoice_id}):
        if e["amount_cents"] >= 0:
            paid += e["amount_cents"]
        else:
            refunded += -e["amount_cents"]
    return paid - refunded, paid, refunded


async def add_entry(
    db, *, tenant_id: str, invoice: Dict[str, Any], amount_cents: int, kind: str, method: str, user_id: str,
    reference: str = "", reason: str = "", idempotency_key: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    """Appends an entry (positive for PAYMENT, stored negative for REFUND). Returns None if the key was already used."""
    entry = {
        "entry_id": f"pe-{uuid.uuid4().hex[:12]}", "tenant_id": tenant_id, "invoice_id": invoice["invoice_id"],
        "branch_id": invoice.get("branch_id", ""), "kind": kind, "amount_cents": amount_cents if kind == "PAYMENT" else -amount_cents,
        "method": method, "reference": reference[:100], "reason": reason[:300], "user_id": user_id,
        "created_at": datetime.now(timezone.utc),
    }
    if idempotency_key:
        entry["idempotency_key"] = idempotency_key
    try:
        await db.invoice_payments.insert_one(dict(entry))
    except DuplicateKeyError:
        return None
    return entry


async def remove_entry(db, tenant_id: str, entry_id: str) -> None:
    """Only used to undo an entry that this same request just wrote and then found to be invalid (race loser)."""
    await db.invoice_payments.delete_one({"tenant_id": tenant_id, "entry_id": entry_id})


async def apply_to_invoice(db, tenant_id: str, invoice_id: str, extra_set: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    """Recomputes paid amount and status from the ledger and stores them on the invoice."""
    inv = await db.invoices.find_one({"invoice_id": invoice_id, "tenant_id": tenant_id})
    net, _paid, refunded = await totals(db, tenant_id, invoice_id)
    status = derive_status(int(inv["total_cents"]), net, refunded > 0, inv.get("payment_status", "PENDING"))
    update = {"paid_cents": max(0, net), "payment_status": status, "updated_at": datetime.now(timezone.utc), **(extra_set or {})}
    if inv.get("status") in ("RETURNED", "VOIDED"):
        update["refund_due_cents"] = max(0, net)
    return await db.invoices.find_one_and_update({"invoice_id": invoice_id, "tenant_id": tenant_id}, {"$set": update}, return_document=True)


async def ensure_ledger(db, tenant_id: str, invoice: Dict[str, Any]) -> None:
    """
    Invoices created before the ledger existed carry only paid_cents. The first time one is touched, that amount is
    written as an explicit opening PAYMENT entry (idempotent), so ledger and invoice agree from then on.
    """
    if int(invoice.get("paid_cents", 0)) <= 0 or invoice.get("payment_status") not in ("PAID", "PARTIAL"):
        return
    if await db.invoice_payments.find_one({"tenant_id": tenant_id, "invoice_id": invoice["invoice_id"]}, {"_id": 1}):
        return
    amount = min(int(invoice["paid_cents"]), int(invoice["total_cents"]))
    await add_entry(db, tenant_id=tenant_id, invoice=invoice, amount_cents=amount, kind="PAYMENT",
                    method=invoice.get("payment_method", "CASH"), user_id=invoice.get("created_by_user_id", ""),
                    reference="opening balance (pre-ledger invoice)", idempotency_key=f"legacy:{invoice['invoice_id']}")
