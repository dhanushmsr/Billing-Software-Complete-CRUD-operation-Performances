from datetime import datetime, timezone
from typing import Dict, Any, Callable
from fastapi import Depends, HTTPException, Request, status
from fastapi.security import OAuth2PasswordBearer
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.core.config import settings
from app.core.security import decode_access_token
from app.db.mongodb import get_database

oauth2_scheme = OAuth2PasswordBearer(tokenUrl=f"{settings.API_V1_STR}/auth/login")


def _as_utc(value):
    if value is None:
        return None
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


async def get_authenticated_user(
    token: str = Depends(oauth2_scheme),
    db: AsyncIOMotorDatabase = Depends(get_database),
) -> Dict[str, Any]:
    """
    Authenticates the access token (signature, algorithm, expiry, issuer, audience, type),
    checks the server-side revocation list, and loads the CURRENT user from the database.
    Role, tenant and permissions always come from the database record, never from token claims.
    Allowed even while a password change is required (used by the change-password endpoint only).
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
    except Exception:
        raise credentials_exception

    # 1. Server-side revocation (logout)
    if jti and await db.revoked_tokens.find_one({"jti": jti}):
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

    # 2. Tokens issued before a global logout / password change / quarantine are void.
    cutoff = _as_utc(user.get("last_logout_all_at"))
    if cutoff:
        issued_ms = payload.get("iat_ms")
        if not isinstance(issued_ms, int):
            issued_ms = int(payload.get("iat", 0)) * 1000
        if issued_ms <= int(cutoff.timestamp() * 1000):
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="All active sessions were logged out. Please log in again.",
                headers={"WWW-Authenticate": "Bearer"},
            )

    # 3. The session this token belongs to must still be active (logout, reuse detection, admin revoke).
    from app.services.session_service import session_is_active
    sid = payload.get("sid")
    if not sid or not await session_is_active(db, sid, user_id):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Session has ended. Please log in again.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    # 4. Tenant-scoped users may only access the platform while their organization is ACTIVE.
    tenant_id = user.get("tenant_id")
    if tenant_id and user.get("role") != "SUPER_ADMIN":
        tenant = await db.tenants.find_one({"tenant_id": tenant_id})
        if not tenant or tenant.get("status") != "ACTIVE":
            status_val = (tenant.get("status") if tenant else "UNKNOWN")
            if status_val == "PENDING_APPROVAL":
                msg = "Your business account is pending Super Admin approval."
            elif status_val == "REJECTED":
                msg = "Your business registration was rejected by the Super Admin."
            else:
                msg = "Your business organization is suspended or deactivated."
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=msg)

    user["current_session_id"] = sid
    user["current_token_jti"] = jti
    user["token_exp"] = payload.get("exp")
    return user


async def get_current_user(
    user: Dict[str, Any] = Depends(get_authenticated_user),
) -> Dict[str, Any]:
    """Authenticated user whose credentials are not flagged for a mandatory change."""
    if user.get("must_change_password"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail={
                "code": "PASSWORD_CHANGE_REQUIRED",
                "message": "You must change your temporary password before using the platform.",
            },
        )
    if (
        user.get("role") == "SUPER_ADMIN"
        and settings.REQUIRE_SUPER_ADMIN_MFA
        and not user.get("mfa_enabled")
        and not user.get("mfa_exempt", False)
    ):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail={
                "code": "MFA_ENROLLMENT_REQUIRED",
                "message": "Super Admin accounts must enable multi-factor authentication before use.",
            },
        )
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
    role = (current_user.get("role") or "").upper()
    if role not in ["VENDOR_OWNER", "VENDOR_ADMIN", "OWNER", "SUPER_ADMIN"]:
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
        role = (current_user.get("role") or "").upper()
        if role in ["SUPER_ADMIN", "VENDOR_OWNER", "VENDOR_ADMIN", "OWNER"]:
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
    request: Request,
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

    # Lapsed subscription: reads and exports keep working (the customer's data is never locked away), writes stop.
    if request.method not in ("GET", "HEAD", "OPTIONS"):
        from app.services.entitlement_service import subscription_state
        if await subscription_state(db, tenant_id) == "EXPIRED":
            raise HTTPException(
                status_code=402,
                detail={"code": "SUBSCRIPTION_EXPIRED", "message": "Your subscription has expired. Your data is safe and can be viewed and exported; renew to make changes."},
            )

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
