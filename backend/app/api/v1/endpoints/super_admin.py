import uuid
from typing import List, Optional
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, status, Query
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import require_super_admin
from app.db.mongodb import get_database
from app.schemas.plan import PlanCreate, PlanUpdate, PlanResponse
from app.schemas.tenant import TenantResponse
from app.schemas.license import LicenseGenerateRequest, LicenseResponse
from app.services.license_service import license_service

router = APIRouter()


@router.get("/vendors", response_model=List[TenantResponse])
async def list_vendors(
    status_filter: Optional[str] = Query(None, alias="status"),
    search: Optional[str] = None,
    limit: int = 50,
    skip: int = 0,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Lists all registered vendor tenants with status and plan details."""
    query = {}
    if status_filter:
        query["status"] = status_filter.upper()
    if search:
        query["$or"] = [
            {"business_name": {"$regex": search, "$options": "i"}},
            {"email": {"$regex": search, "$options": "i"}},
        ]

    cursor = db.tenants.find(query).skip(skip).limit(limit).sort("created_at", -1)
    vendors = []
    async for doc in cursor:
        vendors.append(TenantResponse(
            tenant_id=doc["tenant_id"],
            business_name=doc["business_name"],
            legal_name=doc.get("legal_name", ""),
            email=doc["email"],
            phone=doc.get("phone", ""),
            address=doc.get("address", ""),
            tax_id=doc.get("tax_id", ""),
            industry_type=doc.get("industry_type", "general"),
            currency_code=doc.get("currency_code", "INR"),
            currency_symbol=doc.get("currency_symbol", "₹"),
            status=doc.get("status", "ACTIVE"),
            branches=doc.get("branches", []),
            plan_id=doc.get("plan_id", "basic"),
            created_at=doc["created_at"],
        ))
    return vendors


@router.put("/vendors/{tenant_id}/status")
async def update_vendor_status(
    tenant_id: str,
    new_status: str = Query(..., pattern="^(ACTIVE|INACTIVE|SUSPENDED)$"),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Activates, deactivates, or suspends a vendor tenant."""
    result = await db.tenants.update_one(
        {"tenant_id": tenant_id},
        {"$set": {"status": new_status, "updated_at": datetime.now(timezone.utc)}},
    )
    if result.matched_count == 0:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vendor tenant not found")
    return {"message": f"Tenant {tenant_id} status updated to {new_status}"}


@router.get("/plans", response_model=List[PlanResponse])
async def list_plans(
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Lists all dynamic subscription plans."""
    cursor = db.plans.find().sort("price_cents", 1)
    plans = []
    async for p in cursor:
        plans.append(PlanResponse(**p))
    return plans


@router.post("/plans", response_model=PlanResponse, status_code=status.HTTP_201_CREATED)
async def create_plan(
    payload: PlanCreate,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Creates a new dynamic subscription plan with pricing and manager seat limits."""
    existing = await db.plans.find_one({"plan_id": payload.plan_id.lower()})
    if existing:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Plan ID already exists")

    doc = payload.model_dump()
    doc["plan_id"] = doc["plan_id"].lower()
    doc["created_at"] = datetime.now(timezone.utc)
    doc["updated_at"] = datetime.now(timezone.utc)

    await db.plans.insert_one(doc)
    return PlanResponse(**doc)


@router.put("/plans/{plan_id}", response_model=PlanResponse)
async def update_plan(
    plan_id: str,
    payload: PlanUpdate,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Dynamically changes pricing, manager limits, or feature availability of a plan."""
    update_data = {k: v for k, v in payload.model_dump().items() if v is not None}
    if not update_data:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No fields provided for update")

    update_data["updated_at"] = datetime.now(timezone.utc)

    result = await db.plans.find_one_and_update(
        {"plan_id": plan_id.lower()},
        {"$set": update_data},
        return_document=True,
    )
    if not result:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Plan not found")
    return PlanResponse(**result)


@router.get("/analytics")
async def platform_analytics(
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Aggregates platform vendor count, plan distribution, and recurring revenue."""
    total_vendors = await db.tenants.count_documents({})
    active_vendors = await db.tenants.count_documents({"status": "ACTIVE"})

    pipeline = [
        {"$group": {"_id": "$plan_id", "count": {"$sum": 1}}},
    ]
    plan_distribution = {}
    async for doc in db.tenants.aggregate(pipeline):
        plan_distribution[doc["_id"]] = doc["count"]

    # Compute Monthly Recurring Revenue (MRR)
    plans_cursor = db.plans.find()
    plan_prices = {p["plan_id"]: p.get("price_cents", 0) async for p in plans_cursor}
    mrr_cents = sum(plan_distribution.get(p_id, 0) * price for p_id, price in plan_prices.items())

    return {
        "total_vendors": total_vendors,
        "active_vendors": active_vendors,
        "plan_distribution": plan_distribution,
        "platform_mrr_cents": mrr_cents,
        "platform_mrr_formatted": f"₹{mrr_cents / 100:,.2f}",
    }


# ---------------- Offline Standalone License & Activation Control ----------------

@router.post("/licenses/generate", response_model=LicenseResponse, status_code=status.HTTP_201_CREATED)
async def generate_offline_license(
    payload: LicenseGenerateRequest,
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """
    Super Admin: Generates a cryptographically signed, one-time activation license key
    bound to the client's unique machine fingerprint for the offline .exe application.
    """
    clean_mch = payload.machine_fingerprint.strip().upper()
    license_key = license_service.generate_license_key(clean_mch)

    now = datetime.now(timezone.utc)
    license_id = f"lic-{uuid.uuid4().hex[:12]}"

    license_doc = {
        "license_id": license_id,
        "license_key": license_key,
        "client_name": payload.client_name.strip(),
        "client_phone": payload.client_phone or "",
        "machine_fingerprint": clean_mch,
        "license_type": payload.license_type,
        "status": "ISSUED",
        "notes": payload.notes or "",
        "issued_by_user_id": current_user["user_id"],
        "created_at": now,
        "activated_at": None,
    }

    await db.offline_licenses.insert_one(license_doc)

    # Log audit trail
    await db.audit_logs.insert_one({
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": "platform",
        "user_id": current_user["user_id"],
        "action": "OFFLINE_LICENSE_GENERATED",
        "resource": "licenses",
        "details": f"Generated key for client {payload.client_name} (Machine: {clean_mch})",
        "created_at": now,
    })

    return LicenseResponse(**license_doc)


@router.get("/licenses", response_model=List[LicenseResponse])
async def list_offline_licenses(
    search: Optional[str] = None,
    status_filter: Optional[str] = Query(None, alias="status"),
    limit: int = 50,
    skip: int = 0,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Lists all issued offline standalone licenses and their activation status."""
    query = {}
    if status_filter:
        query["status"] = status_filter.upper()
    if search:
        query["$or"] = [
            {"client_name": {"$regex": search, "$options": "i"}},
            {"client_phone": {"$regex": search, "$options": "i"}},
            {"machine_fingerprint": {"$regex": search, "$options": "i"}},
            {"license_key": {"$regex": search, "$options": "i"}},
        ]

    cursor = db.offline_licenses.find(query).skip(skip).limit(limit).sort("created_at", -1)
    licenses = []
    async for lic in cursor:
        licenses.append(LicenseResponse(**lic))
    return licenses


@router.put("/licenses/{license_id}/revoke", response_model=LicenseResponse)
async def revoke_offline_license(
    license_id: str,
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Super Admin: Revokes an offline standalone license."""
    now = datetime.now(timezone.utc)
    result = await db.offline_licenses.find_one_and_update(
        {"license_id": license_id},
        {"$set": {"status": "REVOKED", "revoked_at": now, "updated_at": now}},
        return_document=True,
    )
    if not result:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="License not found")

    await db.audit_logs.insert_one({
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": "platform",
        "user_id": current_user["user_id"],
        "action": "OFFLINE_LICENSE_REVOKED",
        "resource": "licenses",
        "details": f"Revoked license {result['license_key']} for {result['client_name']}",
        "created_at": now,
    })

    return LicenseResponse(**result)


@router.get("/license-requests")
async def list_license_download_requests(
    limit: int = 50,
    skip: int = 0,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Lists all incoming offline standalone .exe download & key requests."""
    cursor = db.offline_license_requests.find().skip(skip).limit(limit).sort("created_at", -1)
    requests = []
    async for req in cursor:
        req["_id"] = str(req["_id"])
        requests.append(req)
    return requests
