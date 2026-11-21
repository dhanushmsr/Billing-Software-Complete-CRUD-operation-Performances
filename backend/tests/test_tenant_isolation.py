import pytest
from httpx import AsyncClient
from app.core.config import settings


@pytest.mark.asyncio
async def test_tenant_data_isolation(client: AsyncClient):
    # 1. Register Vendor A
    res_a = await client.post(
        f"{settings.API_V1_STR}/auth/register-vendor",
        json={
            "business_name": "Store Alpha",
            "email": "owner@alpha.com",
            "password": "Password123!",
            "owner_name": "Alice Alpha",
        },
    )
    assert res_a.status_code == 201
    token_a = res_a.json()["access_token"]
    headers_a = {"Authorization": f"Bearer {token_a}"}

    # 2. Register Vendor B
    res_b = await client.post(
        f"{settings.API_V1_STR}/auth/register-vendor",
        json={
            "business_name": "Store Beta",
            "email": "owner@beta.com",
            "password": "Password123!",
            "owner_name": "Bob Beta",
        },
    )
    assert res_b.status_code == 201
    token_b = res_b.json()["access_token"]
    headers_b = {"Authorization": f"Bearer {token_b}"}

    # 3. Vendor A creates a product with SKU "SKU-SHARED-001"
    prod_a_res = await client.post(
        f"{settings.API_V1_STR}/catalog/products",
        headers=headers_a,
        json={
            "sku": "SKU-SHARED-001",
            "name_en": "Alpha Exclusive Widget",
            "unit_price_cents": 5000,
            "stock_quantity": 100,
        },
    )
    assert prod_a_res.status_code == 201
    prod_a = prod_a_res.json()

    # 4. Vendor B creates product with SAME SKU "SKU-SHARED-001" -> MUST SUCCEED (tenant scoped!)
    prod_b_res = await client.post(
        f"{settings.API_V1_STR}/catalog/products",
        headers=headers_b,
        json={
            "sku": "SKU-SHARED-001",
            "name_en": "Beta Exclusive Gadget",
            "unit_price_cents": 9000,
            "stock_quantity": 50,
        },
    )
    assert prod_b_res.status_code == 201
    prod_b = prod_b_res.json()

    # 5. Vendor A lists products -> MUST ONLY see Alpha products
    list_a = await client.get(f"{settings.API_V1_STR}/catalog/products", headers=headers_a)
    assert list_a.status_code == 200
    items_a = list_a.json()
    assert len(items_a) == 1
    assert items_a[0]["name_en"] == "Alpha Exclusive Widget"

    # 6. Vendor B lists products -> MUST ONLY see Beta products
    list_b = await client.get(f"{settings.API_V1_STR}/catalog/products", headers=headers_b)
    assert list_b.status_code == 200
    items_b = list_b.json()
    assert len(items_b) == 1
    assert items_b[0]["name_en"] == "Beta Exclusive Gadget"

    # 7. Vendor B attempts to update Vendor A's product -> MUST BE 404 NOT FOUND (tenant isolation)
    hack_res = await client.put(
        f"{settings.API_V1_STR}/catalog/products/{prod_a['product_id']}",
        headers=headers_b,
        json={"name_en": "Hacked Name"},
    )
    assert hack_res.status_code == 404
