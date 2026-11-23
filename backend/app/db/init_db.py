from datetime import datetime, timezone, timedelta
from typing import Optional
from motor.motor_asyncio import AsyncIOMotorDatabase
from app.core.config import settings
from app.core.security import hash_password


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

    # 2. Super Admin Bootstrap: Ensure designated Super Admin accounts are always available
    admin_email = settings.SUPER_ADMIN_EMAIL.lower().strip()
    admin_password = settings.SUPER_ADMIN_PASSWORD.strip() if settings.SUPER_ADMIN_PASSWORD else "AdminDevSecure#2026"

    super_admins = [
        {
            "user_id": "usr-superadmin-001",
            "tenant_id": None,  # Platform-wide root authority
            "email": admin_email,
            "username": "superadmin",
            "full_name": "Platform Super Admin",
            "hashed_password": hash_password(admin_password),
            "role": "SUPER_ADMIN",
            "permissions": ["*"],
            "branch_ids": [],
            "is_active": True,
            "updated_at": now,
        },
        {
            "user_id": "usr-superadmin-dhanush",
            "tenant_id": None,  # Owner platform authority
            "email": "dhanush@universalbilling.io",
            "username": "dhanush",
            "full_name": "Dhanush (Platform Owner)",
            "hashed_password": hash_password("123"),
            "role": "SUPER_ADMIN",
            "permissions": ["*"],
            "branch_ids": [],
            "is_active": True,
            "updated_at": now,
        },
    ]

    for sa in super_admins:
        await db.users.update_one(
            {"$or": [{"email": sa["email"]}, {"username": sa["username"]}]},
            {"$set": sa, "$setOnInsert": {"created_at": now}},
            upsert=True,
        )
    print(f"Super Admin accounts bootstrapped successfully for: {admin_email} and dhanush@universalbilling.io")

    # 3. Only seed demo vendor and sample records when explicitly requested in non-production environments
    if seed_demo and not settings.is_production:
        await seed_demo_data(db)


async def seed_demo_data(db: AsyncIOMotorDatabase):
    """Explicitly seeds demo tenant, vendor, managers, and catalog for local development/testing."""
    now = datetime.now(timezone.utc)
    demo_tenant_id = "tnt-promax-demo"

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
            "hashed_password": hash_password("123"),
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
            "hashed_password": hash_password("DemoPassword#2026"),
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
            "hashed_password": hash_password("DemoPassword#2026"),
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
