import hmac
import hashlib
import json
import pytest
from httpx import AsyncClient
from app.core.config import settings
from tests.gateway_helper import setup_gateway, KEY_SECRET, WEBHOOK_SECRET


@pytest.mark.asyncio
async def test_razorpay_order_signature_verification_and_webhook(client: AsyncClient):
    # 1. Register vendor and create invoice
    reg_res = await client.post(
        f"{settings.API_V1_STR}/auth/register-vendor",
        json={
            "business_name": "Fashion Boutique",
            "email": "owner@boutique.com",
            "password": "Password123!",
            "owner_name": "Clara Style",
        },
    )
    headers = {"Authorization": f"Bearer {reg_res.json()['access_token']}"}
    gw = await setup_gateway(client, reg_res.json()["access_token"])

    inv_res = await client.post(
        f"{settings.API_V1_STR}/billing/invoices",
        headers=headers,
        json={
            "payment_method": "UPI",
            "payment_status": "PENDING",
            "items": [
                {
                    "product_id": "p-1",
                    "product_name": "Silk Scarf",
                    "quantity": 1,
                    "unit_price_cents": 150000,
                    "tax_rate_basis_points": 500,
                    "tax_inclusive": True,
                }
            ],
        },
    )
    inv = inv_res.json()
    assert inv["payment_status"] == "PENDING"

    # 2. Create Razorpay Order
    order_res = await client.post(
        f"{settings.API_V1_STR}/payments/razorpay/create-order",
        headers=headers,
        json={
            "invoice_id": inv["invoice_id"],
            "amount_cents": inv["total_cents"],
        },
    )
    assert order_res.status_code == 200
    order = order_res.json()
    order_id = order["order_id"]

    # 3. Simulate Invalid Signature Verification -> MUST FAIL with HTTP 400
    fail_res = await client.post(
        f"{settings.API_V1_STR}/payments/razorpay/verify",
        headers=headers,
        json={
            "order_id": order_id,
            "payment_id": "pay_fake123",
            "signature": "forged_invalid_signature_hash",
        },
    )
    assert fail_res.status_code == 400

    # 4. Generate Valid HMAC-SHA256 Signature
    payment_id = "pay_valid987654"
    valid_sig = hmac.new(
        KEY_SECRET.encode("utf-8"),
        f"{order_id}|{payment_id}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()

    verify_res = await client.post(
        f"{settings.API_V1_STR}/payments/razorpay/verify",
        headers=headers,
        json={
            "order_id": order_id,
            "payment_id": payment_id,
            "signature": valid_sig,
        },
    )
    assert verify_res.status_code == 200
    assert verify_res.json()["verified"] is True

    # 5. Check invoice status was updated to PAID
    invoices_list = await client.get(f"{settings.API_V1_STR}/billing/invoices", headers=headers)
    assert invoices_list.json()[0]["payment_status"] == "PAID"

    # 6. Test Public Webhook Endpoint with Valid HMAC Signature
    webhook_event = {
        "event": "payment.captured",
        "payload": {
            "payment": {
                "entity": {
                    "id": "pay_webhook_capture_123",
                    "order_id": order_id,
                    "amount": 150000,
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

    wh_res = await client.post(
        gw["webhook_url_path"],
        content=raw_payload,
        headers={
            "Content-Type": "application/json",
            "X-Razorpay-Signature": webhook_sig,
        },
    )
    assert wh_res.status_code == 200
    assert wh_res.json()["status"] == "ok"
