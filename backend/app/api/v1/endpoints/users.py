import uuid
from typing import List
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, status
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_tenant_context, require_vendor_owner, check_manager_quota
from app.core.security import hash_password
from app.db.mongodb import get_database
from app.schemas.user import UserCreate, UserUpdate, UserResponse

router = APIRouter()


@router.get("/", response_model=List[UserResponse])
async def list_tenant_users(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
):
    """Vendor Owner: Lists all manager and cashier accounts in this tenant."""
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
            is_active=u.get("is_active", True),
            created_at=u["created_at"],
        ))
    return users


@router.post("/", response_model=UserResponse, status_code=status.HTTP_201_CREATED)
async def create_tenant_user(
    payload: UserCreate,
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_vendor_owner),
    __: None = Depends(check_manager_quota),  # Strictly enforces dynamic subscription plan quota!
):
    """
    Vendor Owner: Creates a manager or cashier account.
    Subscription quota strictly enforced:
    Basic: max 2 managers, Pro: max 5, Pro Max: max 25.
    """
    role = payload.role.upper()
    if role not in ["MANAGER", "CASHIER"]:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Role must be either MANAGER or CASHIER",
        )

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
        else:
            permissions = ["billing:create", "billing:read", "catalog:read"]

    user_doc = {
        "user_id": user_id,
        "tenant_id": tenant_id,
        "email": payload.email.lower(),
        "full_name": payload.full_name,
        "hashed_password": hash_password(payload.password),
        "role": role,
        "branch_ids": payload.branch_ids,
        "permissions": permissions,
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
    """Vendor Owner: Updates manager/cashier permissions, branch assignment, or active status."""
    update_data = {}
    if payload.full_name is not None:
        update_data["full_name"] = payload.full_name
    if payload.role is not None:
        if payload.role.upper() not in ["MANAGER", "CASHIER"]:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid role")
        update_data["role"] = payload.role.upper()
    if payload.branch_ids is not None:
        update_data["branch_ids"] = payload.branch_ids
    if payload.permissions is not None:
        update_data["permissions"] = payload.permissions
    if payload.is_active is not None:
        update_data["is_active"] = payload.is_active
    if payload.password is not None and len(payload.password) >= 8:
        update_data["hashed_password"] = hash_password(payload.password)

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
        is_active=result.get("is_active", True),
        created_at=result["created_at"],
    )
