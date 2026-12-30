import pytest
from httpx import AsyncClient
from app.core.config import settings


@pytest.mark.asyncio
async def test_super_admin_vendor_profile_edit_and_password_reset(
    client: AsyncClient,
    super_admin_token: str,
    vendor_token: str,
):
    sa_headers = {"Authorization": f"Bearer {super_admin_token}"}

    # 1. List vendors and locate our registered vendor
    vendors_res = await client.get(f"{settings.API_V1_STR}/super-admin/vendors", headers=sa_headers)
    assert vendors_res.status_code == 200
    vendors = vendors_res.json()
    assert len(vendors) >= 1
    tenant_id = vendors[0]["tenant_id"]

    # 2. Edit vendor profile & plan
    upd_res = await client.put(
        f"{settings.API_V1_STR}/super-admin/vendors/{tenant_id}",
        headers=sa_headers,
        json={
            "business_name": "Updated Global Retail",
            "phone": "+91 99887 76655",
            "address": "123 Anna Salai, Chennai",
            "plan_id": "basic",
            "status": "ACTIVE",
        },
    )
    assert upd_res.status_code == 200
    updated = upd_res.json()
    assert updated["business_name"] == "Updated Global Retail"
    assert updated["plan_id"] == "basic"

    # 3. List vendor users & edit user name
    users_res = await client.get(f"{settings.API_V1_STR}/super-admin/vendors/{tenant_id}/users", headers=sa_headers)
    assert users_res.status_code == 200
    users = users_res.json()
    assert len(users) >= 1
    owner_user = users[0]

    u_upd = await client.put(
        f"{settings.API_V1_STR}/super-admin/vendors/{tenant_id}/users/{owner_user['user_id']}",
        headers=sa_headers,
        json={"full_name": "John Updated"},
    )
    assert u_upd.status_code == 200
    assert u_upd.json()["full_name"] == "John Updated"

    # 4. Reset vendor password (auto-generated temporary password)
    reset_res = await client.post(
        f"{settings.API_V1_STR}/super-admin/vendors/{tenant_id}/reset-password",
        headers=sa_headers,
        json={"user_id": owner_user["user_id"], "require_change_on_login": True},
    )
    assert reset_res.status_code == 200
    reset_data = reset_res.json()
    assert "temporary_password" in reset_data
    temp_pw = reset_data["temporary_password"]
    assert len(temp_pw) >= 12

    # 5. Old vendor token should now be revoked
    old_me = await client.get(
        f"{settings.API_V1_STR}/catalog/products",
        headers={"Authorization": f"Bearer {vendor_token}"},
    )
    assert old_me.status_code == 401

    # 6. Login with the temporary password succeeds and flags must_change_password
    login_res = await client.post(
        f"{settings.API_V1_STR}/auth/login",
        json={"email": owner_user["email"], "password": temp_pw},
    )
    assert login_res.status_code == 200
    assert login_res.json()["must_change_password"] is True


@pytest.mark.asyncio
async def test_product_images_and_bulk_upload(
    client: AsyncClient,
    vendor_token: str,
):
    headers = {"Authorization": f"Bearer {vendor_token}"}

    # 1. Single product create with image_url (data URI)
    sample_png_b64 = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
    create_res = await client.post(
        f"{settings.API_V1_STR}/catalog/products",
        headers=headers,
        json={
            "sku": "IMG-001",
            "name_en": "Basmati Rice 1kg",
            "unit": "KG",
            "unit_price_cents": 12000,
            "tax_rate_basis_points": 500,
            "stock_quantity": 25,
            "image_url": sample_png_b64,
        },
    )
    assert create_res.status_code == 201
    assert create_res.json()["image_url"] == sample_png_b64

    # 2. Bulk upload with mixed image_url (https + data URI) and duplicate_strategy=update
    bulk_res = await client.post(
        f"{settings.API_V1_STR}/catalog/products/bulk",
        headers=headers,
        json={
            "duplicate_strategy": "update",
            "products": [
                {
                    "sku": "IMG-001",
                    "name_en": "Basmati Rice Premium 1kg",
                    "unit": "KG",
                    "unit_price_cents": 13500,
                    "tax_rate_basis_points": 500,
                    "stock_quantity": 25,
                    "image_url": sample_png_b64,
                },
                {
                    "sku": "IMG-002",
                    "name_en": "Organic Honey 500g",
                    "unit": "PCS",
                    "unit_price_cents": 29900,
                    "tax_rate_basis_points": 1200,
                    "stock_quantity": 40,
                    "image_url": "https://example.com/honey.jpg",
                },
            ],
        },
    )
    assert bulk_res.status_code == 200
    body = bulk_res.json()
    assert body["success"] is True
    assert body["imported_count"] == 1
    assert body["updated_count"] == 1

    # 3. Verify products list includes images
    list_res = await client.get(f"{settings.API_V1_STR}/catalog/products", headers=headers)
    assert list_res.status_code == 200
    by_sku = {p["sku"]: p for p in list_res.json()}
    assert by_sku["IMG-001"]["name_en"] == "Basmati Rice Premium 1kg"
    assert by_sku["IMG-001"]["image_url"] == sample_png_b64
    assert by_sku["IMG-002"]["image_url"] == "https://example.com/honey.jpg"


@pytest.mark.asyncio
async def test_super_admin_create_vendor_with_temp_password(
    client: AsyncClient,
    super_admin_token: str,
):
    sa_headers = {"Authorization": f"Bearer {super_admin_token}"}
    create_res = await client.post(
        f"{settings.API_V1_STR}/super-admin/vendors",
        headers=sa_headers,
        json={
            "business_name": "Sunrise Mart",
            "owner_name": "Arun Kumar",
            "email": "arun@sunrisemart.test",
            "phone": "+91 98765 43210",
            "plan_id": "basic",
        },
    )
    assert create_res.status_code == 201
    data = create_res.json()
    assert data["tenant"]["business_name"] == "Sunrise Mart"
    assert data["must_change_password"] is False
    temp_pw = data["temporary_password"]

    # Vendor can log in with temp password and immediately add a product without being blocked
    login_res = await client.post(
        f"{settings.API_V1_STR}/auth/login",
        json={"email": "arun@sunrisemart.test", "password": temp_pw},
    )
    assert login_res.status_code == 200
    assert login_res.json()["must_change_password"] is False
    token = login_res.json()["access_token"]

    prod_res = await client.post(
        f"{settings.API_V1_STR}/catalog/products",
        headers={"Authorization": f"Bearer {token}"},
        json={
            "sku": "SUN-001",
            "name_en": "Idly Batter 1kg",
            "unit": "PCS",
            "unit_price_cents": 6500,
            "stock_quantity": 20,
        },
    )
    assert prod_res.status_code == 201

