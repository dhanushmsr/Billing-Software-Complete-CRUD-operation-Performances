from datetime import datetime, timezone, timedelta
from motor.motor_asyncio import AsyncIOMotorDatabase
from app.core.config import settings
from app.core.security import hash_password


async def init_default_data(db: AsyncIOMotorDatabase):
    """
    Seeds default dynamic subscription plans, Super Admin credentials (dhanush / 123),
    and a demo Pro Max subscribed vendor with realistic products, inventory, and sales history.
    """
    now = datetime.now(timezone.utc)

    # 1. Dynamic Subscription Plans
    default_plans = [
        {
            "plan_id": "basic",
            "name": "Basic Business",
            "description": "Ideal for small independent single-branch operations",
            "price_cents": 199900,  # ₹1,999.00 / month
            "billing_cycle": "monthly",
            "max_managers": 2,  # Up to 2 manager accounts
            "max_branches": 1,
            "features": [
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
            "max_managers": 5,  # Up to 5 manager accounts
            "max_branches": 3,
            "features": [
                "offline_sync",
                "thermal_printing",
                "advanced_analytics",
                "custom_invoice_designer",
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
            "max_managers": 25,  # Up to 25 manager accounts
            "max_branches": 10,
            "features": [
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

    # 2. Super Admin Account: username "dhanush", password "123"
    admin_password = settings.SUPER_ADMIN_PASSWORD if settings.SUPER_ADMIN_PASSWORD and str(settings.SUPER_ADMIN_PASSWORD).strip() else "123"
    admin_doc = {
        "user_id": "usr-superadmin-001",
        "tenant_id": None,  # Platform-wide authority
        "email": settings.SUPER_ADMIN_EMAIL.lower() if settings.SUPER_ADMIN_EMAIL and str(settings.SUPER_ADMIN_EMAIL).strip() else "dhanush@universalbilling.io",
        "username": "dhanush",
        "full_name": "Dhanush (Platform Super Admin)",
        "hashed_password": hash_password(admin_password),
        "role": "SUPER_ADMIN",
        "permissions": ["*"],  # Full root permissions
        "branch_ids": [],
        "is_active": True,
        "updated_at": now,
    }
    await db.users.update_one(
        {"$or": [{"email": settings.SUPER_ADMIN_EMAIL.lower()}, {"username": "dhanush"}]},
        {"$set": admin_doc, "$setOnInsert": {"created_at": now}},
        upsert=True,
    )

    # 3. Demo Pro Max Subscribed Vendor
    demo_tenant_id = "tnt-promax-demo"
    tenant_doc = {
        "tenant_id": demo_tenant_id,
        "business_name": "Dhanush MegaMart Hypermarket",
        "legal_name": "Dhanush Retail Enterprises Pvt Ltd",
        "email": "vendor@universalbilling.io",
        "phone": "+91 9876543210",
        "address": "100 Anna Salai, Mount Road, Chennai, Tamil Nadu 600002",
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

    # Subscription Record for Pro Max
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

    # Demo Vendor Users (Owner: vendor@universalbilling.io / demo_vendor, Manager, Cashier)
    demo_users = [
        {
            "user_id": "usr-demo-owner",
            "tenant_id": demo_tenant_id,
            "email": "vendor@universalbilling.io",
            "username": "demo_vendor",
            "full_name": "Dhanush Vendor Owner",
            "hashed_password": hash_password("123"),
            "role": "VENDOR_OWNER",
            "permissions": ["*"],
            "branch_ids": ["br-main"],
            "is_active": True,
            "updated_at": now,
        },
        {
            "user_id": "usr-demo-mgr",
            "tenant_id": demo_tenant_id,
            "email": "manager@universalbilling.io",
            "username": "demo_manager",
            "full_name": "Senthil Kumar (Store Manager)",
            "hashed_password": hash_password("123"),
            "role": "MANAGER",
            "permissions": ["catalog:read", "catalog:write", "billing:create", "reports:view"],
            "branch_ids": ["br-main"],
            "is_active": True,
            "updated_at": now,
        },
        {
            "user_id": "usr-demo-cashier",
            "tenant_id": demo_tenant_id,
            "email": "cashier@universalbilling.io",
            "username": "demo_cashier",
            "full_name": "Priya Rajan (Lead Cashier)",
            "hashed_password": hash_password("123"),
            "role": "CASHIER",
            "permissions": ["billing:create", "catalog:read"],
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

    # 4. Demo Products for Pro Max Vendor
    demo_products = [
        {
            "product_id": "prod-atta-5k",
            "tenant_id": demo_tenant_id,
            "sku": "GR-ATTA-001",
            "barcode": "890103000001",
            "name_en": "Aashirvaad Shudh Chakki Atta 5kg",
            "name_secondary": "ஆசீர்வாத் கோதுமை மாவு",
            "category_id": "cat-groceries",
            "unit": "packet",
            "cost_price_cents": 21000,
            "unit_price_cents": 25000,  # ₹250.00
            "tax_rate_basis_points": 500,  # 5% GST
            "tax_inclusive": True,
            "stock_quantity": 150,
            "min_stock_alert": 20,
            "is_active": True,
            "industry_attributes": {"brand": "ITC", "hsn": "1101"},
            "created_at": now,
            "updated_at": now,
        },
        {
            "product_id": "prod-salt-1k",
            "tenant_id": demo_tenant_id,
            "sku": "GR-SALT-002",
            "barcode": "890103000002",
            "name_en": "Tata Salt Vacuum Evaporated 1kg",
            "name_secondary": "டாடா உப்பு",
            "category_id": "cat-groceries",
            "unit": "packet",
            "cost_price_cents": 2200,
            "unit_price_cents": 2800,  # ₹28.00
            "tax_rate_basis_points": 0,  # 0%
            "tax_inclusive": True,
            "stock_quantity": 300,
            "min_stock_alert": 50,
            "is_active": True,
            "industry_attributes": {"brand": "Tata Consumer", "hsn": "2501"},
            "created_at": now,
            "updated_at": now,
        },
        {
            "product_id": "prod-dolo-650",
            "tenant_id": demo_tenant_id,
            "sku": "PH-DOLO-003",
            "barcode": "890103000003",
            "name_en": "Dolo 650mg Paracetamol Tablets 15s",
            "name_secondary": "டோலோ 650 மாத்திரை",
            "category_id": "cat-pharmacy",
            "unit": "strip",
            "cost_price_cents": 2500,
            "unit_price_cents": 3450,  # ₹34.50
            "tax_rate_basis_points": 1200,  # 12% GST
            "tax_inclusive": True,
            "stock_quantity": 200,
            "min_stock_alert": 30,
            "is_active": True,
            "industry_attributes": {
                "batch_number": "DL-2026-X9",
                "expiry_date": "2027-12-31",
                "manufacturer": "Micro Labs Ltd",
                "hsn": "3004",
            },
            "created_at": now,
            "updated_at": now,
        },
        {
            "product_id": "prod-boat-earphone",
            "tenant_id": demo_tenant_id,
            "sku": "EL-BOAT-004",
            "barcode": "890103000004",
            "name_en": "Boat BassHeads 100 Wired Earphones",
            "name_secondary": "போட் இயர்போன்",
            "category_id": "cat-electronics",
            "unit": "piece",
            "cost_price_cents": 24900,
            "unit_price_cents": 39900,  # ₹399.00
            "tax_rate_basis_points": 1800,  # 18% GST
            "tax_inclusive": True,
            "stock_quantity": 45,
            "min_stock_alert": 10,
            "is_active": True,
            "industry_attributes": {
                "serial_number": "BT-100-SN991",
                "warranty_months": 12,
                "hsn": "8518",
            },
            "created_at": now,
            "updated_at": now,
        },
        {
            "product_id": "prod-cotton-shirt",
            "tenant_id": demo_tenant_id,
            "sku": "FS-SHIRT-005",
            "barcode": "890103000005",
            "name_en": "Men Cotton Oxford Formal Shirt - Blue 40",
            "name_secondary": "ஆண்கள் காட்டன் சட்டை",
            "category_id": "cat-fashion",
            "unit": "piece",
            "cost_price_cents": 55000,
            "unit_price_cents": 89900,  # ₹899.00
            "tax_rate_basis_points": 500,  # 5% GST
            "tax_inclusive": True,
            "stock_quantity": 30,
            "min_stock_alert": 5,
            "is_active": True,
            "industry_attributes": {
                "size": "40",
                "color": "Sky Blue",
                "fabric": "100% Cotton",
                "hsn": "6205",
            },
            "created_at": now,
            "updated_at": now,
        },
    ]

    for p in demo_products:
        await db.products.update_one(
            {"tenant_id": demo_tenant_id, "sku": p["sku"]},
            {"$set": p},
            upsert=True,
        )

    # 5. Seed Sample Invoices
    existing_invoices = await db.invoices.count_documents({"tenant_id": demo_tenant_id})
    if existing_invoices == 0:
        demo_invoice = {
            "invoice_id": "inv-demo-001",
            "tenant_id": demo_tenant_id,
            "branch_id": "br-main",
            "invoice_number": "INV-202611-0001",
            "customer_name": "Ramanathan K",
            "customer_phone": "+91 9444123456",
            "customer_tax_id": "",
            "items": [
                {
                    "product_id": "prod-atta-5k",
                    "product_name": "Aashirvaad Shudh Chakki Atta 5kg",
                    "sku": "GR-ATTA-001",
                    "barcode": "890103000001",
                    "quantity": 2,
                    "unit_price_cents": 25000,
                    "tax_rate_basis_points": 500,
                    "tax_inclusive": True,
                    "base_amount_cents": 47619,
                    "tax_amount_cents": 2381,
                    "total_amount_cents": 50000,
                },
                {
                    "product_id": "prod-salt-1k",
                    "product_name": "Tata Salt Vacuum Evaporated 1kg",
                    "sku": "GR-SALT-002",
                    "barcode": "890103000002",
                    "quantity": 1,
                    "unit_price_cents": 2800,
                    "tax_rate_basis_points": 0,
                    "tax_inclusive": True,
                    "base_amount_cents": 2800,
                    "tax_amount_cents": 0,
                    "total_amount_cents": 2800,
                },
            ],
            "subtotal_cents": 50419,
            "tax_total_cents": 2381,
            "discount_cents": 0,
            "round_off_cents": 0,
            "total_cents": 52800,  # ₹528.00
            "payment_method": "UPI",
            "payment_status": "COMPLETED",
            "status": "COMPLETED",
            "created_by_user_id": "usr-demo-owner",
            "notes": "Walk-in retail checkout",
            "created_at": now - timedelta(hours=2),
            "updated_at": now - timedelta(hours=2),
        }
        await db.invoices.insert_one(demo_invoice)

        # Stock movement record
        await db.stock_movements.insert_many([
            {
                "movement_id": "mov-demo-001",
                "tenant_id": demo_tenant_id,
                "product_id": "prod-atta-5k",
                "movement_type": "SALE",
                "quantity": -2,
                "balance_after": 148,
                "reference_id": "INV-202611-0001",
                "notes": "Invoice checkout",
                "created_at": now - timedelta(hours=2),
            },
            {
                "movement_id": "mov-demo-002",
                "tenant_id": demo_tenant_id,
                "product_id": "prod-salt-1k",
                "movement_type": "SALE",
                "quantity": -1,
                "balance_after": 299,
                "reference_id": "INV-202611-0001",
                "notes": "Invoice checkout",
                "created_at": now - timedelta(hours=2),
            },
        ])
