from tests.conftest import TEST_ADMIN_EMAIL, TEST_ADMIN_PASSWORD
import pytest
from httpx import AsyncClient
from app.core.config import settings


@pytest.mark.asyncio
async def test_subscription_manager_limit_enforcement_and_dynamic_upgrade(client: AsyncClient):
    # 1. Register vendor with default "basic" plan (max 2 managers)
    reg_res = await client.post(
        f"{settings.API_V1_STR}/auth/register-vendor",
        json={
            "business_name": "Test Quota Retail",
            "email": "owner@quota.com",
            "password": "Password123!",
            "owner_name": "John Owner",
            "plan_id": "basic",
        },
    )
    assert reg_res.status_code == 201
    vendor_data = reg_res.json()
    vendor_headers = {"Authorization": f"Bearer {vendor_data['access_token']}"}

    # 2. Add Manager #1 -> Success
    m1_res = await client.post(
        f"{settings.API_V1_STR}/users/",
        headers=vendor_headers,
        json={
            "email": "manager1@quota.com",
            "full_name": "Manager One",
            "password": "Password123!",
            "role": "MANAGER",
        },
    )
    assert m1_res.status_code == 201

    # 3. Add Manager #2 -> Success (reaches max 2 managers)
    m2_res = await client.post(
        f"{settings.API_V1_STR}/users/",
        headers=vendor_headers,
        json={
            "email": "manager2@quota.com",
            "full_name": "Manager Two",
            "password": "Password123!",
            "role": "MANAGER",
        },
    )
    assert m2_res.status_code == 201

    # 4. Attempt to Add Manager #3 -> MUST BE BLOCKED with HTTP 403 Forbidden!
    m3_res = await client.post(
        f"{settings.API_V1_STR}/users/",
        headers=vendor_headers,
        json={
            "email": "manager3@quota.com",
            "full_name": "Manager Three",
            "password": "Password123!",
            "role": "MANAGER",
        },
    )
    assert m3_res.status_code == 403
    err_detail = m3_res.json()["detail"]
    assert err_detail["code"] == "SUBSCRIPTION_LIMIT_EXCEEDED"
    assert err_detail["current_count"] == 2
    assert err_detail["max_allowed"] == 2

    # 5. Super Admin dynamically updates "basic" plan to allow 3 managers (WITHOUT modifying source code)
    admin_login = await client.post(
        f"{settings.API_V1_STR}/auth/login",
        json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD},
    )
    admin_token = admin_login.json()["access_token"]
    admin_headers = {"Authorization": f"Bearer {admin_token}"}

    update_plan_res = await client.put(
        f"{settings.API_V1_STR}/super-admin/plans/basic",
        headers=admin_headers,
        json={"max_managers": 3},
    )
    assert update_plan_res.status_code == 200
    assert update_plan_res.json()["max_managers"] == 3

    # 6. Now Vendor attempts to create Manager #3 again -> MUST SUCCEED IMMEDIATELY!
    m3_retry = await client.post(
        f"{settings.API_V1_STR}/users/",
        headers=vendor_headers,
        json={
            "email": "manager3@quota.com",
            "full_name": "Manager Three",
            "password": "Password123!",
            "role": "MANAGER",
        },
    )
    assert m3_retry.status_code == 201
    assert m3_retry.json()["email"] == "manager3@quota.com"
