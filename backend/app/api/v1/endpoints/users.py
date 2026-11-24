import uuid
from typing import List
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, status
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_tenant_context, require_vendor_owner, check_manager_quota
from app.core.security import hash_password, validate_password_strength
from app.services.pwned import is_breached
from app.db.mongodb import get_database
from app.schemas.user import (
    UserCreate,
    UserUpdate,
    UserResponse,
    CustomRoleCreate,
    CustomRoleResponse,
    ALL_SYSTEM_PERMISSIONS,
    VALID_ROLES,
)

router = APIRouter()


@router.get("/permissions/catalog")
async def get_permissions_catalog():
    """Returns the master catalog of all 26+ granular application permissions."""
    return ALL_SYSTEM_PERMISSIONS


@router.get("/", response_model=List[UserResponse])
async def list_tenant_users(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
):
    """Vendor Owner: Lists all manager, cashier, and custom staff accounts in this tenant."""
    cursor = db.users.find({"tenant_id": tenant_id}).sort("created_at", -1)
    users = []
    async for u in cursor:
        users.append(UserResponse(
            user_id=u["user_id"],
            tenant_id=u.get("tenant_id"),
            email=u["email"],
            full_name=u["full_name"],
            role=u["role"],
            branch_ids=u.get("branch_ids", []),
            permissions=u.get("permissions", []),
            permission_overrides=u.get("permission_overrides", {}),
            custom_role_id=u.get("custom_role_id"),
            is_active=u.get("is_active", True),
            created_at=u["created_at"],
        ))
    return users



async def _validate_branches(db, tenant_id: str, branch_ids) -> None:
    """Staff can only be assigned to branches that exist in the owner's own business."""
    if not branch_ids:
        return
    tenant = await db.tenants.find_one({"tenant_id": tenant_id}) or {}
    valid = {b.get("branch_id") for b in tenant.get("branches", [])}
    unknown = [b for b in branch_ids if b not in valid]
    if unknown:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Unknown branch id for this business")


@router.post("/", response_model=UserResponse, status_code=status.HTTP_201_CREATED)
async def create_tenant_user(
    payload: UserCreate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
    __: None = Depends(check_manager_quota),  # Strictly enforces dynamic subscription plan quota!
):
    """
    Vendor Owner: Creates a manager, cashier, accountant, inventory staff, or custom role account.
    """
    role = payload.role.upper()
    if role not in VALID_ROLES:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Role must be one of {VALID_ROLES}",
        )

    await _validate_branches(db, tenant_id, payload.branch_ids)
    existing = await db.users.find_one({"email": payload.email.lower()})
    if existing:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="User with this email already exists",
        )

    user_id = f"usr-{uuid.uuid4().hex[:12]}"
    now = datetime.now(timezone.utc)

    # Set default permissions if none specified
    permissions = payload.permissions
    if not permissions:
        if role == "MANAGER":
            permissions = ["catalog:*", "billing:*", "reports:view", "inventory:*"]
        elif role == "CASHIER":
            permissions = ["billing:create", "billing:read", "catalog:read"]
        elif role == "ACCOUNTANT":
            permissions = ["billing:read", "reports:*", "expenses:manage"]
        elif role == "INVENTORY_STAFF":
            permissions = ["catalog:read", "inventory:*"]
        elif role == "CUSTOM" and payload.custom_role_id:
            cr = await db.custom_roles.find_one({"role_id": payload.custom_role_id, "tenant_id": tenant_id})
            permissions = cr.get("permissions", []) if cr else []

    pw_problems = validate_password_strength(payload.password)
    if pw_problems:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Password " + "; ".join(pw_problems))

    if await is_breached(payload.password):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="This password has appeared in a known data breach.")

    user_doc = {
        "user_id": user_id,
        "tenant_id": tenant_id,
        "email": payload.email.lower(),
        "full_name": payload.full_name,
        "hashed_password": hash_password(payload.password),
        "role": role,
        "branch_ids": payload.branch_ids,
        "permissions": permissions,
        "permission_overrides": payload.permission_overrides or {},
        "custom_role_id": payload.custom_role_id,
        "is_active": True,
        "created_at": now,
        "updated_at": now,
    }

    await db.users.insert_one(user_doc)

    return UserResponse(
        user_id=user_id,
        tenant_id=tenant_id,
        email=user_doc["email"],
        full_name=user_doc["full_name"],
        role=user_doc["role"],
        branch_ids=user_doc["branch_ids"],
        permissions=user_doc["permissions"],
        permission_overrides=user_doc["permission_overrides"],
        custom_role_id=user_doc["custom_role_id"],
        is_active=True,
        created_at=now,
    )


@router.put("/{user_id}", response_model=UserResponse)
async def update_tenant_user(
    user_id: str,
    payload: UserUpdate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
):
    """Vendor Owner: Updates manager/cashier permissions, individual overrides, branch assignment, or active status."""
    update_data = {}
    if payload.full_name is not None:
        update_data["full_name"] = payload.full_name
    if payload.role is not None:
        if payload.role.upper() not in VALID_ROLES:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid role")
        update_data["role"] = payload.role.upper()
    if payload.branch_ids is not None:
        await _validate_branches(db, tenant_id, payload.branch_ids)
        update_data["branch_ids"] = payload.branch_ids
    if payload.permissions is not None:
        update_data["permissions"] = payload.permissions
    if payload.permission_overrides is not None:
        update_data["permission_overrides"] = payload.permission_overrides
    if payload.custom_role_id is not None:
        update_data["custom_role_id"] = payload.custom_role_id
    if payload.is_active is not None:
        update_data["is_active"] = payload.is_active
    if payload.password is not None:
        pw_problems = validate_password_strength(payload.password)
        if pw_problems:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Password " + "; ".join(pw_problems))
        if await is_breached(payload.password):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="This password has appeared in a known data breach.")
        update_data["hashed_password"] = hash_password(payload.password)
        update_data["password_changed_at"] = datetime.now(timezone.utc)
        update_data["last_logout_all_at"] = datetime.now(timezone.utc)  # end that user's existing sessions

    if not update_data:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No fields to update")

    update_data["updated_at"] = datetime.now(timezone.utc)

    result = await db.users.find_one_and_update(
        {"user_id": user_id, "tenant_id": tenant_id},
        {"$set": update_data},
        return_document=True,
    )
    if not result:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="User not found in tenant")

    return UserResponse(
        user_id=result["user_id"],
        tenant_id=result.get("tenant_id"),
        email=result["email"],
        full_name=result["full_name"],
        role=result["role"],
        branch_ids=result.get("branch_ids", []),
        permissions=result.get("permissions", []),
        permission_overrides=result.get("permission_overrides", {}),
        custom_role_id=result.get("custom_role_id"),
        is_active=result.get("is_active", True),
        created_at=result["created_at"],
    )


# ==========================================
# CUSTOM ROLES MANAGEMENT
# ==========================================

@router.get("/roles", response_model=List[CustomRoleResponse])
async def list_custom_roles(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
):
    """Vendor Owner: Lists all custom roles created for this tenant."""
    cursor = db.custom_roles.find({"tenant_id": tenant_id}).sort("created_at", 1)
    roles = []
    async for r in cursor:
        roles.append(CustomRoleResponse(
            role_id=r["role_id"],
            tenant_id=r["tenant_id"],
            name=r["name"],
            description=r.get("description", ""),
            permissions=r.get("permissions", []),
            created_at=r["created_at"],
        ))
    return roles


@router.post("/roles", response_model=CustomRoleResponse, status_code=status.HTTP_201_CREATED)
async def create_custom_role(
    payload: CustomRoleCreate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
):
    """Vendor Owner: Creates a new custom role with a specific permission set."""
    role_id = f"role-{uuid.uuid4().hex[:8]}"
    now = datetime.now(timezone.utc)
    doc = {
        "role_id": role_id,
        "tenant_id": tenant_id,
        "name": payload.name,
        "description": payload.description or "",
        "permissions": payload.permissions,
        "created_at": now,
        "updated_at": now,
    }
    await db.custom_roles.insert_one(doc)
    return CustomRoleResponse(**doc)


@router.delete("/roles/{role_id}")
async def delete_custom_role(
    role_id: str,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
):
    """Vendor Owner: Deletes a custom role."""
    res = await db.custom_roles.delete_one({"role_id": role_id, "tenant_id": tenant_id})
    if res.deleted_count == 0:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Role not found")
    return {"message": "Custom role deleted successfully"}
