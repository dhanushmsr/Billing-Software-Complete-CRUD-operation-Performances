from typing import Dict, Any, Callable
from fastapi import Depends, HTTPException, status
from fastapi.security import OAuth2PasswordBearer
from motor.motor_asyncio import AsyncIOMotorDatabase
import jwt

from app.core.config import settings
from app.core.security import decode_access_token
from app.db.mongodb import get_database

oauth2_scheme = OAuth2PasswordBearer(tokenUrl=f"{settings.API_V1_STR}/auth/login")


async def get_current_user(
    token: str = Depends(oauth2_scheme),
    db: AsyncIOMotorDatabase = Depends(get_database),
) -> Dict[str, Any]:
    """
    Authenticates JWT token, checks server-side token revocation blacklist,
    and retrieves user profile.
    """
    credentials_exception = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Could not validate credentials",
        headers={"WWW-Authenticate": "Bearer"},
    )
    try:
        payload = decode_access_token(token)
        user_id: str = payload.get("sub")
        jti: str = payload.get("jti")
        if user_id is None:
            raise credentials_exception
    except (jwt.PyJWTError, Exception):
        raise credentials_exception

    # 1. Check Server-Side Revocation Blacklist (Logout protection)
    if jti:
        is_revoked = await db.revoked_tokens.find_one({"jti": jti})
        if is_revoked:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Session has been terminated / token revoked. Please log in again.",
                headers={"WWW-Authenticate": "Bearer"},
            )

    user = await db.users.find_one({"user_id": user_id})
    if user is None:
        raise credentials_exception
    if not user.get("is_active", True):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Inactive user account")

    # 2. Check Global Logout Invalidation
    last_logout_all = user.get("last_logout_all_at")
    if last_logout_all:
        token_iat = payload.get("iat")
        if isinstance(token_iat, (int, float)):
            from datetime import timezone
            token_time = datetime.fromtimestamp(token_iat, tz=timezone.utc)
            if token_time < last_logout_all:
                raise HTTPException(
                    status_code=status.HTTP_401_UNAUTHORIZED,
                    detail="All active sessions were logged out. Please log in again.",
                    headers={"WWW-Authenticate": "Bearer"},
                )

    user["current_token_jti"] = jti
    user["token_exp"] = payload.get("exp")
    return user


async def require_super_admin(
    current_user: Dict[str, Any] = Depends(get_current_user),
) -> Dict[str, Any]:
    """Restricts endpoint strictly to Super Admin."""
    if current_user.get("role") != "SUPER_ADMIN":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Access forbidden: Super Admin privileges required",
        )
    return current_user


async def require_vendor_owner(
    current_user: Dict[str, Any] = Depends(get_current_user),
) -> Dict[str, Any]:
    """Restricts endpoint to Vendor Owner or Super Admin."""
    role = current_user.get("role")
    if role not in ["VENDOR_OWNER", "SUPER_ADMIN"]:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Access forbidden: Vendor Owner authority required",
        )
    return current_user


def require_permission(permission: str) -> Callable:
    """Dependency factory verifying granular module permissions, custom roles, and individual overrides."""
    async def permission_checker(
        current_user: Dict[str, Any] = Depends(get_current_user),
    ) -> Dict[str, Any]:
        role = current_user.get("role")
        if role in ["SUPER_ADMIN", "VENDOR_OWNER"]:
            return current_user

        # 1. Check individual user permission overrides (Highest precedence for individual employee)
        overrides = current_user.get("permission_overrides", {})
        if permission in overrides:
            if overrides[permission] is True:
                return current_user
            elif overrides[permission] is False:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=f"Permission denied: Access to '{permission}' has been explicitly revoked for your user account.",
                )

        # 2. Check user's assigned permissions list (including wildcard matching e.g. 'billing:*')
        user_perms = current_user.get("permissions", [])
        perm_prefix = permission.split(":")[0] + ":*" if ":" in permission else ""
        if "*" in user_perms or permission in user_perms or (perm_prefix and perm_prefix in user_perms):
            return current_user

        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Permission denied: Missing '{permission}' entitlement",
        )
    return permission_checker


def require_feature(feature_id: str) -> Callable:
    """Dependency verifying that tenant subscription or customer override entitles feature access."""
    async def feature_checker(
        current_user: Dict[str, Any] = Depends(get_current_user),
        tenant_id: str = Depends(get_tenant_context),
        db: AsyncIOMotorDatabase = Depends(get_database),
    ) -> Dict[str, Any]:
        if current_user.get("role") == "SUPER_ADMIN":
            return current_user

        from app.services.entitlement_service import is_feature_enabled_for_tenant
        allowed = await is_feature_enabled_for_tenant(db, tenant_id, feature_id)
        if not allowed:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail={
                    "code": "FEATURE_NOT_ENTITLED",
                    "feature": feature_id,
                    "message": f"Your current subscription does not include the '{feature_id}' feature. Please upgrade your subscription or contact your administrator.",
                },
            )
        return current_user
    return feature_checker


async def get_tenant_context(
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
) -> str:
    """
    Extracts tenant_id and validates tenant active status.
    Guarantees strict tenant data isolation.
    """
    tenant_id = current_user.get("tenant_id")
    if not tenant_id:
        if current_user.get("role") == "SUPER_ADMIN":
            return "platform"
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No tenant context found for user")

    tenant = await db.tenants.find_one({"tenant_id": tenant_id})
    if not tenant:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Tenant organization not found")
    if tenant.get("status") != "ACTIVE":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Tenant organization is deactivated or suspended")

    return tenant_id


async def check_manager_quota(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    Strictly enforces subscription manager limits on the backend.
    Basic: up to 2 managers, Pro: up to 5, Pro Max: up to 25.
    """
    tenant = await db.tenants.find_one({"tenant_id": tenant_id})
    if not tenant:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Tenant not found")

    plan_id = tenant.get("plan_id", "basic")
    plan = await db.plans.find_one({"plan_id": plan_id})
    if not plan:
        # Fallback to basic plan
        plan = await db.plans.find_one({"plan_id": "basic"})
        max_managers = plan.get("max_managers", 2) if plan else 2
    else:
        max_managers = plan.get("max_managers", 2)

    current_manager_count = await db.users.count_documents({
        "tenant_id": tenant_id,
        "role": "MANAGER",
        "is_active": True,
    })

    if current_manager_count >= max_managers:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail={
                "code": "SUBSCRIPTION_LIMIT_EXCEEDED",
                "message": f"Plan '{plan.get('name', plan_id)}' limit reached: Maximum {max_managers} active manager accounts allowed.",
                "current_count": current_manager_count,
                "max_allowed": max_managers,
                "action": "Please upgrade your subscription plan to add more managers.",
            },
        )
