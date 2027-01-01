from tests.conftest import TEST_ADMIN_EMAIL, TEST_ADMIN_PASSWORD
import pytest
from httpx import AsyncClient
from app.core.config import settings


@pytest.mark.asyncio
async def test_super_admin_login(client: AsyncClient):
    response = await client.post(
        f"{settings.API_V1_STR}/auth/login",
        json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD},
    )
    assert response.status_code == 200
    data = response.json()
    assert data["role"] == "SUPER_ADMIN"
    assert "access_token" in data
    assert data["email"] == TEST_ADMIN_EMAIL


@pytest.mark.asyncio
async def test_vendor_registration_and_login(client: AsyncClient, mock_db):
    # 1. Register new vendor
    reg_payload = {
        "business_name": "Apex Pharmacy Pvt Ltd",
        "legal_name": "Apex Healthcare Solutions",
        "email": "owner@apexpharmacy.com",
        "password": "SecurePassword123!",
        "owner_name": "Dr. Rajesh Kumar",
        "phone": "+91 98888 12345",
        "tax_id": "33AABCU9603R1ZX",
        "industry_type": "pharmacy",
        "plan_id": "basic",
    }
    reg_res = await client.post(f"{settings.API_V1_STR}/auth/register-vendor", json=reg_payload)
    assert reg_res.status_code == 201
    data = reg_res.json()
    assert data["status"] == "PENDING_APPROVAL"
    assert data["requires_approval"] is True
    assert data["tenant_id"].startswith("tnt-")
    assert "access_token" not in data

    # Login must be denied until Super Admin approves the tenant
    pending_login = await client.post(
        f"{settings.API_V1_STR}/auth/login",
        json={"email": "owner@apexpharmacy.com", "password": "SecurePassword123!"},
    )
    assert pending_login.status_code == 403

    # Simulate Super Admin approval
    await mock_db.tenants.update_one({"tenant_id": data["tenant_id"]}, {"$set": {"status": "ACTIVE"}})
    await mock_db.subscriptions.update_one({"tenant_id": data["tenant_id"]}, {"$set": {"status": "ACTIVE"}})

    # 2. Login with registered vendor credentials
    login_res = await client.post(
        f"{settings.API_V1_STR}/auth/login",
        json={"email": "owner@apexpharmacy.com", "password": "SecurePassword123!"},
    )
    assert login_res.status_code == 200
    login_data = login_res.json()
    assert login_data["role"] == "VENDOR_OWNER"
    assert login_data["tenant_id"] == data["tenant_id"]

    # 3. Test /me profile endpoint
    headers = {"Authorization": f"Bearer {login_data['access_token']}"}
    me_res = await client.get(f"{settings.API_V1_STR}/auth/me", headers=headers)
    assert me_res.status_code == 200
    me_data = me_res.json()
    assert me_data["email"] == "owner@apexpharmacy.com"
    assert me_data["role"] == "VENDOR_OWNER"


@pytest.mark.asyncio
async def test_offline_download_flow(client: AsyncClient):
    # 1. Request standalone Windows offline download
    dl_payload = {
        "business_name": "Apex Retail Mart",
        "email": "retail@apexretail.com",
        "phone": "+91 95669 60500",
    }
    res = await client.post(f"{settings.API_V1_STR}/auth/request-offline-download", json=dl_payload)
    assert res.status_code == 200
    data = res.json()
    assert data["success"] is True
    assert data["download_url"] == "/downloads/UniversalBilling-Standalone-Windows.exe"
    assert data["api_download_url"] == "/api/v1/auth/download-standalone"

    # 2. Test direct binary download endpoint
    file_res = await client.get(f"{settings.API_V1_STR}/auth/download-standalone")
    assert file_res.status_code == 200
    assert len(file_res.content) > 1000
    assert "application/vnd.microsoft.portable-executable" in file_res.headers.get("content-type", "")

