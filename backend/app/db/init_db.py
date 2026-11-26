from datetime import datetime, timezone, timedelta
from app.services.audit import append as _audit_append
from typing import Optional
from motor.motor_asyncio import AsyncIOMotorDatabase
import uuid

from app.core.config import settings
from app.core.security import (
    hash_password,
    verify_password,
    validate_password_strength,
    KNOWN_COMPROMISED_PASSWORDS,
    UNUSABLE_PASSWORD_HASH,
)


class BootstrapError(RuntimeError):
    """Raised when the Super Admin bootstrap is refused."""


# Identities that earlier versions auto-created with hardcoded passwords.
LEGACY_SEEDED_IDENTIFIERS = (
    "dhanush", "dhanush@universalbilling.io", "superadmin", "admin@universalbilling.io",
    "vendor", "vendor@universalbilling.io", "demo_vendor", "demo.vendor@universalbilling.io",
    "demo_manager", "demo.manager@universalbilling.io",
)
LEGACY_SEEDED_USER_IDS = (
    "usr-superadmin-001", "usr-superadmin-dhanush", "usr-demo-owner",
    "usr-demo-owner-legacy", "usr-demo-mgr",
)


async def quarantine_compromised_accounts(db: AsyncIOMotorDatabase) -> int:
    """
    Finds accounts created by the old backdoor/seed code whose password still verifies against a
    previously hardcoded value, and locks them: the password hash is replaced with an unusable
    value, all sessions are revoked, and a password change is required. Returns the count.
    Only the known legacy identities are checked, so startup cost stays small.
    """
    now = datetime.now(timezone.utc)
    quarantined = 0
    cursor = db.users.find({
        "quarantine_exempt": {"$ne": True},
        "$or": [
            {"email": {"$in": list(LEGACY_SEEDED_IDENTIFIERS)}},
            {"username": {"$in": list(LEGACY_SEEDED_IDENTIFIERS)}},
            {"user_id": {"$in": list(LEGACY_SEEDED_USER_IDS)}},
        ]
    })
    async for user in cursor:
        stored = user.get("hashed_password", "")
        if stored == UNUSABLE_PASSWORD_HASH:
            continue
        compromised = any(verify_password(pw, stored) for pw in KNOWN_COMPROMISED_PASSWORDS)
        # Original-case variants of the hardcoded passwords (verification is case-sensitive).
        compromised = compromised or any(
            verify_password(pw, stored)
            for pw in ("AdminDevSecure#2026", "DemoPassword#2026", "VendorDevSecure#2026", "ChangeMeInProd123!")
        )
        if not compromised:
            continue
        await db.users.update_one(
            {"user_id": user["user_id"]},
            {"$set": {
                "hashed_password": UNUSABLE_PASSWORD_HASH,
                "must_change_password": True,
                "credentials_quarantined": True,
                "last_logout_all_at": now,
                "updated_at": now,
            }},
        )
        await _audit_append(db, "audit_logs", {
            "log_id": f"aud-{uuid.uuid4().hex[:12]}",
            "tenant_id": user.get("tenant_id"),
            "user_id": user["user_id"],
            "action": "CREDENTIALS_QUARANTINED",
            "resource": "auth",
            "outcome": "success",
            "details": "Account used a previously hardcoded password; credentials invalidated.",
            "created_at": now,
        })
        quarantined += 1
    return quarantined


async def bootstrap_super_admin(db: AsyncIOMotorDatabase, email: str, password: str) -> str:
    """
    One-time Super Admin creation, invoked only by the explicit CLI command.
    Refuses when any Super Admin record has ever existed (active, disabled or soft-deleted),
    when a bootstrap has already been recorded, or when the password is weak/known.
    The account must change its password at first login. The password is never logged.
    """
    email = (email or "").strip().lower()
    if not email or "@" not in email:
        raise BootstrapError("A valid email address is required.")
    problems = validate_password_strength(password or "")
    if problems:
        raise BootstrapError("Password " + "; ".join(problems))
    if await db.system_state.find_one({"key": "super_admin_bootstrapped"}):
        raise BootstrapError("Super Admin bootstrap has already been performed.")
    if await db.users.find_one({"role": "SUPER_ADMIN"}):
        raise BootstrapError("A Super Admin record already exists; refusing to create another automatically.")
    if await db.users.find_one({"email": email}):
        raise BootstrapError("A user with that email already exists.")

    now = datetime.now(timezone.utc)
    user_id = f"usr-{uuid.uuid4().hex[:12]}"
    await db.users.insert_one({
        "user_id": user_id,
        "tenant_id": None,
        "email": email,
        "username": email,
        "full_name": "Platform Super Admin",
        "hashed_password": hash_password(password),
        "role": "SUPER_ADMIN",
        "permissions": ["*"],
        "branch_ids": [],
        "is_active": True,
        "must_change_password": True,
        "created_at": now,
        "updated_at": now,
    })
    await db.system_state.insert_one({"key": "super_admin_bootstrapped", "user_id": user_id, "at": now})
    await _audit_append(db, "audit_logs", {
        "log_id": f"aud-{uuid.uuid4().hex[:12]}",
        "tenant_id": None,
        "user_id": user_id,
        "action": "SUPER_ADMIN_BOOTSTRAPPED",
        "resource": "auth",
        "outcome": "success",
        "details": "Initial Super Admin created via CLI; password change required at first login.",
        "created_at": now,
    })
    return user_id


async def init_default_data(db: AsyncIOMotorDatabase, seed_demo: bool = False):
    """
    Seeds system subscription plans and bootstraps the Super Admin account if not present.
    Demo users and sample business data are NEVER seeded in production or on every restart.
    """
    now = datetime.now(timezone.utc)

    # 1. Feature Registry & Dynamic Subscription Plans
    from app.services.entitlement_service import DEFAULT_FEATURES
    for feat in DEFAULT_FEATURES:
        await db.feature_registry.update_one(
            {"feature_id": feat["feature_id"]},
            {"$set": feat},
            upsert=True,
        )

    default_plans = [
        {
            "plan_id": "basic",
            "name": "Basic Business",
            "description": "Ideal for small independent single-branch operations",
            "price_cents": 199900,  # ₹1,999.00 / month
            "billing_cycle": "monthly",
            "max_managers": 2,
            "max_branches": 1,
            "max_products": 1000,
            "max_devices": 2,
            "max_invoices_per_month": 500,
            "storage_mb": 500,
            "features": [
                "billing.core",
                "inventory.core",
                "inventory.stock_tracking",
                "invoice.qr_code",
                "offline_sync",
                "thermal_printing",
                "standard_reports",
                "industry_basic",
            ],
            "is_active": True,
            "created_at": now,
            "updated_at": now,
        },
        {
            "plan_id": "pro",
            "name": "Pro Retail",
            "description": "Growing retail businesses with multiple counters",
            "price_cents": 499900,  # ₹4,999.00 / month
            "billing_cycle": "monthly",
            "max_managers": 5,
            "max_branches": 3,
            "max_products": 10000,
            "max_devices": 5,
            "max_invoices_per_month": 5000,
            "storage_mb": 2000,
            "features": [
                "billing.core",
                "billing.custom_discount",
                "inventory.core",
                "inventory.stock_tracking",
                "inventory.excel_import",
                "inventory.excel_export",
                "invoice.custom_designer",
                "invoice.qr_code",
                "invoice.barcode",
                "reports.advanced",
                "employees.custom_permissions",
                "branches.multiple",
                "security.device_management",
                "offline_sync",
                "thermal_printing",
                "all_industry_modules",
                "razorpay_gateway",
            ],
            "is_active": True,
            "created_at": now,
            "updated_at": now,
        },
        {
            "plan_id": "pro_max",
            "name": "Pro Max Enterprise",
            "description": "Multi-store chains and high-volume operations",
            "price_cents": 1499900,  # ₹14,999.00 / month
            "billing_cycle": "monthly",
            "max_managers": 25,
            "max_branches": 10,
            "max_products": 100000,
            "max_devices": 25,
            "max_invoices_per_month": 0,  # unlimited
            "storage_mb": 10000,
            "features": [
                "*",  # All platform capabilities
                "billing.core",
                "billing.edit_finalized",
                "billing.custom_discount",
                "inventory.core",
                "inventory.stock_tracking",
                "inventory.excel_import",
                "inventory.excel_export",
                "invoice.custom_designer",
                "invoice.qr_code",
                "invoice.barcode",
                "reports.advanced",
                "employees.custom_permissions",
                "branches.multiple",
                "security.device_management",
                "offline_sync",
                "unlimited_counters",
                "priority_support",
                "all_industry_modules",
                "b2b_wholesale_pricing",
                "custom_domain",
                "audit_export",
            ],
            "is_active": True,
            "created_at": now,
            "updated_at": now,
        },
    ]

    for plan in default_plans:
        await db.plans.update_one(
            {"plan_id": plan["plan_id"]},
            {"$set": plan},
            upsert=True,
        )

    # 2. Super Admin accounts are NEVER created here. Use `python -m app.cli bootstrap-super-admin`.
    #    Legacy accounts that still carry a previously hardcoded password are locked.
    locked = await quarantine_compromised_accounts(db)
    if locked:
        print(f"SECURITY: {locked} legacy account(s) with compromised credentials were locked; reset via CLI.")

    # 3. Only seed demo vendor and sample records when explicitly requested in non-production environments
    if seed_demo and not settings.is_production and settings.DEMO_SEED_PASSWORD:
        await seed_demo_data(db)


async def seed_demo_data(db: AsyncIOMotorDatabase):
    """Explicitly seeds demo tenant, vendor, managers, and catalog for local development/testing."""
    now = datetime.now(timezone.utc)
    demo_tenant_id = "tnt-promax-demo"
    if validate_password_strength(settings.DEMO_SEED_PASSWORD or ""):
        raise BootstrapError("DEMO_SEED_PASSWORD must be a strong password to seed demo users.")
    demo_pw_hash = hash_password(settings.DEMO_SEED_PASSWORD)

    tenant_doc = {
        "tenant_id": demo_tenant_id,
        "business_name": "Universal MegaMart Retail",
        "legal_name": "Universal Retail Enterprises Pvt Ltd",
        "email": "demo.vendor@universalbilling.io",
        "phone": "+91 9876543210",
        "address": "100 Anna Salai, Chennai, Tamil Nadu 600002",
        "tax_id": "33AAAAA0000A1Z5",
        "industry_type": "supermarket",
        "currency_code": "INR",
        "currency_symbol": "₹",
        "status": "ACTIVE",
        "branches": [{"branch_id": "br-main", "name": "Main Hypermarket Store", "is_primary": True}],
        "plan_id": "pro_max",
        "updated_at": now,
    }
    await db.tenants.update_one(
        {"tenant_id": demo_tenant_id},
        {"$set": tenant_doc, "$setOnInsert": {"created_at": now}},
        upsert=True,
    )

    await db.subscriptions.update_one(
        {"tenant_id": demo_tenant_id},
        {
            "$set": {
                "subscription_id": "sub-promax-demo-001",
                "tenant_id": demo_tenant_id,
                "plan_id": "pro_max",
                "status": "ACTIVE",
                "current_period_start": now,
                "current_period_end": now + timedelta(days=365),
                "max_managers": 25,
                "updated_at": now,
            },
            "$setOnInsert": {"created_at": now},
        },
        upsert=True,
    )

    demo_users = [
        {
            "user_id": "usr-demo-owner",
            "tenant_id": demo_tenant_id,
            "email": "vendor@universalbilling.io",
            "username": "vendor",
            "full_name": "Demo Vendor Owner",
            "hashed_password": demo_pw_hash,
            "role": "VENDOR_OWNER",
            "permissions": ["*"],
            "branch_ids": ["br-main"],
            "is_active": True,
            "updated_at": now,
        },
        {
            "user_id": "usr-demo-owner-legacy",
            "tenant_id": demo_tenant_id,
            "email": "demo.vendor@universalbilling.io",
            "username": "demo_vendor",
            "full_name": "Demo Vendor Owner",
            "hashed_password": demo_pw_hash,
            "role": "VENDOR_OWNER",
            "permissions": ["*"],
            "branch_ids": ["br-main"],
            "is_active": True,
            "updated_at": now,
        },
        {
            "user_id": "usr-demo-mgr",
            "tenant_id": demo_tenant_id,
            "email": "demo.manager@universalbilling.io",
            "username": "demo_manager",
            "full_name": "Demo Store Manager",
            "hashed_password": demo_pw_hash,
            "role": "MANAGER",
            "permissions": ["catalog:read", "catalog:write", "billing:create", "reports:view"],
            "branch_ids": ["br-main"],
            "is_active": True,
            "updated_at": now,
        },
    ]

    for u in demo_users:
        await db.users.update_one(
            {"$or": [{"email": u["email"]}, {"username": u["username"]}]},
            {"$set": u, "$setOnInsert": {"created_at": now}},
            upsert=True,
        )
