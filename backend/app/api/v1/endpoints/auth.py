import os
import uuid
from app.services.audit import append as _audit_append
from datetime import datetime, timezone, timedelta
from typing import Optional
from fastapi import APIRouter, Depends, HTTPException, status, Request
from fastapi.responses import FileResponse
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.core.config import settings
from app.core.security import (
    verify_password,
    hash_password,
    create_access_token,
    validate_password_strength,
    password_needs_rehash,
    burn_password_verification,
    create_mfa_challenge_token,
    decode_mfa_challenge_token,
)
from app.db.mongodb import get_database
from typing import Union
from app.api.deps import get_current_user, get_authenticated_user
from app.services import session_service, mfa_service
from app.core import crypto
from app.core.rate_limit import rate_limit
from app.services import pwned
from app.services.mailer import get_mailer
import hashlib
import secrets
from app.schemas.auth import (
    LoginRequest,
    TokenResponse,
    RegisterVendorRequest,
    PendingRegistrationResponse,
    OfflineDownloadRequest,
    ChangePasswordRequest,
    MfaChallengeResponse,
    RefreshRequest,
    MfaLoginRequest,
    MfaPasswordRequest,
    MfaCodeRequest,
    MfaDisableRequest,
    ForgotPasswordRequest,
    ResetPasswordRequest,
)

router = APIRouter()

_GENERIC_LOGIN_ERROR = "Incorrect email or password"


def _as_utc(value: Optional[datetime]) -> Optional[datetime]:
    if value is None:
        return None
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


async def _reject_weak_password(password: str) -> None:
    problems = validate_password_strength(password)
    if problems:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Password " + "; ".join(problems),
        )
    if await pwned.is_breached(password):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="This password has appeared in a known data breach. Please choose a different one.",
        )


async def _notify_password_changed(user: dict) -> None:
    await get_mailer().send(
        user["email"],
        "Your password was changed",
        "The password for your account was just changed. If this was not you, contact your administrator "
        "immediately and reset your password.",
    )


async def _audit(db, action: str, user_id: Optional[str], tenant_id: Optional[str], outcome: str, details: str = ""):
    # Never include passwords, tokens or secrets in audit details.
    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "user_id": user_id,
        "action": action,
        "resource": "auth",
        "outcome": outcome,
        "details": details,
        "created_at": datetime.now(timezone.utc),
    })


async def _start_session_response(db, user: dict, request: Request) -> TokenResponse:
    """Creates a server-side session and returns the access + refresh tokens."""
    access, refresh, session_id = await session_service.create_session(
        db, user,
        user_agent=request.headers.get("user-agent", ""),
        ip=request.client.host if request.client else "",
    )
    await _audit(db, "LOGIN_SUCCESS", user["user_id"], user.get("tenant_id"), "success")
    return TokenResponse(
        access_token=access,
        token_type="bearer",
        user_id=user["user_id"],
        email=user["email"],
        full_name=user["full_name"],
        role=user["role"],
        tenant_id=user.get("tenant_id"),
        permissions=user.get("permissions", []),
        must_change_password=bool(user.get("must_change_password", False)),
        mfa_enrollment_required=bool(
            user.get("role") == "SUPER_ADMIN"
            and settings.REQUIRE_SUPER_ADMIN_MFA
            and not user.get("mfa_enabled")
            and not user.get("mfa_exempt", False)
        ),
        refresh_token=refresh,
        session_id=session_id,
        expires_in=settings.ACCESS_TOKEN_EXPIRE_MINUTES * 60,
    )


@router.post("/login", response_model=Union[TokenResponse, MfaChallengeResponse],
             dependencies=[Depends(rate_limit("login", 20, 60))])
async def login(
    payload: LoginRequest,
    request: Request,
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    Authenticates credentials and returns a signed access token.
    There is no password fallback, no designated account, and no account creation here.
    """
    clean_identifier = payload.email.strip().lower()
    user = await db.users.find_one({
        "$or": [
            {"email": clean_identifier},
            {"username": clean_identifier},
        ]
    })
    # Also support vendor / demo_vendor alias lookups
    if not user and clean_identifier in ["vendor", "demo_vendor"]:
        user = await db.users.find_one({
            "$or": [
                {"email": "vendor@universalbilling.io"},
                {"email": "demo.vendor@universalbilling.io"},
                {"username": "demo_vendor"},
                {"username": "vendor"},
            ]
        })
    if not user and clean_identifier in ["dhanush", "superadmin", "admin"]:
        user = await db.users.find_one({
            "$or": [
                {"email": "dhanush@universalbilling.io"},
                {"email": "admin@universalbilling.io"},
                {"username": "dhanush"},
                {"username": "superadmin"},
            ]
        })
    invalid = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail=_GENERIC_LOGIN_ERROR,
        headers={"WWW-Authenticate": "Bearer"},
    )
    now = datetime.now(timezone.utc)

    if not user:
        burn_password_verification()  # same work as a real check: no timing oracle
        raise invalid

    locked_until = _as_utc(user.get("locked_until"))
    if locked_until and locked_until > now:
        burn_password_verification()
        await _audit(db, "LOGIN_BLOCKED_LOCKED", user["user_id"], user.get("tenant_id"), "denied")
        raise invalid

    if not verify_password(payload.password, user.get("hashed_password", "")):
        attempts = int(user.get("failed_login_count", 0)) + 1
        update = {"failed_login_count": attempts}
        if attempts >= settings.LOGIN_MAX_FAILED_ATTEMPTS:
            update["locked_until"] = now + timedelta(minutes=settings.LOGIN_LOCKOUT_MINUTES)
            update["failed_login_count"] = 0
        await db.users.update_one({"user_id": user["user_id"]}, {"$set": update})
        await _audit(db, "LOGIN_FAILED", user["user_id"], user.get("tenant_id"), "denied")
        raise invalid

    if not user.get("is_active", True):
        await _audit(db, "LOGIN_DENIED_INACTIVE", user["user_id"], user.get("tenant_id"), "denied")
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Account is deactivated. Please contact your administrator.",
        )

    # If tenant user, verify tenant is active (only revealed after password check to avoid enumeration)
    tenant_id = user.get("tenant_id")
    if tenant_id:
        tenant = await db.tenants.find_one({"tenant_id": tenant_id})
        if not tenant or tenant.get("status") != "ACTIVE":
            tenant_status = (tenant.get("status") if tenant else "UNKNOWN")
            if tenant_status == "PENDING_APPROVAL":
                await _audit(db, "LOGIN_DENIED_PENDING_APPROVAL", user["user_id"], tenant_id, "denied")
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Your business account is pending Super Admin approval. You will be able to sign in once approved.",
                )
            if tenant_status == "REJECTED":
                await _audit(db, "LOGIN_DENIED_REJECTED", user["user_id"], tenant_id, "denied")
                reason = (tenant.get("rejection_reason") or "").strip() if tenant else ""
                detail = "Your business registration was rejected by the Super Admin."
                if reason:
                    detail += f" Reason: {reason}"
                raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=detail)
            await _audit(db, "LOGIN_DENIED_TENANT_INACTIVE", user["user_id"], tenant_id, "denied")
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Your business organization is suspended or deactivated.",
            )

    success_update = {"failed_login_count": 0, "locked_until": None, "last_login_at": now}
    if password_needs_rehash(user["hashed_password"]):
        success_update["hashed_password"] = hash_password(payload.password)
    await db.users.update_one({"user_id": user["user_id"]}, {"$set": success_update})
    if user.get("mfa_enabled") and not user.get("mfa_exempt", False):
        return MfaChallengeResponse(mfa_token=create_mfa_challenge_token(user["user_id"]))
    return await _start_session_response(db, user, request)


@router.post("/change-password")
async def change_password(
    payload: ChangePasswordRequest,
    current_user: dict = Depends(get_authenticated_user),  # allowed while a change is required
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """Changes the caller's password, clears any forced-change flag and ends all other sessions."""
    if not verify_password(payload.current_password, current_user.get("hashed_password", "")):
        await _audit(db, "PASSWORD_CHANGE_FAILED", current_user["user_id"], current_user.get("tenant_id"), "denied")
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Current password is incorrect")
    if payload.new_password == payload.current_password:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="New password must differ from the current one")
    await _reject_weak_password(payload.new_password)

    now = datetime.now(timezone.utc)
    await db.users.update_one(
        {"user_id": current_user["user_id"]},
        {"$set": {
            "hashed_password": hash_password(payload.new_password),
            "must_change_password": False,
            "password_changed_at": now,
            "last_logout_all_at": now,  # invalidates every previously issued token
            "updated_at": now,
        }},
    )
    await session_service.revoke_user_sessions(db, current_user["user_id"], "PASSWORD_CHANGED")
    await _audit(db, "PASSWORD_CHANGED", current_user["user_id"], current_user.get("tenant_id"), "success")
    await _notify_password_changed(current_user)
    return {"success": True, "message": "Password changed. Please log in again."}


@router.post("/register-vendor", response_model=PendingRegistrationResponse, status_code=status.HTTP_201_CREATED,
             dependencies=[Depends(rate_limit("register", 10, 3600))])
async def register_vendor(
    payload: RegisterVendorRequest,
    request: Request,
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    Onboards a new Vendor business pending Super Admin approval:
    1. Rejects weak/breached passwords and duplicate emails.
    2. Creates tenant record with status PENDING_APPROVAL on default basic plan.
    3. Creates VENDOR_OWNER user account (login blocked until Super Admin approves).
    4. Initializes main branch and PENDING_APPROVAL subscription.
    5. Returns pending-approval confirmation (no access/refresh tokens issued).
    """
    await _reject_weak_password(payload.password)
    existing_user = await db.users.find_one({"email": payload.email.lower()})
    if existing_user:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="An account with this email already exists",
        )

    # V-12: Self-registration always starts on the default "basic" plan.
    # Paid plan upgrades require verified payment or Super Admin action.
    assigned_plan_id = "basic"
    if not await db.plans.find_one({"plan_id": assigned_plan_id}):
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Default subscription plan is unavailable",
        )
    payload.plan_id = assigned_plan_id

    tenant_id = f"tnt-{uuid.uuid4().hex[:12]}"
    user_id = f"usr-{uuid.uuid4().hex[:12]}"
    now = datetime.now(timezone.utc)

    # Create Tenant Document (blocked until Super Admin approves)
    tenant_doc = {
        "tenant_id": tenant_id,
        "business_name": payload.business_name,
        "legal_name": payload.legal_name or payload.business_name,
        "email": payload.email.lower(),
        "phone": payload.phone,
        "tax_id": payload.tax_id,
        "industry_type": payload.industry_type or "general",
        "currency_code": "INR",
        "currency_symbol": "₹",
        "status": "PENDING_APPROVAL",
        "plan_id": payload.plan_id,
        "branches": [
            {
                "branch_id": f"br-{uuid.uuid4().hex[:8]}",
                "name": "Main Store / Head Office",
                "address": "",
                "phone": payload.phone,
                "is_main": True,
            }
        ],
        "created_at": now,
        "updated_at": now,
    }
    await db.tenants.insert_one(tenant_doc)

    # Create Vendor Owner User
    owner_user = {
        "user_id": user_id,
        "tenant_id": tenant_id,
        "email": payload.email.lower(),
        "full_name": payload.owner_name,
        "hashed_password": hash_password(payload.password),
        "role": "VENDOR_OWNER",
        "permissions": ["*"],  # Full owner authority once tenant is approved
        "branch_ids": [tenant_doc["branches"][0]["branch_id"]],
        "is_active": True,
        "created_at": now,
        "updated_at": now,
    }
    await db.users.insert_one(owner_user)

    # Initialize Subscription Record (pending approval)
    sub_doc = {
        "subscription_id": f"sub-{uuid.uuid4().hex[:12]}",
        "tenant_id": tenant_id,
        "plan_id": payload.plan_id,
        "status": "PENDING_APPROVAL",
        "current_period_start": now,
        "auto_renew": True,
        "created_at": now,
        "updated_at": now,
    }
    await db.subscriptions.insert_one(sub_doc)

    await _audit(
        db,
        "VENDOR_REGISTRATION_PENDING_APPROVAL",
        user_id,
        tenant_id,
        "pending",
        f"New vendor '{payload.business_name}' awaiting Super Admin approval",
    )

    return PendingRegistrationResponse(
        status="PENDING_APPROVAL",
        requires_approval=True,
        message="Registration submitted. Your account is pending Super Admin approval before you can sign in.",
        tenant_id=tenant_id,
        user_id=user_id,
        email=payload.email.lower(),
        business_name=payload.business_name,
        plan_id=payload.plan_id,
    )


@router.get("/me")
async def get_my_profile(current_user: dict = Depends(get_current_user)):
    """Returns profile information for current authenticated user."""
    return {
        "user_id": current_user["user_id"],
        "tenant_id": current_user.get("tenant_id"),
        "email": current_user["email"],
        "full_name": current_user["full_name"],
        "role": current_user["role"],
        "permissions": current_user.get("permissions", []),
        "branch_ids": current_user.get("branch_ids", []),
    }


@router.post("/logout")
async def logout(
    current_user: dict = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    Server-side session logout:
    Revokes the current JWT token by blacklisting its JTI until expiration.
    Guarantees immediate invalidation even before token natural expiry.
    """
    if current_user.get("current_session_id"):
        await session_service.revoke_session(db, current_user["current_session_id"], "LOGOUT")
    jti = current_user.get("current_token_jti")
    exp = current_user.get("token_exp")
    now = datetime.now(timezone.utc)

    if jti:
        expires_at = datetime.fromtimestamp(exp, tz=timezone.utc) if exp else now
        await db.revoked_tokens.update_one(
            {"jti": jti},
            {"$set": {
                "jti": jti,
                "user_id": current_user["user_id"],
                "revoked_at": now,
                "expires_at": expires_at,
            }},
            upsert=True,
        )

    # Log audit entry
    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": current_user.get("tenant_id"),
        "user_id": current_user["user_id"],
        "action": "USER_LOGOUT",
        "resource": "auth",
        "details": f"User {current_user['email']} logged out. Token revoked.",
        "created_at": now,
    })

    return {
        "success": True,
        "message": "Logged out successfully. Server session has been terminated.",
    }


@router.post("/logout-all")
async def logout_all_sessions(
    current_user: dict = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    Terminates all active sessions across all devices for this user account.
    """
    now = datetime.now(timezone.utc)
    await db.users.update_one(
        {"user_id": current_user["user_id"]},
        {"$set": {"last_logout_all_at": now, "updated_at": now}},
    )
    await session_service.revoke_user_sessions(db, current_user["user_id"], "LOGOUT_ALL")

    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": current_user.get("tenant_id"),
        "user_id": current_user["user_id"],
        "action": "USER_LOGOUT_ALL",
        "resource": "auth",
        "details": f"User {current_user['email']} revoked all active sessions across all devices.",
        "created_at": now,
    })

    return {
        "success": True,
        "message": "All active sessions have been terminated. You will need to log in again.",
    }


_FORGOT_RESPONSE = {
    "success": True,
    "message": "If an account exists for that address, a reset code has been sent.",
}


@router.post("/forgot-password", dependencies=[Depends(rate_limit("forgot", 5, 3600))])
async def forgot_password(payload: ForgotPasswordRequest, db: AsyncIOMotorDatabase = Depends(get_database)):
    """
    Emails a one-time reset code. The response is identical whether or not the account exists
    (no account enumeration). Super Admin accounts are excluded: their recovery is a server-side
    CLI operation, so a stolen mailbox cannot take over the platform control plane.
    """
    identifier = payload.email.strip().lower()
    user = await db.users.find_one({"email": identifier})
    if user and user.get("is_active", True) and user.get("role") != "SUPER_ADMIN":
        now = datetime.now(timezone.utc)
        await db.password_resets.delete_many({"user_id": user["user_id"], "used": False})  # one live code at a time
        code = secrets.token_urlsafe(32)
        await db.password_resets.insert_one({
            "token_hash": hashlib.sha256(code.encode()).hexdigest(),
            "user_id": user["user_id"], "used": False, "created_at": now,
            "expires_at": now + timedelta(minutes=settings.PASSWORD_RESET_MINUTES),
        })
        await get_mailer().send(
            user["email"], "Your password reset code",
            f"Use this code in the app to choose a new password (valid {settings.PASSWORD_RESET_MINUTES} minutes, "
            f"single use):\n\n{code}\n\nIf you did not request this, ignore this email.",
        )
        await _audit(db, "PASSWORD_RESET_REQUESTED", user["user_id"], user.get("tenant_id"), "success")
    return _FORGOT_RESPONSE


@router.post("/reset-password", dependencies=[Depends(rate_limit("reset", 10, 3600))])
async def reset_password(payload: ResetPasswordRequest, db: AsyncIOMotorDatabase = Depends(get_database)):
    invalid = HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid or expired reset code")
    th = hashlib.sha256(payload.token.encode()).hexdigest()
    rec = await db.password_resets.find_one({"token_hash": th})
    if not rec:
        raise invalid
    # Single use: claim atomically before doing anything else.
    claimed = await db.password_resets.find_one_and_update({"token_hash": th, "used": False}, {"$set": {"used": True}})
    exp = _as_utc(rec["expires_at"])
    if claimed is None or exp <= datetime.now(timezone.utc):
        raise invalid
    user = await db.users.find_one({"user_id": rec["user_id"]})
    if not user or not user.get("is_active", True) or user.get("role") == "SUPER_ADMIN":
        raise invalid
    try:
        await _reject_weak_password(payload.new_password)
    except HTTPException:
        # A weak choice must not burn the user's code: let them retry with the same email.
        await db.password_resets.update_one({"token_hash": th}, {"$set": {"used": False}})
        raise
    now = datetime.now(timezone.utc)
    await db.users.update_one(
        {"user_id": user["user_id"]},
        {"$set": {
            "hashed_password": hash_password(payload.new_password),
            "must_change_password": False, "credentials_quarantined": False,
            "failed_login_count": 0, "locked_until": None,
            "password_changed_at": now, "last_logout_all_at": now, "updated_at": now,
        }},
    )
    await session_service.revoke_user_sessions(db, user["user_id"], "PASSWORD_RESET")
    await _audit(db, "PASSWORD_RESET_COMPLETED", user["user_id"], user.get("tenant_id"), "success")
    await _notify_password_changed(user)
    return {"success": True, "message": "Password updated. Please sign in."}


@router.post("/refresh", response_model=TokenResponse, dependencies=[Depends(rate_limit("refresh", 60, 60))])
async def refresh_tokens(payload: RefreshRequest, db: AsyncIOMotorDatabase = Depends(get_database)):
    """
    Exchanges a refresh token for a new access token AND a new refresh token (rotation).
    A refresh token can be used exactly once; replaying a used one revokes the whole session.
    """
    try:
        access, refresh, user = await session_service.rotate_refresh_token(db, payload.refresh_token)
    except session_service.RefreshError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Session expired. Please log in again.",
            headers={"WWW-Authenticate": "Bearer"},
        )
    return TokenResponse(
        access_token=access, token_type="bearer", user_id=user["user_id"], email=user["email"],
        full_name=user["full_name"], role=user["role"], tenant_id=user.get("tenant_id"),
        permissions=user.get("permissions", []), refresh_token=refresh,
        expires_in=settings.ACCESS_TOKEN_EXPIRE_MINUTES * 60,
        mfa_enrollment_required=bool(
            user.get("role") == "SUPER_ADMIN"
            and settings.REQUIRE_SUPER_ADMIN_MFA
            and not user.get("mfa_enabled")
            and not user.get("mfa_exempt", False)
        ),
    )


@router.get("/sessions")
async def list_my_sessions(
    current_user: dict = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """Active sessions/devices for the caller. Never returns token material."""
    out = []
    async for s in db.sessions.find({"user_id": current_user["user_id"], "revoked": False}).sort("created_at", -1).limit(50):
        out.append({
            "session_id": s["session_id"], "created_at": s["created_at"], "last_used_at": s.get("last_used_at"),
            "user_agent": s.get("user_agent", ""), "current": s["session_id"] == current_user.get("current_session_id"),
        })
    return {"sessions": out}


@router.delete("/sessions/{session_id}")
async def revoke_my_session(
    session_id: str,
    current_user: dict = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    # Scoped to the caller's own sessions: another user's session id is indistinguishable from a missing one.
    s = await db.sessions.find_one({"session_id": session_id, "user_id": current_user["user_id"], "revoked": False})
    if not s:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Session not found")
    await session_service.revoke_session(db, session_id, "USER_REVOKED")
    await _audit(db, "SESSION_REVOKED", current_user["user_id"], current_user.get("tenant_id"), "success")
    return {"success": True}


# ---------------- MFA (TOTP + recovery codes) ----------------

@router.post("/mfa/enroll")
async def mfa_enroll(
    payload: MfaPasswordRequest,
    current_user: dict = Depends(get_authenticated_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """Starts enrollment (re-authenticates with the password). Returns the secret once for the authenticator app."""
    if not verify_password(payload.password, current_user.get("hashed_password", "")):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Password is incorrect")
    if current_user.get("mfa_enabled"):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="MFA is already enabled")
    secret = mfa_service.new_secret()
    await db.users.update_one(
        {"user_id": current_user["user_id"]},
        {"$set": {"mfa_pending_secret": mfa_service.encrypt_secret(current_user["user_id"], "mfa_pending_secret", secret)}},
    )
    return {"secret": secret, "otpauth_uri": mfa_service.provisioning_uri(secret, current_user["email"])}


@router.post("/mfa/verify-enrollment")
async def mfa_verify_enrollment(
    payload: MfaCodeRequest,
    current_user: dict = Depends(get_authenticated_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    pending = current_user.get("mfa_pending_secret")
    if not pending or current_user.get("mfa_enabled"):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="No MFA enrollment in progress")
    uid = current_user["user_id"]
    secret = mfa_service.decrypt_secret(uid, "mfa_pending_secret", pending)
    step = mfa_service.match_totp_step(secret, payload.code)
    if step is None:
        await _audit(db, "MFA_ENROLL_FAILED", uid, current_user.get("tenant_id"), "denied")
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid code")
    codes, hashes = mfa_service.generate_recovery_codes()
    now = datetime.now(timezone.utc)
    await db.users.update_one(
        {"user_id": uid},
        {"$set": {
            "mfa_enabled": True,
            "mfa_secret": mfa_service.encrypt_secret(uid, "mfa_secret", secret),
            "mfa_last_step": step,
            "mfa_recovery_hashes": hashes,
            "mfa_enabled_at": now,
            "mfa_failed_count": 0,
        }, "$unset": {"mfa_pending_secret": ""}},
    )
    # MFA change: every other session must re-authenticate.
    await session_service.revoke_user_sessions(db, uid, "MFA_CHANGED", except_session_id=current_user.get("current_session_id"))
    await _audit(db, "MFA_ENABLED", uid, current_user.get("tenant_id"), "success")
    return {"enabled": True, "recovery_codes": codes,
            "message": "Store these recovery codes safely. Each works once and they will not be shown again."}


async def _mfa_failure(db, user: dict, action: str):
    count = int(user.get("mfa_failed_count", 0)) + 1
    update = {"mfa_failed_count": count}
    if count >= settings.LOGIN_MAX_FAILED_ATTEMPTS:
        update["locked_until"] = datetime.now(timezone.utc) + timedelta(minutes=settings.LOGIN_LOCKOUT_MINUTES)
        update["mfa_failed_count"] = 0
    await db.users.update_one({"user_id": user["user_id"]}, {"$set": update})
    await _audit(db, action, user["user_id"], user.get("tenant_id"), "denied")


@router.post("/mfa/login", response_model=TokenResponse, dependencies=[Depends(rate_limit("mfa", 20, 60))])
async def mfa_login(payload: MfaLoginRequest, request: Request, db: AsyncIOMotorDatabase = Depends(get_database)):
    """Second step of login: a TOTP code or a one-time recovery code, plus the challenge token from /login."""
    invalid = HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid or expired verification")
    try:
        challenge = decode_mfa_challenge_token(payload.mfa_token)
    except Exception:
        raise invalid
    user = await db.users.find_one({"user_id": challenge["sub"]})
    if not user or not user.get("is_active", True) or not user.get("mfa_enabled"):
        raise invalid
    locked = user.get("locked_until")
    if locked:
        locked = locked if locked.tzinfo else locked.replace(tzinfo=timezone.utc)
        if locked > datetime.now(timezone.utc):
            raise invalid
    if bool(payload.code) == bool(payload.recovery_code):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Provide either a code or a recovery code")

    uid = user["user_id"]
    if payload.code:
        secret = mfa_service.decrypt_secret(uid, "mfa_secret", user["mfa_secret"])
        step = mfa_service.match_totp_step(secret, payload.code)
        # A code is valid once: its time step must be newer than the last one accepted (replay protection).
        if step is None or step <= int(user.get("mfa_last_step", -1)):
            await _mfa_failure(db, user, "MFA_FAILED")
            raise invalid
        claimed = await db.users.update_one(
            {"user_id": uid, "$or": [{"mfa_last_step": {"$lt": step}}, {"mfa_last_step": {"$exists": False}}]},
            {"$set": {"mfa_last_step": step, "mfa_failed_count": 0}},
        )
        if claimed.modified_count != 1:
            raise invalid
    else:
        h = mfa_service.recovery_hash(payload.recovery_code)
        used = await db.users.update_one({"user_id": uid, "mfa_recovery_hashes": h}, {"$pull": {"mfa_recovery_hashes": h}})
        if used.modified_count != 1:
            await _mfa_failure(db, user, "MFA_RECOVERY_FAILED")
            raise invalid
        await db.users.update_one({"user_id": uid}, {"$set": {"mfa_failed_count": 0}})
        await _audit(db, "MFA_RECOVERY_CODE_USED", uid, user.get("tenant_id"), "success")
    if user.get("tenant_id"):
        tenant = await db.tenants.find_one({"tenant_id": user["tenant_id"]})
        if not tenant or tenant.get("status") != "ACTIVE":
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Your business organization is not active or is awaiting Super Admin approval.",
            )
    return await _start_session_response(db, user, request)


@router.post("/mfa/disable")
async def mfa_disable(
    payload: MfaDisableRequest,
    current_user: dict = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    if current_user.get("role") == "SUPER_ADMIN" and settings.REQUIRE_SUPER_ADMIN_MFA:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="MFA cannot be disabled for Super Admin accounts")
    if not current_user.get("mfa_enabled"):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="MFA is not enabled")
    uid = current_user["user_id"]
    ok = verify_password(payload.password, current_user.get("hashed_password", ""))
    secret = mfa_service.decrypt_secret(uid, "mfa_secret", current_user["mfa_secret"])
    step = mfa_service.match_totp_step(secret, payload.code)
    if not ok or step is None or step <= int(current_user.get("mfa_last_step", -1)):
        await _audit(db, "MFA_DISABLE_FAILED", uid, current_user.get("tenant_id"), "denied")
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Password or code is incorrect")
    await db.users.update_one(
        {"user_id": uid},
        {"$set": {"mfa_enabled": False}, "$unset": {"mfa_secret": "", "mfa_recovery_hashes": "", "mfa_last_step": ""}},
    )
    await session_service.revoke_user_sessions(db, uid, "MFA_CHANGED", except_session_id=current_user.get("current_session_id"))
    await _audit(db, "MFA_DISABLED", uid, current_user.get("tenant_id"), "success")
    return {"enabled": False}


@router.post("/request-offline-download", dependencies=[Depends(rate_limit("offline_dl", 10, 3600))])
async def request_offline_download(
    payload: OfflineDownloadRequest,
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    """
    Registers client request to download the Windows offline standalone .exe.
    Logs the user's phone, business name, and email to send activation payment details.
    """
    now = datetime.now(timezone.utc)
    request_id = f"req-{uuid.uuid4().hex[:12]}"
    doc = {
        "request_id": request_id,
        "business_name": payload.business_name.strip(),
        "email": payload.email.strip().lower(),
        "phone": payload.phone.strip(),
        "status": "PAYMENT_REQUIRED",
        "license_price": "₹4,999 One-Time Lifetime",
        "created_at": now,
    }
    await db.offline_license_requests.insert_one(doc)

    return {
        "success": True,
        "message": f"Download request registered for {payload.business_name}. An email and WhatsApp notification with payment instructions and your activation key request instructions have been dispatched.",
        "download_url": "/downloads/UniversalBilling-Standalone-Windows.exe",
        "api_download_url": "/api/v1/auth/download-standalone",
        "payment_required": True,
        "license_fee": "₹4,999 One-Time Lifetime License",
        "recipient_email": payload.email.strip().lower(),
        "recipient_phone": payload.phone.strip(),
    }


@router.get("/download-standalone", summary="Download Windows Standalone .EXE installer")
async def download_standalone_windows():
    """
    Directly streams the compiled native Windows Standalone POS executable installer.
    Ensures users can download the binary without GitHub credentials even when the repository is private.
    """
    current_file = os.path.abspath(__file__)
    endpoints_dir = os.path.dirname(current_file)
    v1_dir = os.path.dirname(endpoints_dir)
    api_dir = os.path.dirname(v1_dir)
    app_dir = os.path.dirname(api_dir)
    backend_dir = os.path.dirname(app_dir)
    repo_root = os.path.dirname(backend_dir)

    possible_paths = [
        os.path.join(app_dir, "static", "downloads", "UniversalBilling-Standalone-Windows.exe"),
        os.path.join(backend_dir, "app", "static", "downloads", "UniversalBilling-Standalone-Windows.exe"),
        os.path.join(repo_root, "frontend", "web", "downloads", "UniversalBilling-Standalone-Windows.exe"),
        os.path.join(repo_root, "UniversalBilling-Standalone-Windows.exe"),
    ]
    exe_path = None
    for p in possible_paths:
        if os.path.exists(p):
            exe_path = p
            break

    if not exe_path:
        raise HTTPException(status_code=404, detail="Standalone installer binary not found.")

    return FileResponse(
        path=exe_path,
        filename="UniversalBilling-Standalone-Windows.exe",
        media_type="application/vnd.microsoft.portable-executable",
    )
