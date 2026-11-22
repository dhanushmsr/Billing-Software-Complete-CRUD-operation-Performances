import uuid
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, status
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_tenant_context, require_vendor_owner
from app.db.mongodb import get_database
from app.schemas.tenant import TenantResponse, TenantUpdate, BranchModel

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
        email=tenant["email"],
        phone=tenant.get("phone", ""),
        address=tenant.get("address", ""),
        tax_id=tenant.get("tax_id", ""),
        industry_type=tenant.get("industry_type", "general"),
        currency_code=tenant.get("currency_code", "INR"),
        currency_symbol=tenant.get("currency_symbol", "₹"),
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
        email=result["email"],
        phone=result.get("phone", ""),
        address=result.get("address", ""),
        tax_id=result.get("tax_id", ""),
        industry_type=result.get("industry_type", "general"),
        currency_code=result.get("currency_code", "INR"),
        currency_symbol=result.get("currency_symbol", "₹"),
        status=result.get("status", "ACTIVE"),
        branches=result.get("branches", []),
        plan_id=result.get("plan_id", "basic"),
        created_at=result["created_at"],
    )


@router.post("/branches", response_model=BranchModel, status_code=status.HTTP_201_CREATED)
async def create_branch(
    branch_name: str,
    address: str = "",
    phone: str = "",
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
):
    """Vendor Owner: Adds a new branch counter/store under the tenant."""
    branch = BranchModel(
        branch_id=f"br-{uuid.uuid4().hex[:8]}",
        name=branch_name,
        address=address,
        phone=phone,
        is_main=False,
    )

    await db.tenants.update_one(
        {"tenant_id": tenant_id},
        {"$push": {"branches": branch.model_dump()}},
    )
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

