"""End-to-end tests for Super Admin approval workflow on vendor self-registration."""
import pytest
from app.core.config import settings

API = settings.API_V1_STR
STRONG_PW = "StrongPass#2027!"


def _H(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


@pytest.mark.asyncio
async def test_registration_pending_login_blocked_until_super_admin_approves(client, mock_db, super_admin_token):
    # 1. Self-register a new vendor -> PENDING_APPROVAL, no tokens issued
    reg = await client.post(
        f"{API}/auth/register-vendor",
        json={
            "business_name": "Pending Mart",
            "email": "pending.owner@example.com",
            "password": STRONG_PW,
            "owner_name": "Pending Owner",
            "plan_id": "pro_max",
        },
    )
    assert reg.status_code == 201, reg.text
    body = reg.json()
    assert body["status"] == "PENDING_APPROVAL"
    assert body["requires_approval"] is True
    assert body["plan_id"] == "basic"
    assert "access_token" not in body
    assert "refresh_token" not in body
    tenant_id = body["tenant_id"]

    # 2. Wrong password still returns generic 401 (no account status enumeration)
    wrong = await client.post(f"{API}/auth/login", json={"email": "pending.owner@example.com", "password": "WrongPassword1!"})
    assert wrong.status_code == 401

    # 3. Correct password before approval returns 403 pending approval
    blocked = await client.post(f"{API}/auth/login", json={"email": "pending.owner@example.com", "password": STRONG_PW})
    assert blocked.status_code == 403
    assert "pending" in blocked.json()["detail"].lower()
    assert "approval" in blocked.json()["detail"].lower()

    # 4. Super Admin can list pending registrations
    pending_list = await client.get(f"{API}/super-admin/vendors?status=PENDING_APPROVAL", headers=_H(super_admin_token))
    assert pending_list.status_code == 200
    assert any(v["tenant_id"] == tenant_id and v["status"] == "PENDING_APPROVAL" for v in pending_list.json())

    # 5. Super Admin approves the vendor
    approve = await client.post(f"{API}/super-admin/vendors/{tenant_id}/approve", headers=_H(super_admin_token))
    assert approve.status_code == 200, approve.text
    assert approve.json()["status"] == "ACTIVE"

    sub = await mock_db.subscriptions.find_one({"tenant_id": tenant_id})
    assert sub["status"] == "ACTIVE"
    assert await mock_db.audit_logs.find_one({"tenant_id": tenant_id, "action": "VENDOR_APPROVED_BY_SUPER_ADMIN"})

    # 6. Now owner can log in and access authenticated endpoints
    ok_login = await client.post(f"{API}/auth/login", json={"email": "pending.owner@example.com", "password": STRONG_PW})
    assert ok_login.status_code == 200, ok_login.text
    owner_token = ok_login.json()["access_token"]
    me = await client.get(f"{API}/auth/me", headers=_H(owner_token))
    assert me.status_code == 200

    # 7. Non-Super-Admin cannot approve/reject vendors
    forbid_a = await client.post(f"{API}/super-admin/vendors/{tenant_id}/approve", headers=_H(owner_token))
    forbid_r = await client.post(f"{API}/super-admin/vendors/{tenant_id}/reject", headers=_H(owner_token), json={"reason": "no"})
    assert forbid_a.status_code == 403
    assert forbid_r.status_code == 403

    # 8. Moving an active tenant back to PENDING_APPROVAL immediately blocks its existing token
    upd = await client.put(
        f"{API}/super-admin/vendors/{tenant_id}/status?new_status=PENDING_APPROVAL",
        headers=_H(super_admin_token),
    )
    assert upd.status_code == 200
    me_after = await client.get(f"{API}/auth/me", headers=_H(owner_token))
    assert me_after.status_code in (401, 403)


@pytest.mark.asyncio
async def test_super_admin_reject_vendor_blocks_login_with_reason(client, mock_db, super_admin_token):
    reg = await client.post(
        f"{API}/auth/register-vendor",
        json={
            "business_name": "Reject Shop",
            "email": "reject.owner@example.com",
            "password": STRONG_PW,
            "owner_name": "Reject Owner",
        },
    )
    assert reg.status_code == 201
    tenant_id = reg.json()["tenant_id"]

    rej = await client.post(
        f"{API}/super-admin/vendors/{tenant_id}/reject",
        headers=_H(super_admin_token),
        json={"reason": "Invalid GST registration details"},
    )
    assert rej.status_code == 200
    assert rej.json()["status"] == "REJECTED"
    assert rej.json()["rejection_reason"] == "Invalid GST registration details"

    sub = await mock_db.subscriptions.find_one({"tenant_id": tenant_id})
    assert sub["status"] == "REJECTED"
    assert await mock_db.audit_logs.find_one({"tenant_id": tenant_id, "action": "VENDOR_REJECTED_BY_SUPER_ADMIN"})

    denied = await client.post(f"{API}/auth/login", json={"email": "reject.owner@example.com", "password": STRONG_PW})
    assert denied.status_code == 403
    assert "rejected" in denied.json()["detail"].lower()
    assert "Invalid GST registration details" in denied.json()["detail"]

    # Super Admin can later approve a previously rejected vendor if rectified
    approve = await client.post(f"{API}/super-admin/vendors/{tenant_id}/approve", headers=_H(super_admin_token))
    assert approve.status_code == 200
    assert approve.json()["status"] == "ACTIVE"
    assert approve.json()["rejection_reason"] == ""
    ok_login = await client.post(f"{API}/auth/login", json={"email": "reject.owner@example.com", "password": STRONG_PW})
    assert ok_login.status_code == 200
