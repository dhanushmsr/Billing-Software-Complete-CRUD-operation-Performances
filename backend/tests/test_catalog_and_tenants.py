import pytest
from httpx import AsyncClient
from app.core.config import settings


@pytest.mark.asyncio
async def test_category_and_product_crud_lifecycle(client: AsyncClient):
    """
    Verifies full lifecycle of categories and products in SaaS multi-tenant mode:
    1. Register vendor.
    2. Create category.
    3. List categories.
    4. Create product with tax, prices, and initial stock.
    5. Retrieve product by ID and verify fields.
    6. Update product prices and details.
    7. Search product by name and SKU.
    8. Filter by low-stock threshold.
    9. Delete (soft-delete) product.
    """
    # 1. Register vendor
    vendor_reg = await client.post(
        f"{settings.API_V1_STR}/auth/register-vendor",
        json={
            "business_name": "Apex Electronics Pvt Ltd",
            "email": "owner@apexelectronics.com",
            "password": "SecurePassword#2026",
            "owner_name": "Apex Owner",
            "phone": "+91 9988776655",
            "industry_type": "electronics",
            "plan_id": "pro",
        },
    )
    assert vendor_reg.status_code == 201
    token = vendor_reg.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}

    # 2. Create Category
    cat_res = await client.post(
        f"{settings.API_V1_STR}/catalog/categories",
        headers=headers,
        json={"name": "Smartphones & Tablets", "description": "Mobile devices"},
    )
    assert cat_res.status_code == 201
    cat_id = cat_res.json()["category_id"]
    assert cat_res.json()["name"] == "Smartphones & Tablets"

    # 3. List Categories
    cats_list_res = await client.get(f"{settings.API_V1_STR}/catalog/categories", headers=headers)
    assert cats_list_res.status_code == 200
    assert any(c["category_id"] == cat_id for c in cats_list_res.json())

    # 4. Create Product
    prod_payload = {
        "category_id": cat_id,
        "sku": "PH-S24-ULTRA",
        "barcode": "8806091827364",
        "name_en": "Samsung Galaxy S24 Ultra 256GB",
        "name_secondary": "சாம்சங் கேலக்ஸி S24",
        "unit": "PCS",
        "unit_price_cents": 12999900,  # ₹129,999.00
        "purchase_price_cents": 11000000,
        "tax_rate_basis_points": 1800,  # 18% GST
        "tax_inclusive": True,
        "stock_quantity": 5,  # Low stock
        "min_stock_alert": 10,
        "industry_attributes": {"ram": "12GB", "storage": "256GB"},
    }
    prod_res = await client.post(
        f"{settings.API_V1_STR}/catalog/products",
        headers=headers,
        json=prod_payload,
    )
    assert prod_res.status_code == 201
    prod = prod_res.json()
    prod_id = prod["product_id"]
    assert prod["sku"] == "PH-S24-ULTRA"
    assert prod["stock_quantity"] == 5

    # 5. Get Product by ID
    get_prod = await client.get(f"{settings.API_V1_STR}/catalog/products/{prod_id}", headers=headers)
    assert get_prod.status_code == 200
    assert get_prod.json()["name_en"] == "Samsung Galaxy S24 Ultra 256GB"

    # 6. Update Product
    update_res = await client.put(
        f"{settings.API_V1_STR}/catalog/products/{prod_id}",
        headers=headers,
        json={"unit_price_cents": 12499900, "name_secondary": "Samsung Flagship Ultra"},
    )
    assert update_res.status_code == 200
    assert update_res.json()["unit_price_cents"] == 12499900
    assert update_res.json()["name_secondary"] == "Samsung Flagship Ultra"

    # 7. Search Product
    search_res = await client.get(
        f"{settings.API_V1_STR}/catalog/products",
        headers=headers,
        params={"search": "S24 Ultra"},
    )
    assert search_res.status_code == 200
    assert len(search_res.json()) >= 1
    assert search_res.json()[0]["product_id"] == prod_id

    # 8. Filter by low-stock threshold
    low_stock_res = await client.get(
        f"{settings.API_V1_STR}/catalog/products",
        headers=headers,
        params={"low_stock_only": True},
    )
    assert low_stock_res.status_code == 200
    assert any(p["product_id"] == prod_id for p in low_stock_res.json())

    # 9. Delete Product (Soft delete)
    del_res = await client.delete(f"{settings.API_V1_STR}/catalog/products/{prod_id}", headers=headers)
    assert del_res.status_code == 200

    # Verify no longer returned in active list
    active_res = await client.get(f"{settings.API_V1_STR}/catalog/products", headers=headers)
    assert not any(p["product_id"] == prod_id for p in active_res.json())


@pytest.mark.asyncio
async def test_tenant_profile_and_subscription_endpoints(client: AsyncClient):
    """Verifies tenant profile viewing, updating, and subscription quota check."""
    vendor_reg = await client.post(
        f"{settings.API_V1_STR}/auth/register-vendor",
        json={
            "business_name": "Zenith Supermarket Chains",
            "email": "director@zenithchains.com",
            "password": "SecurePassword#2026",
            "owner_name": "Zenith Director",
            "phone": "+91 9123456789",
            "industry_type": "supermarket",
            "plan_id": "pro",
        },
    )
    assert vendor_reg.status_code == 201
    token = vendor_reg.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}

    # 1. Get Profile
    profile_res = await client.get(f"{settings.API_V1_STR}/tenants/profile", headers=headers)
    assert profile_res.status_code == 200
    prof = profile_res.json()
    assert prof["business_name"] == "Zenith Supermarket Chains"
    assert prof["plan_id"] == "basic"

    # 2. Update Profile
    update_profile = await client.put(
        f"{settings.API_V1_STR}/tenants/profile",
        headers=headers,
        json={
            "business_name": "Zenith Mega Supermarket & Hypermarket",
            "tax_id": "33BBBBB1111B1Z9",
            "currency_code": "INR",
            "currency_symbol": "₹",
        },
    )
    assert update_profile.status_code == 200
    assert update_profile.json()["business_name"] == "Zenith Mega Supermarket & Hypermarket"
    assert update_profile.json()["tax_id"] == "33BBBBB1111B1Z9"

    # 3. Get Subscription details & manager quota
    sub_res = await client.get(f"{settings.API_V1_STR}/tenants/subscription", headers=headers)
    assert sub_res.status_code == 200
    sub_data = sub_res.json()
    assert sub_data["plan_id"] == "basic"
    assert sub_data["max_managers"] == 2
    assert sub_data["active_managers_count"] == 0
