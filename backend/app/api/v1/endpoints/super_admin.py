import secrets
import string
import uuid
from app.services.audit import append as _audit_append
from typing import List, Optional
from datetime import datetime, timezone, timedelta
from fastapi import APIRouter, Body, Depends, HTTPException, status, Query
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import require_super_admin
from app.core.security import hash_password, validate_password_strength
from app.services import audit as audit_service
from app.services import session_service
from app.services.mailer import get_mailer
from app.services.pwned import is_breached
from app.db.mongodb import get_database
from app.schemas.plan import PlanCreate, PlanUpdate, PlanResponse
from app.schemas.tenant import (
    TenantResponse,
    SuperAdminVendorCreate,
    SuperAdminVendorUpdate,
    VendorRejectRequest,
    SuperAdminPasswordResetRequest,
    SuperAdminVendorUserUpdate,
)
from app.schemas.license import LicenseGenerateRequest, LicenseResponse
from app.schemas.feature import (
    FeatureItem,
    FeatureUpdate,
    CustomerOverrideRequest,
    CustomerOverrideResponse,
)
from app.services.license_service import license_service, LicenseSigningError
from app.services.entitlement_service import (
    DEFAULT_FEATURES,
    get_tenant_entitlements_summary,
)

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
        vendors.append(_to_tenant_response(doc))
    return vendors


@router.post("/vendors", status_code=status.HTTP_201_CREATED)
async def create_vendor(
    payload: SuperAdminVendorCreate,
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Super Admin: Onboards a new vendor tenant and primary VENDOR_OWNER account."""
    email_lower = payload.email.strip().lower()
    existing_user = await db.users.find_one({"email": email_lower})
    if existing_user:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="An account with this email already exists",
        )

    plan_key = payload.plan_id.strip().lower()
    plan = await db.plans.find_one({"plan_id": plan_key})
    if not plan:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=f"Plan '{plan_key}' not found")

    generated_temp: Optional[str] = None
    if payload.password:
        pw_problems = validate_password_strength(payload.password)
        if pw_problems:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Password " + "; ".join(pw_problems))
        if await is_breached(payload.password):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="This password has appeared in a known data breach.")
        plain_password = payload.password
    else:
        generated_temp = _generate_temp_password()
        plain_password = generated_temp

    tenant_id = f"tnt-{uuid.uuid4().hex[:12]}"
    user_id = f"usr-{uuid.uuid4().hex[:12]}"
    branch_id = f"br-{uuid.uuid4().hex[:8]}"
    now = datetime.now(timezone.utc)

    tenant_doc = {
        "tenant_id": tenant_id,
        "business_name": payload.business_name.strip(),
        "legal_name": (payload.legal_name or payload.business_name).strip(),
        "email": email_lower,
        "phone": (payload.phone or "").strip(),
        "address": (payload.address or "").strip(),
        "tax_id": (payload.tax_id or "").strip(),
        "industry_type": payload.industry_type or "general",
        "currency_code": "INR",
        "currency_symbol": "₹",
        "status": payload.status,
        "plan_id": plan_key,
        "branches": [
            {
                "branch_id": branch_id,
                "name": "Main Store / Head Office",
                "address": (payload.address or "").strip(),
                "phone": (payload.phone or "").strip(),
                "is_main": True,
            }
        ],
        "created_at": now,
        "updated_at": now,
    }
    await db.tenants.insert_one(tenant_doc)

    owner_user = {
        "user_id": user_id,
        "tenant_id": tenant_id,
        "email": email_lower,
        "full_name": payload.owner_name.strip(),
        "hashed_password": hash_password(plain_password),
        "role": "VENDOR_OWNER",
        "permissions": ["*"],
        "branch_ids": [branch_id],
        "is_active": True,
        "must_change_password": payload.require_change_on_login,
        "created_at": now,
        "updated_at": now,
    }
    await db.users.insert_one(owner_user)

    await db.subscriptions.insert_one({
        "subscription_id": f"sub-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "plan_id": plan_key,
        "status": "ACTIVE",
        "current_period_start": now,
        "auto_renew": True,
        "created_at": now,
        "updated_at": now,
    })

    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "user_id": current_user["user_id"],
        "action": "VENDOR_CREATED_BY_SUPER_ADMIN",
        "resource": "tenants",
        "details": f"Super Admin created vendor '{tenant_doc['business_name']}' ({tenant_id}) for {email_lower}",
        "created_at": now,
    })

    resp = {
        "tenant": TenantResponse(
            tenant_id=tenant_doc["tenant_id"],
            business_name=tenant_doc["business_name"],
            legal_name=tenant_doc["legal_name"],
            email=tenant_doc["email"],
            phone=tenant_doc["phone"],
            address=tenant_doc["address"],
            tax_id=tenant_doc["tax_id"],
            industry_type=tenant_doc["industry_type"],
            currency_code=tenant_doc["currency_code"],
            currency_symbol=tenant_doc["currency_symbol"],
            status=tenant_doc["status"],
            branches=tenant_doc["branches"],
            plan_id=tenant_doc["plan_id"],
            created_at=tenant_doc["created_at"],
        ).model_dump(),
        "user_id": user_id,
        "email": email_lower,
        "must_change_password": payload.require_change_on_login,
    }
    if generated_temp is not None:
        resp["temporary_password"] = generated_temp
    return resp


async def _revoke_tenant_sessions(db: AsyncIOMotorDatabase, tenant_id: str, reason: str) -> None:
    async for u in db.users.find({"tenant_id": tenant_id}, {"user_id": 1}):
        await session_service.revoke_user_sessions(db, u["user_id"], reason)


def _to_tenant_response(doc: dict) -> TenantResponse:
    return TenantResponse(
        tenant_id=doc["tenant_id"],
        business_name=doc["business_name"],
        legal_name=doc.get("legal_name", ""),
        logo_url=doc.get("logo_url", ""),
        email=doc["email"],
        phone=doc.get("phone", ""),
        website=doc.get("website", ""),
        address=doc.get("address", ""),
        tax_id=doc.get("tax_id", ""),
        industry_type=doc.get("industry_type", "general"),
        currency_code=doc.get("currency_code", "INR"),
        currency_symbol=doc.get("currency_symbol", "₹"),
        date_format=doc.get("date_format", "DD/MM/YYYY"),
        timezone=doc.get("timezone", "Asia/Kolkata"),
        language=doc.get("language", "en"),
        status=doc.get("status", "ACTIVE"),
        rejection_reason=doc.get("rejection_reason", "") or "",
        branches=doc.get("branches", []),
        plan_id=doc.get("plan_id", "basic"),
        created_at=doc["created_at"],
    )


@router.put("/vendors/{tenant_id}/status")
async def update_vendor_status(
    tenant_id: str,
    new_status: str = Query(..., pattern="^(ACTIVE|INACTIVE|SUSPENDED|PENDING_APPROVAL|REJECTED)$"),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Super Admin: Activates, approves, rejects, deactivates, or suspends a vendor tenant."""
    now = datetime.now(timezone.utc)
    result = await db.tenants.update_one(
        {"tenant_id": tenant_id},
        {"$set": {"status": new_status, "updated_at": now}},
    )
    if result.matched_count == 0:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vendor tenant not found")
    await db.subscriptions.update_one(
        {"tenant_id": tenant_id},
        {"$set": {"status": new_status, "updated_at": now}},
    )
    if new_status != "ACTIVE":
        await _revoke_tenant_sessions(db, tenant_id, f"TENANT_{new_status}")
    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "user_id": current_user["user_id"],
        "action": "VENDOR_STATUS_UPDATED",
        "resource": "tenants",
        "outcome": "success",
        "details": f"Super Admin changed tenant {tenant_id} status to {new_status}",
        "created_at": now,
    })
    return {"message": f"Tenant {tenant_id} status updated to {new_status}", "status": new_status}


@router.post("/vendors/{tenant_id}/approve", response_model=TenantResponse)
async def approve_vendor(
    tenant_id: str,
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Super Admin: Approves a pending vendor registration so its owner and staff can sign in."""
    now = datetime.now(timezone.utc)
    doc = await db.tenants.find_one_and_update(
        {"tenant_id": tenant_id},
        {
            "$set": {
                "status": "ACTIVE",
                "approved_at": now,
                "approved_by": current_user["user_id"],
                "rejection_reason": "",
                "updated_at": now,
            }
        },
        return_document=True,
    )
    if not doc:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vendor tenant not found")
    await db.subscriptions.update_one(
        {"tenant_id": tenant_id},
        {"$set": {"status": "ACTIVE", "updated_at": now}},
    )
    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "user_id": current_user["user_id"],
        "action": "VENDOR_APPROVED_BY_SUPER_ADMIN",
        "resource": "tenants",
        "outcome": "success",
        "details": f"Super Admin approved vendor '{doc.get('business_name', '')}' ({tenant_id})",
        "created_at": now,
    })
    await get_mailer().send(
        doc["email"],
        "Your Universal Billing account has been approved",
        f"Hello,\n\nYour business account '{doc.get('business_name', '')}' has been approved by the Super Admin. "
        "You can now sign in and start using Universal Billing.\n",
    )
    return _to_tenant_response(doc)


@router.post("/vendors/{tenant_id}/reject", response_model=TenantResponse)
async def reject_vendor(
    tenant_id: str,
    payload: Optional[VendorRejectRequest] = Body(default=None),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Super Admin: Rejects a vendor registration and revokes any active sessions for the tenant."""
    reason = ((payload.reason if payload else "") or "").strip()
    now = datetime.now(timezone.utc)
    doc = await db.tenants.find_one_and_update(
        {"tenant_id": tenant_id},
        {
            "$set": {
                "status": "REJECTED",
                "rejected_at": now,
                "rejected_by": current_user["user_id"],
                "rejection_reason": reason,
                "updated_at": now,
            }
        },
        return_document=True,
    )
    if not doc:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vendor tenant not found")
    await db.subscriptions.update_one(
        {"tenant_id": tenant_id},
        {"$set": {"status": "REJECTED", "updated_at": now}},
    )
    await _revoke_tenant_sessions(db, tenant_id, "TENANT_REJECTED")
    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "user_id": current_user["user_id"],
        "action": "VENDOR_REJECTED_BY_SUPER_ADMIN",
        "resource": "tenants",
        "outcome": "success",
        "details": f"Super Admin rejected vendor '{doc.get('business_name', '')}' ({tenant_id})"
        + (f" — reason: {reason}" if reason else ""),
        "created_at": now,
    })
    email_body = f"Hello,\n\nYour registration for '{doc.get('business_name', '')}' was not approved by the Super Admin."
    if reason:
        email_body += f"\nReason: {reason}"
    await get_mailer().send(doc["email"], "Update on your Universal Billing registration", email_body + "\n")
    return _to_tenant_response(doc)


def _generate_temp_password(length: int = 14) -> str:
    alphabet = string.ascii_letters + string.digits + "!@#$%^&*"
    while True:
        pw = "".join(secrets.choice(alphabet) for _ in range(length))
        if (
            any(c.islower() for c in pw)
            and any(c.isupper() for c in pw)
            and any(c.isdigit() for c in pw)
            and any(c in "!@#$%^&*" for c in pw)
        ):
            return pw


@router.put("/vendors/{tenant_id}", response_model=TenantResponse)
async def update_vendor_profile(
    tenant_id: str,
    payload: SuperAdminVendorUpdate,
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Super Admin: Updates an individual vendor's business profile, subscription plan, or status."""
    update_data = {k: v for k, v in payload.model_dump().items() if v is not None}
    if not update_data:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No fields provided for update")

    if "plan_id" in update_data:
        plan_key = update_data["plan_id"].lower()
        plan = await db.plans.find_one({"plan_id": plan_key})
        if not plan:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=f"Plan '{plan_key}' not found")
        update_data["plan_id"] = plan_key

    if "email" in update_data:
        update_data["email"] = update_data["email"].lower()

    now = datetime.now(timezone.utc)
    update_data["updated_at"] = now

    doc = await db.tenants.find_one_and_update(
        {"tenant_id": tenant_id},
        {"$set": update_data},
        return_document=True,
    )
    if not doc:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vendor tenant not found")

    if "status" in update_data:
        await db.subscriptions.update_one(
            {"tenant_id": tenant_id},
            {"$set": {"status": update_data["status"], "updated_at": now}},
        )
        if update_data["status"] != "ACTIVE":
            await _revoke_tenant_sessions(db, tenant_id, f"TENANT_{update_data['status']}")

    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "user_id": current_user["user_id"],
        "action": "VENDOR_PROFILE_UPDATED",
        "resource": "tenants",
        "details": f"Super Admin updated profile fields {sorted(update_data.keys())} for tenant {tenant_id}",
        "created_at": now,
    })

    return TenantResponse(
        tenant_id=doc["tenant_id"],
        business_name=doc["business_name"],
        legal_name=doc.get("legal_name", ""),
        logo_url=doc.get("logo_url", ""),
        email=doc["email"],
        phone=doc.get("phone", ""),
        website=doc.get("website", ""),
        address=doc.get("address", ""),
        tax_id=doc.get("tax_id", ""),
        industry_type=doc.get("industry_type", "general"),
        currency_code=doc.get("currency_code", "INR"),
        currency_symbol=doc.get("currency_symbol", "₹"),
        date_format=doc.get("date_format", "DD/MM/YYYY"),
        timezone=doc.get("timezone", "Asia/Kolkata"),
        language=doc.get("language", "en"),
        status=doc.get("status", "ACTIVE"),
        branches=doc.get("branches", []),
        plan_id=doc.get("plan_id", "basic"),
        created_at=doc["created_at"],
    )


@router.get("/vendors/{tenant_id}/users")
async def list_vendor_users(
    tenant_id: str,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Lists all user accounts (owner, managers, cashiers, staff) for a vendor tenant."""
    tenant = await db.tenants.find_one({"tenant_id": tenant_id}, {"_id": 1})
    if not tenant:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vendor tenant not found")

    cursor = db.users.find({"tenant_id": tenant_id}).sort("created_at", 1)
    users = []
    async for u in cursor:
        users.append({
            "user_id": u["user_id"],
            "tenant_id": u.get("tenant_id"),
            "email": u["email"],
            "full_name": u.get("full_name", ""),
            "role": u.get("role", "CASHIER"),
            "is_active": u.get("is_active", True),
            "must_change_password": bool(u.get("must_change_password", False)),
            "created_at": u["created_at"],
        })
    return users


@router.put("/vendors/{tenant_id}/users/{user_id}")
async def update_vendor_user_profile(
    tenant_id: str,
    user_id: str,
    payload: SuperAdminVendorUserUpdate,
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Super Admin: Updates an individual vendor user's name, email, or active status."""
    update_data = {k: v for k, v in payload.model_dump().items() if v is not None}
    if not update_data:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No fields provided for update")

    if "email" in update_data:
        new_email = update_data["email"].lower()
        conflict = await db.users.find_one({"email": new_email, "user_id": {"$ne": user_id}})
        if conflict:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Email already belongs to another user")
        update_data["email"] = new_email

    now = datetime.now(timezone.utc)
    update_data["updated_at"] = now

    doc = await db.users.find_one_and_update(
        {"user_id": user_id, "tenant_id": tenant_id},
        {"$set": update_data},
        return_document=True,
    )
    if not doc:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vendor user not found")

    if update_data.get("is_active") is False:
        await session_service.revoke_user_sessions(db, user_id, "DEACTIVATED_BY_SUPER_ADMIN")

    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "user_id": current_user["user_id"],
        "action": "VENDOR_USER_UPDATED",
        "resource": "users",
        "details": f"Super Admin updated user {user_id} fields {sorted(update_data.keys())}",
        "created_at": now,
    })

    return {
        "user_id": doc["user_id"],
        "tenant_id": doc.get("tenant_id"),
        "email": doc["email"],
        "full_name": doc.get("full_name", ""),
        "role": doc.get("role", "CASHIER"),
        "is_active": doc.get("is_active", True),
        "must_change_password": bool(doc.get("must_change_password", False)),
    }


@router.post("/vendors/{tenant_id}/reset-password")
async def reset_vendor_user_password(
    tenant_id: str,
    payload: SuperAdminPasswordResetRequest,
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """
    Super Admin: Resets a vendor user's password directly from the application.
    If user_id is omitted, targets the vendor's primary owner/admin account.
    If new_password is omitted, generates a strong temporary password and returns it once.
    """
    tenant = await db.tenants.find_one({"tenant_id": tenant_id}, {"_id": 1})
    if not tenant:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vendor tenant not found")

    if payload.user_id:
        target = await db.users.find_one({"user_id": payload.user_id, "tenant_id": tenant_id})
    else:
        target = await db.users.find_one({"tenant_id": tenant_id, "role": {"$in": ["VENDOR_OWNER", "VENDOR_ADMIN", "OWNER"]}})
        if not target:
            target = await db.users.find_one({"tenant_id": tenant_id})

    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="No user account found for this vendor")

    generated_temp: Optional[str] = None
    if payload.new_password:
        pw_problems = validate_password_strength(payload.new_password)
        if pw_problems:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Password " + "; ".join(pw_problems))
        if await is_breached(payload.new_password):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="This password has appeared in a known data breach.")
        plain_password = payload.new_password
    else:
        generated_temp = _generate_temp_password()
        plain_password = generated_temp

    now = datetime.now(timezone.utc)
    await db.users.update_one(
        {"user_id": target["user_id"], "tenant_id": tenant_id},
        {
            "$set": {
                "hashed_password": hash_password(plain_password),
                "must_change_password": payload.require_change_on_login,
                "failed_login_attempts": 0,
                "locked_until": None,
                "updated_at": now,
            }
        },
    )
    await session_service.revoke_user_sessions(db, target["user_id"], "ADMIN_PASSWORD_RESET")

    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "user_id": current_user["user_id"],
        "action": "VENDOR_PASSWORD_RESET_BY_SUPER_ADMIN",
        "resource": "users",
        "details": f"Super Admin reset password for {target['email']} ({target['user_id']}) in tenant {tenant_id}",
        "created_at": now,
    })

    resp = {
        "message": f"Password reset successfully for {target['email']}",
        "user_id": target["user_id"],
        "email": target["email"],
        "must_change_password": payload.require_change_on_login,
    }
    if generated_temp is not None:
        resp["temporary_password"] = generated_temp
    return resp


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


@router.delete("/plans/{plan_id}")
async def delete_or_archive_plan(
    plan_id: str,
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Super Admin: Safely deletes or archives a subscription plan."""
    plan_key = plan_id.lower()
    plan = await db.plans.find_one({"plan_id": plan_key})
    if not plan:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Plan not found")

    # Check if active tenants are currently subscribed to this plan
    tenants_using = await db.tenants.count_documents({"plan_id": plan_key})
    now = datetime.now(timezone.utc)

    if tenants_using > 0:
        # Safely archive plan so existing tenants aren't corrupted
        await db.plans.update_one(
            {"plan_id": plan_key},
            {"$set": {"is_active": False, "updated_at": now}},
        )
        await _audit_append(db, "audit_logs", {
            "log_id": f"aud-{uuid.uuid4().hex[:12]}",
            "tenant_id": "platform",
            "user_id": current_user["user_id"],
            "action": "PLAN_ARCHIVED",
            "resource": "plans",
            "details": f"Archived plan {plan_key} ({tenants_using} active tenants still assigned)",
            "created_at": now,
        })
        return {
            "message": f"Plan '{plan_key}' is assigned to {tenants_using} vendor(s) and has been safely archived (deactivated from new subscriptions).",
            "status": "ARCHIVED",
        }

    await db.plans.delete_one({"plan_id": plan_key})
    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": "platform",
        "user_id": current_user["user_id"],
        "action": "PLAN_DELETED",
        "resource": "plans",
        "details": f"Deleted plan {plan_key}",
        "created_at": now,
    })
    return {"message": f"Plan '{plan_key}' deleted successfully", "status": "DELETED"}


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
    now = datetime.now(timezone.utc)
    license_id = f"lic-{uuid.uuid4().hex[:12]}"
    expires_at = now + timedelta(days=365) if payload.license_type == "STANDALONE_1YEAR" else None
    try:
        issued = license_service.issue_license(
            clean_mch,
            license_type="1YEAR" if expires_at else "LIFETIME",
            owner_ref=payload.client_name.strip(),
            expires_at=expires_at,
            license_id=license_id,
        )
    except LicenseSigningError:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="License signing key is not configured on the server.",
        )
    license_key = issued["token"]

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
    await _audit_append(db, "audit_logs", {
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

    await _audit_append(db, "audit_logs", {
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


# ==========================================
# FEATURE REGISTRY & CUSTOMER OVERRIDES
# ==========================================

@router.get("/features", response_model=List[FeatureItem])
async def list_features(
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Lists all modular features in the central feature registry."""
    cursor = db.feature_registry.find().sort("module", 1)
    features = []
    async for doc in cursor:
        doc.pop("_id", None)
        features.append(FeatureItem(**doc))
    if not features:
        # Fallback to defaults
        features = [FeatureItem(**f) for f in DEFAULT_FEATURES]
    return features


@router.post("/features", response_model=FeatureItem, status_code=status.HTTP_201_CREATED)
async def create_feature(
    payload: FeatureItem,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Registers a new modular capability in the central registry."""
    existing = await db.feature_registry.find_one({"feature_id": payload.feature_id})
    if existing:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Feature ID already exists")

    doc = payload.model_dump()
    await db.feature_registry.insert_one(doc)
    doc.pop("_id", None)
    return FeatureItem(**doc)


@router.put("/features/{feature_id}", response_model=FeatureItem)
async def update_feature(
    feature_id: str,
    payload: FeatureUpdate,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Globally enables, disables, or updates feature metadata."""
    update_data = {k: v for k, v in payload.model_dump().items() if v is not None}
    if not update_data:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No fields provided")

    result = await db.feature_registry.find_one_and_update(
        {"feature_id": feature_id},
        {"$set": update_data},
        return_document=True,
    )
    if not result:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Feature not found")
    result.pop("_id", None)
    return FeatureItem(**result)


@router.get("/tenants/{tenant_id}/overrides", response_model=List[CustomerOverrideResponse])
async def list_tenant_overrides(
    tenant_id: str,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Lists customer-specific feature overrides for a tenant."""
    cursor = db.customer_feature_overrides.find({"tenant_id": tenant_id}).sort("created_at", -1)
    overrides = []
    async for doc in cursor:
        doc.pop("_id", None)
        overrides.append(CustomerOverrideResponse(**doc))
    return overrides


@router.post("/tenants/{tenant_id}/overrides", response_model=CustomerOverrideResponse)
async def create_or_update_tenant_override(
    tenant_id: str,
    payload: CustomerOverrideRequest,
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Super Admin: Grants or revokes specific feature entitlements or custom limits for a tenant."""
    tenant = await db.tenants.find_one({"tenant_id": tenant_id})
    if not tenant:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Tenant not found")

    now = datetime.now(timezone.utc)
    override_id = f"ovr-{uuid.uuid4().hex[:10]}"

    doc = {
        "override_id": override_id,
        "tenant_id": tenant_id,
        "feature_id": payload.feature_id,
        "is_enabled": payload.is_enabled,
        "custom_limit": payload.custom_limit,
        "expires_at": payload.expires_at,
        "reason": payload.reason or "Super Admin Administrative Grant",
        "created_at": now,
        "updated_at": now,
    }

    result = await db.customer_feature_overrides.find_one_and_update(
        {"tenant_id": tenant_id, "feature_id": payload.feature_id},
        {"$set": doc},
        upsert=True,
        return_document=True,
    )

    # Record Audit Log
    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "user_id": current_user["user_id"],
        "action": "CUSTOMER_OVERRIDE_UPDATED",
        "resource": "entitlements",
        "details": f"Feature {payload.feature_id} set to enabled={payload.is_enabled} for tenant {tenant_id}. Reason: {payload.reason}",
        "created_at": now,
    })

    result.pop("_id", None)
    return CustomerOverrideResponse(**result)


@router.delete("/tenants/{tenant_id}/overrides/{feature_id}")
async def delete_tenant_override(
    tenant_id: str,
    feature_id: str,
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Super Admin: Removes a customer-specific override, reverting the tenant to their subscription plan default."""
    res = await db.customer_feature_overrides.delete_one({
        "tenant_id": tenant_id,
        "feature_id": feature_id,
    })
    if res.deleted_count == 0:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Override not found")

    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "user_id": current_user["user_id"],
        "action": "CUSTOMER_OVERRIDE_REMOVED",
        "resource": "entitlements",
        "details": f"Removed customer override for {feature_id} on tenant {tenant_id}",
        "created_at": datetime.now(timezone.utc),
    })
    return {"message": f"Override for feature {feature_id} on tenant {tenant_id} deleted"}


@router.get("/tenants/{tenant_id}/entitlements")
async def get_tenant_entitlements(
    tenant_id: str,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Evaluates and returns the active feature entitlements and effective limits for a tenant."""
    return await get_tenant_entitlements_summary(db, tenant_id)


@router.get("/audit-logs")
async def list_audit_logs(
    limit: int = 50,
    skip: int = 0,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Lists platform security and configuration audit logs."""
    cursor = db.audit_logs.find().skip(skip).limit(limit).sort("created_at", -1)
    logs = []
    async for l in cursor:
        l["_id"] = str(l["_id"])
        logs.append(l)
    return logs


@router.get("/devices")
async def list_all_devices(
    limit: int = 50,
    skip: int = 0,
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_super_admin),
):
    """Super Admin: Lists all registered devices across all tenants."""
    cursor = db.devices.find().skip(skip).limit(limit).sort("last_seen_at", -1)
    devices = []
    async for d in cursor:
        d.pop("_id", None)
        devices.append(d)
    return devices


@router.delete("/devices/{device_id}")
async def revoke_platform_device(
    device_id: str,
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Super Admin: Platform-level revocation of a registered device terminal."""
    device = await db.devices.find_one({"device_id": device_id})
    if not device:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Device not found")

    now = datetime.now(timezone.utc)
    await db.devices.update_one(
        {"device_id": device_id},
        {"$set": {"is_active": False, "revoked_at": now}},
    )
    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": device.get("tenant_id", "platform"),
        "user_id": current_user["user_id"],
        "action": "DEVICE_REVOKED_BY_SUPER_ADMIN",
        "resource": "devices",
        "details": f"Revoked terminal {device.get('device_name')} ({device_id})",
        "created_at": now,
    })
    return {"message": "Device access revoked successfully", "device_id": device_id}


@router.get("/audit-logs/verify")
async def verify_audit_chain(
    scope: str = Query("platform", max_length=64, description="'platform' or a tenant id"),
    collection: str = Query("audit_logs", pattern="^(audit_logs|invoice_audit_logs)$"),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """
    Re-computes the hash chain for a scope. `ok=false` means a record was modified, removed or reordered.
    Store `head` somewhere the database operator cannot write (e.g. an off-platform note) to also detect truncation.
    """
    return await audit_service.verify_chain(db, collection, scope)


@router.post("/audit-logs/verify")
async def verify_audit_chain_against_checkpoint(
    checkpoint: dict,
    scope: str = Query("platform", max_length=64),
    collection: str = Query("audit_logs", pattern="^(audit_logs|invoice_audit_logs)$"),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Verifies the chain AND that it has not been shortened/rewritten relative to a previously saved head {seq, hash}."""
    return await audit_service.verify_chain(db, collection, scope, expected_head={"seq": int(checkpoint.get("seq", 0)), "hash": str(checkpoint.get("hash", ""))})


@router.get("/audit-logs/head")
async def audit_chain_head(
    scope: str = Query("platform", max_length=64),
    collection: str = Query("audit_logs", pattern="^(audit_logs|invoice_audit_logs)$"),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_super_admin),
):
    """Current chain head: save it externally as an integrity checkpoint."""
    return await audit_service.head(db, collection, scope)
