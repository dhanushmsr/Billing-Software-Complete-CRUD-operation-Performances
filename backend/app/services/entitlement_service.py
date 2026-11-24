from typing import Optional, Dict, Any, List
from datetime import datetime, timezone
from motor.motor_asyncio import AsyncIOMotorDatabase


DEFAULT_FEATURES: List[Dict[str, Any]] = [
    {
        "feature_id": "billing.core",
        "name": "Point of Sale & Core Ledger",
        "description": "Create and process standard retail/wholesale invoices and POS receipts",
        "module": "billing",
        "is_enabled": True,
        "default_plans": ["basic", "pro", "pro_max"],
    },
    {
        "feature_id": "billing.edit_finalized",
        "name": "Edit Finalized Bills",
        "description": "Modify or void finalized invoices within configured grace window",
        "module": "billing",
        "is_enabled": True,
        "default_plans": ["pro_max"],
    },
    {
        "feature_id": "billing.custom_discount",
        "name": "Custom Cash Discounts",
        "description": "Ability to apply manager cash discounts and custom rate overrides",
        "module": "billing",
        "is_enabled": True,
        "default_plans": ["pro", "pro_max"],
    },
    {
        "feature_id": "inventory.core",
        "name": "Catalog & Category CRUD",
        "description": "Create, edit, and organize product categories, units, and SKU items",
        "module": "inventory",
        "is_enabled": True,
        "default_plans": ["basic", "pro", "pro_max"],
    },
    {
        "feature_id": "inventory.stock_tracking",
        "name": "Automated Stock Tracking",
        "description": "Automatic stock decrement on sales, low-stock alerts, and out-of-stock auto transitions",
        "module": "inventory",
        "is_enabled": True,
        "default_plans": ["basic", "pro", "pro_max"],
    },
    {
        "feature_id": "inventory.excel_import",
        "name": "Excel Bulk Product Import",
        "description": "Import inventory products in bulk using official .xlsx application template",
        "module": "inventory",
        "is_enabled": True,
        "default_plans": ["pro", "pro_max"],
    },
    {
        "feature_id": "inventory.excel_export",
        "name": "Excel Catalog & Stock Export",
        "description": "Export inventory lists, low stock alerts, and ledgers into formatted .xlsx files",
        "module": "inventory",
        "is_enabled": True,
        "default_plans": ["pro", "pro_max"],
    },
    {
        "feature_id": "invoice.custom_designer",
        "name": "Visual Invoice Designer",
        "description": "Create custom invoice layouts, component alignments, and drag-and-drop styling",
        "module": "invoicing",
        "is_enabled": True,
        "default_plans": ["pro", "pro_max"],
    },
    {
        "feature_id": "invoice.qr_code",
        "name": "Dynamic UPI & Verification QR Codes",
        "description": "Render instant payment and bill verification QR codes on printed receipts",
        "module": "invoicing",
        "is_enabled": True,
        "default_plans": ["basic", "pro", "pro_max"],
    },
    {
        "feature_id": "invoice.barcode",
        "name": "Barcode Printing & Scanner Support",
        "description": "Render Code128 barcodes and support fast SKU scanning at checkout",
        "module": "invoicing",
        "is_enabled": True,
        "default_plans": ["pro", "pro_max"],
    },
    {
        "feature_id": "reports.advanced",
        "name": "Advanced Reports & P&L Analytics",
        "description": "Profit & Loss analytics, GST returns summary, and item profitability breakdowns",
        "module": "reports",
        "is_enabled": True,
        "default_plans": ["pro", "pro_max"],
    },
    {
        "feature_id": "employees.custom_permissions",
        "name": "Granular Employee Permissions",
        "description": "Assign individual operational permission overrides per manager or cashier",
        "module": "management",
        "is_enabled": True,
        "default_plans": ["pro", "pro_max"],
    },
    {
        "feature_id": "branches.multiple",
        "name": "Multi-Branch Management",
        "description": "Create and manage multiple branches, stores, and counter assignments",
        "module": "management",
        "is_enabled": True,
        "default_plans": ["pro", "pro_max"],
    },
    {
        "feature_id": "security.device_management",
        "name": "Device Registration & Anti-Sharing",
        "description": "Register approved POS hardware devices and prevent unauthorized session sharing",
        "module": "security",
        "is_enabled": True,
        "default_plans": ["basic", "pro", "pro_max"],
    },
]


def _aware(dt):
    """MongoDB may return naive datetimes; treat them as UTC so comparisons never raise."""
    if dt is not None and getattr(dt, "tzinfo", None) is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt


async def subscription_state(db: AsyncIOMotorDatabase, tenant_id: str) -> str:
    """
    ACTIVE   - paid/trial period valid (or no end date recorded)
    GRACE    - period ended less than SUBSCRIPTION_GRACE_DAYS ago: everything still works
    EXPIRED  - past grace, or status CANCELLED/EXPIRED/SUSPENDED: plan features off, tenant is read-only (data is never deleted)
    """
    from datetime import timedelta
    from app.core.config import settings

    sub = await db.subscriptions.find_one({"tenant_id": tenant_id})
    if not sub:
        return "ACTIVE"
    if str(sub.get("status", "ACTIVE")).upper() in ("CANCELLED", "EXPIRED", "SUSPENDED"):
        return "EXPIRED"
    end = _aware(sub.get("current_period_end") or sub.get("trial_ends_at"))
    if end is None:
        return "ACTIVE"
    now = datetime.now(timezone.utc)
    if now <= end:
        return "ACTIVE"
    return "GRACE" if now <= end + timedelta(days=settings.SUBSCRIPTION_GRACE_DAYS) else "EXPIRED"


async def is_feature_enabled_for_tenant(
    db: AsyncIOMotorDatabase,
    tenant_id: str,
    feature_id: str,
) -> bool:
    """
    Evaluates multi-tiered entitlement:
    1. Global platform feature switch.
    2. Customer-specific override (grant or revocation with expiration).
    3. Subscription plan included features.
    """
    # Resolve shorthand alias (e.g. 'excel_import' -> 'inventory.excel_import') only when it is unambiguous.
    if "." not in feature_id:
        matches = [f["feature_id"] for f in DEFAULT_FEATURES if f["feature_id"].endswith(f".{feature_id}") or f["feature_id"] == feature_id]
        if len(matches) == 1:
            feature_id = matches[0]

    # 1. Global Platform Feature Switch
    feature = await db.feature_registry.find_one({"feature_id": feature_id})
    if feature and not feature.get("is_enabled", True):
        return False

    # 2. Customer-Specific Override
    override = await db.customer_feature_overrides.find_one({
        "tenant_id": tenant_id,
        "feature_id": feature_id,
    })
    if override:
        exp = _aware(override.get("expires_at"))
        if exp and datetime.now(timezone.utc) > exp:
            # Expired override, fall back to plan
            pass
        else:
            return bool(override.get("is_enabled", True))

    # 3. Tenant Subscription Plan Entitlements
    tenant = await db.tenants.find_one({"tenant_id": tenant_id})
    if not tenant:
        return False

    plan_id = tenant.get("plan_id", "basic")
    plan = await db.plans.find_one({"plan_id": plan_id})
    if not plan:
        return False

    # A lapsed subscription (past its grace period) no longer grants plan features; overrides above still apply.
    if await subscription_state(db, tenant_id) == "EXPIRED":
        return False

    plan_features = plan.get("features", [])
    if feature_id in plan_features:
        return True
    # '*' grants every REGISTERED feature, never an arbitrary string
    known = {f["feature_id"] for f in DEFAULT_FEATURES}
    if not known.intersection({feature_id}):
        known.update([f["feature_id"] async for f in db.feature_registry.find({}, {"feature_id": 1})])
    return "*" in plan_features and feature_id in known


async def get_tenant_entitlements_summary(
    db: AsyncIOMotorDatabase,
    tenant_id: str,
) -> Dict[str, Any]:
    """Returns the comprehensive map of all feature entitlements and active limits for a tenant."""
    tenant = await db.tenants.find_one({"tenant_id": tenant_id})
    if not tenant:
        return {"features": {}, "limits": {}}

    plan_id = tenant.get("plan_id", "basic")
    plan = await db.plans.find_one({"plan_id": plan_id}) or {}

    features_cursor = db.feature_registry.find()
    all_features = [f async for f in features_cursor]
    if not all_features:
        all_features = DEFAULT_FEATURES

    overrides_cursor = db.customer_feature_overrides.find({"tenant_id": tenant_id})
    overrides = {o["feature_id"]: o async for o in overrides_cursor}

    entitlements = {}
    now = datetime.now(timezone.utc)

    for f in all_features:
        f_id = f["feature_id"]
        # Global disabled
        if not f.get("is_enabled", True):
            entitlements[f_id] = False
            continue

        # Override check
        if f_id in overrides:
            ov = overrides[f_id]
            exp = _aware(ov.get("expires_at"))
            if not exp or now <= exp:
                entitlements[f_id] = bool(ov.get("is_enabled", True))
                continue

        # Plan check
        plan_features = plan.get("features", [])
        entitlements[f_id] = (f_id in plan_features) or ("*" in plan_features)

    limits = {
        "max_managers": plan.get("max_managers", 2),
        "max_branches": plan.get("max_branches", 1),
        "max_products": plan.get("max_products", 1000),
        "max_devices": plan.get("max_devices", 5),
        "storage_mb": plan.get("storage_mb", 1000),
    }

    return {
        "tenant_id": tenant_id,
        "plan_id": plan_id,
        "plan_name": plan.get("name", plan_id.title()),
        "features": entitlements,
        "limits": limits,
    }
