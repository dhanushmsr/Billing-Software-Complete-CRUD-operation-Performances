from tests.conftest import TEST_ADMIN_EMAIL, TEST_ADMIN_PASSWORD
import hmac
import hashlib
import json
import pytest
from httpx import AsyncClient
from app.core.config import settings
from tests.gateway_helper import setup_gateway, KEY_SECRET, WEBHOOK_SECRET


@pytest.mark.asyncio
async def test_server_side_logout_token_revocation(client: AsyncClient):
    # 1. Login Super Admin
    login_res = await client.post(
        f"{settings.API_V1_STR}/auth/login",
        json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD},
    )
    assert login_res.status_code == 200
    token = login_res.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}

    # 2. Verify token works
    me_res = await client.get(f"{settings.API_V1_STR}/auth/me", headers=headers)
    assert me_res.status_code == 200

    # 3. Call Server-Side Logout -> Token gets added to revoked_tokens collection
    logout_res = await client.post(f"{settings.API_V1_STR}/auth/logout", headers=headers)
    assert logout_res.status_code == 200
    assert logout_res.json()["success"] is True

    # 4. Immediate Attempt to use the same token -> MUST BE REJECTED with HTTP 401 Unauthorized!
    rejected_res = await client.get(f"{settings.API_V1_STR}/auth/me", headers=headers)
    assert rejected_res.status_code == 401
    assert "revoked" in rejected_res.json()["detail"].lower()


@pytest.mark.asyncio
async def test_underpayment_attack_prevention(client: AsyncClient, mock_db):
    # 1. Register vendor and create an invoice for ₹1,000.00 (100,000 cents)
    reg_res = await client.post(
        f"{settings.API_V1_STR}/auth/register-vendor",
        json={
            "business_name": "Security Test Store",
            "email": "owner@sectest.com",
            "password": "Password123!",
            "owner_name": "Sec Officer",
        },
    )
    headers = {"Authorization": f"Bearer {reg_res.json()['access_token']}"}
    await setup_gateway(client, reg_res.json()["access_token"])

    inv_res = await client.post(
        f"{settings.API_V1_STR}/billing/invoices",
        headers=headers,
        json={
            "customer_name": "Target Customer",
            "payment_method": "UPI",
            "payment_status": "PENDING",
            "items": [
                {
                    "product_id": "p-sec-1",
                    "product_name": "High Value Equipment",
                    "quantity": 1,
                    "unit_price_cents": 100000,  # ₹1,000.00
                    "tax_rate_basis_points": 0,
                    "tax_inclusive": True,
                }
            ],
        },
    )
    inv = inv_res.json()
    invoice_id = inv["invoice_id"]
    assert inv["total_cents"] == 100000

    # 2. Attacker asks for an order of only ₹1.00 for a ₹1,000.00 invoice -> refused at order creation.
    order_res = await client.post(
        f"{settings.API_V1_STR}/payments/razorpay/create-order",
        headers=headers,
        json={"invoice_id": invoice_id, "amount_cents": 100},
    )
    assert order_res.status_code == 400

    # Defence in depth: even if an under-amount payment record existed (e.g. legacy data), verify must refuse it.
    order_id = "order_legacy_underpaid"
    await mock_db.payments.insert_one({
        "payment_id": "pay-legacy", "tenant_id": inv["tenant_id"], "invoice_id": invoice_id,
        "gateway_order_id": order_id, "gateway_payment_id": None, "amount_cents": 100, "currency": "INR",
        "provider": "RAZORPAY", "status": "CREATED",
    })

    # 3. Attacker signs the ₹1.00 order with valid HMAC signature
    payment_id = "pay_underpaid_999"
    valid_sig = hmac.new(
        KEY_SECRET.encode("utf-8"),
        f"{order_id}|{payment_id}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()

    # 4. Attempt to verify payment -> MUST BE REJECTED due to Underpayment check!
    verify_res = await client.post(
        f"{settings.API_V1_STR}/payments/razorpay/verify",
        headers=headers,
        json={
            "order_id": order_id,
            "payment_id": payment_id,
            "signature": valid_sig,
        },
    )
    assert verify_res.status_code == 400
    assert "Underpayment detected" in verify_res.json()["detail"]

    # 5. Check invoice status was NOT changed to PAID
    invoices_list = await client.get(f"{settings.API_V1_STR}/billing/invoices", headers=headers)
    assert invoices_list.json()[0]["payment_status"] == "PENDING"


@pytest.mark.asyncio
async def test_webhook_replay_attack_prevention(client: AsyncClient):
    reg = await client.post(f"{settings.API_V1_STR}/auth/register-vendor", json={
        "business_name": "Replay Store", "email": "owner@replay.example.com", "password": "Password123!", "owner_name": "Replay Owner"})
    gw = await setup_gateway(client, reg.json()["access_token"])
    # 1. Prepare webhook payload
    webhook_event = {
        "id": "evt_replay_test_12345",
        "event": "payment.captured",
        "payload": {
            "payment": {
                "entity": {
                    "id": "pay_replay_888",
                    "order_id": "order_non_existent",
                    "amount": 5000,
                    "status": "captured",
                }
            }
        },
    }
    raw_payload = json.dumps(webhook_event).encode("utf-8")
    webhook_sig = hmac.new(
        WEBHOOK_SECRET.encode("utf-8"),
        raw_payload,
        hashlib.sha256,
    ).hexdigest()

    headers = {
        "Content-Type": "application/json",
        "X-Razorpay-Signature": webhook_sig,
    }

    # 2. First Webhook Delivery -> Success
    res1 = await client.post(gw["webhook_url_path"], content=raw_payload, headers=headers)
    assert res1.status_code == 200
    assert res1.json()["status"] == "ok"

    # 3. Second Webhook Delivery (Replay Attack) -> Returns already_processed without re-executing
    res2 = await client.post(gw["webhook_url_path"], content=raw_payload, headers=headers)
    assert res2.status_code == 200
    assert res2.json()["status"] == "already_processed"
