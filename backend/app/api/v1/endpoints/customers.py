"""Customers with encrypted personal data and ledger-derived balances."""
import re
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, status
from motor.motor_asyncio import AsyncIOMotorDatabase
from pydantic import BaseModel, Field, field_validator

from app.api.deps import get_tenant_context, require_permission
from app.core import field_crypto as fc
from app.db.mongodb import get_database
from app.services.audit import append as audit_append

router = APIRouter()

_BAD = re.compile(r"[<>]")


class CustomerIn(BaseModel):
    name: str = Field(..., min_length=1, max_length=200)
    phone: Optional[str] = Field("", max_length=30)
    email: Optional[str] = Field("", max_length=254)
    address: Optional[str] = Field("", max_length=500)
    tax_id: Optional[str] = Field("", max_length=30)
    credit_limit_cents: int = Field(0, ge=0, le=10**12)
    notes: Optional[str] = Field("", max_length=500)

    @field_validator("name", "notes", "address")
    @classmethod
    def _no_markup(cls, v):
        if v and _BAD.search(v):
            raise ValueError("must not contain < or >")
        return v

    @field_validator("email")
    @classmethod
    def _email(cls, v):
        if v and not re.match(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", v):
            raise ValueError("invalid email")
        return v


class CustomerUpdate(BaseModel):
    name: Optional[str] = Field(None, min_length=1, max_length=200)
    phone: Optional[str] = Field(None, max_length=30)
    email: Optional[str] = Field(None, max_length=254)
    address: Optional[str] = Field(None, max_length=500)
    tax_id: Optional[str] = Field(None, max_length=30)
    credit_limit_cents: Optional[int] = Field(None, ge=0, le=10**12)
    notes: Optional[str] = Field(None, max_length=500)
    is_active: Optional[bool] = None

    @field_validator("name", "notes", "address")
    @classmethod
    def _no_markup(cls, v):
        if v and _BAD.search(v):
            raise ValueError("must not contain < or >")
        return v


async def _balances(db, tenant_id: str, customer_ids: List[str]) -> Dict[str, int]:
    """Outstanding = sum of (total - paid) over the customer's ISSUED, unpaid invoices. Derived, never stored."""
    out = {cid: 0 for cid in customer_ids}
    async for inv in db.invoices.find({"tenant_id": tenant_id, "customer_id": {"$in": customer_ids}, "status": "ISSUED",
                                       "payment_status": {"$in": ["PENDING", "PARTIAL"]}},
                                      {"customer_id": 1, "total_cents": 1, "paid_cents": 1}):
        out[inv["customer_id"]] += max(0, int(inv["total_cents"]) - int(inv.get("paid_cents", 0)))
    return out


def _public(doc: Dict[str, Any], balance: Optional[int] = None) -> Dict[str, Any]:
    d = fc.decrypt_customer(doc)
    for k in ("_id", "phone_idx", "email_idx"):
        d.pop(k, None)
    if balance is not None:
        d["outstanding_cents"] = balance
        d["over_credit_limit"] = bool(d.get("credit_limit_cents") and balance > d["credit_limit_cents"])
    return d


@router.post("", status_code=status.HTTP_201_CREATED)
async def create_customer(
    payload: CustomerIn,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:create")),
):
    now = datetime.now(timezone.utc)
    cid = f"cus-{uuid.uuid4().hex[:12]}"
    phone_idx = fc.blind_index("phone", payload.phone)
    if phone_idx and await db.customers.find_one({"tenant_id": tenant_id, "phone_idx": phone_idx, "is_active": True}, {"_id": 1}):
        raise HTTPException(status_code=400, detail="A customer with this phone number already exists")
    doc = fc.encrypt_customer({
        "customer_id": cid, "tenant_id": tenant_id, "name": payload.name.strip(), "phone": payload.phone or "",
        "email": payload.email or "", "address": payload.address or "", "tax_id": payload.tax_id or "",
        "credit_limit_cents": payload.credit_limit_cents, "notes": payload.notes or "", "is_active": True,
        "created_by_user_id": current_user["user_id"], "created_at": now, "updated_at": now,
    })
    await db.customers.insert_one(dict(doc))
    return _public(doc, 0)


@router.get("")
async def list_customers(
    search: Optional[str] = Query(None, max_length=100),
    limit: int = Query(50, ge=1, le=100),
    skip: int = Query(0, ge=0, le=100_000),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("billing:read")),
):
    """Name search is a case-insensitive substring; phone/email are exact matches (they are encrypted at rest)."""
    q: Dict[str, Any] = {"tenant_id": tenant_id, "is_active": True}
    if search:
        terms: List[Dict[str, Any]] = [{"name": {"$regex": re.escape(search), "$options": "i"}}]
        for kind, field in (("phone", "phone_idx"), ("email", "email_idx")):
            if kind == "phone" and len(re.sub(r"\D", "", search)) < 6:
                continue
            if kind == "email" and "@" not in search:
                continue
            idx = fc.blind_index(kind, search)
            if idx:
                terms.append({field: idx})
        q["$or"] = terms
    docs = [d async for d in db.customers.find(q).sort("name", 1).skip(skip).limit(limit)]
    bal = await _balances(db, tenant_id, [d["customer_id"] for d in docs])
    return [_public(d, bal[d["customer_id"]]) for d in docs]


@router.get("/{customer_id}")
async def get_customer(
    customer_id: str,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("billing:read")),
):
    doc = await db.customers.find_one({"customer_id": customer_id, "tenant_id": tenant_id})
    if not doc:
        raise HTTPException(status_code=404, detail="Customer not found")
    return _public(doc, (await _balances(db, tenant_id, [customer_id]))[customer_id])


@router.get("/{customer_id}/balance")
async def customer_balance(
    customer_id: str,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("billing:read")),
):
    doc = await db.customers.find_one({"customer_id": customer_id, "tenant_id": tenant_id})
    if not doc:
        raise HTTPException(status_code=404, detail="Customer not found")
    bal = (await _balances(db, tenant_id, [customer_id]))[customer_id]
    unpaid = []
    async for inv in db.invoices.find({"tenant_id": tenant_id, "customer_id": customer_id, "status": "ISSUED",
                                       "payment_status": {"$in": ["PENDING", "PARTIAL"]}}).sort("created_at", 1).limit(200):
        unpaid.append({"invoice_id": inv["invoice_id"], "invoice_number": inv["invoice_number"], "total_cents": inv["total_cents"],
                       "paid_cents": inv.get("paid_cents", 0), "balance_cents": int(inv["total_cents"]) - int(inv.get("paid_cents", 0)),
                       "created_at": inv["created_at"]})
    limit = int(doc.get("credit_limit_cents", 0))
    return {"customer_id": customer_id, "outstanding_cents": bal, "credit_limit_cents": limit,
            "over_credit_limit": bool(limit and bal > limit), "unpaid_invoices": unpaid}


@router.put("/{customer_id}")
async def update_customer(
    customer_id: str,
    payload: CustomerUpdate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("billing:create")),
):
    doc = await db.customers.find_one({"customer_id": customer_id, "tenant_id": tenant_id})
    if not doc:
        raise HTTPException(status_code=404, detail="Customer not found")
    plain = fc.decrypt_customer(doc)
    changes = payload.model_dump(exclude_none=True)
    if not changes:
        raise HTTPException(status_code=400, detail="No fields to update")
    plain.update(changes)
    if "phone" in changes:
        idx = fc.blind_index("phone", plain["phone"])
        if idx and await db.customers.find_one({"tenant_id": tenant_id, "phone_idx": idx, "is_active": True, "customer_id": {"$ne": customer_id}}, {"_id": 1}):
            raise HTTPException(status_code=400, detail="A customer with this phone number already exists")
    plain["updated_at"] = datetime.now(timezone.utc)
    enc = fc.encrypt_customer(plain)
    enc.pop("_id", None)
    await db.customers.replace_one({"customer_id": customer_id, "tenant_id": tenant_id}, enc)
    await audit_append(db, "audit_logs", {
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "CUSTOMER_UPDATED", "resource": "customers",
        "outcome": "success", "details": "Changed: " + ", ".join(sorted(changes)), "created_at": plain["updated_at"],
    })
    return _public(enc, (await _balances(db, tenant_id, [customer_id]))[customer_id])
