import uuid
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, status
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_tenant_context, require_vendor_owner
from app.db.mongodb import get_database
from app.schemas.tenant import TenantResponse, TenantUpdate, BranchModel, SettingsUpdate
from pymongo.errors import DuplicateKeyError
from fastapi import Query
from app.services.entitlement_service import get_tenant_entitlements_summary

router = APIRouter()


@router.get("/profile", response_model=TenantResponse)
async def get_tenant_profile(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """Returns business profile for the current tenant."""
    tenant = await db.tenants.find_one({"tenant_id": tenant_id})
    if not tenant:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Tenant profile not found")

    return TenantResponse(
        tenant_id=tenant["tenant_id"],
        business_name=tenant["business_name"],
        legal_name=tenant.get("legal_name", ""),
        logo_url=tenant.get("logo_url", ""),
        email=tenant["email"],
        phone=tenant.get("phone", ""),
        website=tenant.get("website", ""),
        address=tenant.get("address", ""),
        tax_id=tenant.get("tax_id", ""),
        industry_type=tenant.get("industry_type", "general"),
        currency_code=tenant.get("currency_code", "INR"),
        currency_symbol=tenant.get("currency_symbol", "₹"),
        date_format=tenant.get("date_format", "DD/MM/YYYY"),
        timezone=tenant.get("timezone", "Asia/Kolkata"),
        language=tenant.get("language", "en"),
        status=tenant.get("status", "ACTIVE"),
        branches=tenant.get("branches", []),
        plan_id=tenant.get("plan_id", "basic"),
        created_at=tenant["created_at"],
    )


@router.put("/profile", response_model=TenantResponse)
async def update_tenant_profile(
    payload: TenantUpdate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
):
    """Vendor Owner: Updates business profile, tax information, industry modules, and invoice templates."""
    update_data = {k: v for k, v in payload.model_dump().items() if v is not None}
    if not update_data:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No fields provided for update")

    update_data["updated_at"] = datetime.now(timezone.utc)

    result = await db.tenants.find_one_and_update(
        {"tenant_id": tenant_id},
        {"$set": update_data},
        return_document=True,
    )
    if not result:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Tenant profile not found")

    return TenantResponse(
        tenant_id=result["tenant_id"],
        business_name=result["business_name"],
        legal_name=result.get("legal_name", ""),
        logo_url=result.get("logo_url", ""),
        email=result["email"],
        phone=result.get("phone", ""),
        website=result.get("website", ""),
        address=result.get("address", ""),
        tax_id=result.get("tax_id", ""),
        industry_type=result.get("industry_type", "general"),
        currency_code=result.get("currency_code", "INR"),
        currency_symbol=result.get("currency_symbol", "₹"),
        date_format=result.get("date_format", "DD/MM/YYYY"),
        timezone=result.get("timezone", "Asia/Kolkata"),
        language=result.get("language", "en"),
        status=result.get("status", "ACTIVE"),
        branches=result.get("branches", []),
        plan_id=result.get("plan_id", "basic"),
        created_at=result["created_at"],
    )


@router.post("/branches", response_model=BranchModel, status_code=status.HTTP_201_CREATED)
async def create_branch(
    branch_name: str = Query(..., min_length=1, max_length=100),
    address: str = Query("", max_length=300),
    phone: str = Query("", max_length=30),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
):
    """Vendor Owner: Adds a new branch counter/store under the tenant."""
    tenant = await db.tenants.find_one({"tenant_id": tenant_id}) or {}
    plan = await db.plans.find_one({"plan_id": tenant.get("plan_id") or "basic"})
    if not plan:
        raise HTTPException(status_code=503, detail="Your subscription plan could not be determined. Contact support.")
    max_branches = int(plan.get("max_branches", 1))
    if max_branches and len(tenant.get("branches", [])) >= max_branches:
        raise HTTPException(status_code=403, detail={"code": "SUBSCRIPTION_LIMIT_EXCEEDED",
                            "message": f"Plan limit reached: maximum {max_branches} branch(es). Upgrade your plan to add more."})
    branch = BranchModel(
        branch_id=f"br-{uuid.uuid4().hex[:8]}",
        name=branch_name,
        address=address,
        phone=phone,
        is_main=False,
    )

    guard = {"tenant_id": tenant_id}
    if max_branches:
        guard[f"branches.{max_branches - 1}"] = {"$exists": False}  # fails if a concurrent request filled the last slot
    res = await db.tenants.update_one(guard, {"$push": {"branches": branch.model_dump()}})
    if res.matched_count == 0:
        raise HTTPException(status_code=403, detail={"code": "SUBSCRIPTION_LIMIT_EXCEEDED", "message": "Branch limit reached."})
    return branch


@router.get("/subscription")
async def get_tenant_subscription(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """Returns active subscription tier and quota usage for the tenant."""
    sub = await db.subscriptions.find_one({"tenant_id": tenant_id})
    tenant = await db.tenants.find_one({"tenant_id": tenant_id})
    plan_id = tenant.get("plan_id", "basic") if tenant else "basic"
    plan = await db.plans.find_one({"plan_id": plan_id})

    manager_count = await db.users.count_documents({
        "tenant_id": tenant_id,
        "role": "MANAGER",
        "is_active": True,
    })

    return {
        "subscription_id": sub.get("subscription_id") if sub else "sub-active",
        "plan_id": plan_id,
        "plan_name": plan.get("name", "Basic Business") if plan else "Basic Business",
        "status": sub.get("status", "ACTIVE") if sub else "ACTIVE",
        "current_period_end": sub.get("current_period_end") if sub else None,
        "max_managers": plan.get("max_managers", 2) if plan else 2,
        "active_managers_count": manager_count,
        "max_branches": plan.get("max_branches", 1) if plan else 1,
        "features": plan.get("features", []) if plan else [],
    }


@router.get("/me/entitlements")
async def get_my_entitlements(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """Returns the authenticated tenant's resolved feature entitlements and limits."""
    return await get_tenant_entitlements_summary(db, tenant_id)


_DEFAULT_SETTINGS = {
    "inventory_settings": {
        "tracking_mode": "ENABLED", "allow_negative_stock": False, "low_stock_threshold": 10, "auto_out_of_stock": True,
        "low_stock_alerts": True, "purchase_based_updates": True, "return_based_restoration": True,
    },
    "billing_settings": {
        "invoice_prefix": "INV", "invoice_sequence_start": 1, "tax_inclusive_default": True, "allow_cash_discount": True,
        "max_cash_discount_percent": 20, "payment_methods": ["CASH", "UPI", "CARD", "CREDIT"], "grace_period_minutes": 60,
        "require_approval_to_edit_finalized": True, "allow_cancellation_void": True, "return_policy_days": 7,
        "default_payment_terms": "Payment due upon invoice receipt",
    },
    "invoice_settings": {
        "active_template_id": "default", "show_qr": True, "show_barcode": True, "paper_size": "A4",
        "terms_and_conditions": "Goods once sold cannot be returned without original invoice.",
    },
    "security_settings": {"max_active_devices": 5, "session_timeout_minutes": 1440},
}


@router.get("/settings")
async def get_business_settings(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """Persistent business customization settings (defaults are created once, atomically)."""
    now = datetime.now(timezone.utc)
    doc = await db.tenant_settings.find_one_and_update(
        {"tenant_id": tenant_id},
        {"$setOnInsert": {"tenant_id": tenant_id, **_DEFAULT_SETTINGS, "updated_at": now}},
        upsert=True, return_document=True,
    )
    doc.pop("_id", None)
    return doc


@router.put("/settings")
async def update_business_settings(
    payload: SettingsUpdate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_vendor_owner),
):
    """
    Owner: updates validated settings. Each provided key is set individually (partial updates never wipe sibling
    keys) and only known keys with valid values are stored; anything else is rejected (422) or dropped.
    """
    changes = {}
    for section, model in payload.model_dump(exclude_none=True).items():
        for key, value in model.items():
            changes[f"{section}.{key}"] = value
    if not changes:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No valid settings provided")
    now = datetime.now(timezone.utc)
    changes["updated_at"] = now
    # make sure the default document exists first, so a first partial update still has every sibling key
    await db.tenant_settings.find_one_and_update(
        {"tenant_id": tenant_id},
        {"$setOnInsert": {"tenant_id": tenant_id, **_DEFAULT_SETTINGS, "updated_at": now}},
        upsert=True,
    )
    result = await db.tenant_settings.find_one_and_update(
        {"tenant_id": tenant_id},
        {"$set": changes, "$setOnInsert": {"tenant_id": tenant_id}},
        upsert=True, return_document=True,
    )
    from app.services.audit import append as audit_append
    await audit_append(db, "audit_logs", {
        "tenant_id": tenant_id, "user_id": current_user["user_id"], "action": "SETTINGS_CHANGED", "resource": "settings",
        "outcome": "success", "details": "Changed: " + ", ".join(sorted(k for k in changes if k != "updated_at")), "created_at": now,
    })
    result.pop("_id", None)
    return result
