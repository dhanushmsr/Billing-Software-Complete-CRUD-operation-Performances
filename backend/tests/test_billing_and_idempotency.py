import pytest
from httpx import AsyncClient
from app.core.config import settings


@pytest.mark.asyncio
async def test_billing_checkout_stock_audit_idempotency_and_controlled_return(client: AsyncClient):
    # 1. Register vendor
    reg_res = await client.post(
        f"{settings.API_V1_STR}/auth/register-vendor",
        json={
            "business_name": "Mega Electronics",
            "email": "owner@electronics.com",
            "password": "Password123!",
            "owner_name": "Alex Tech",
        },
    )
    headers = {"Authorization": f"Bearer {reg_res.json()['access_token']}"}

    # 2. Create product with initial stock 50
    prod_res = await client.post(
        f"{settings.API_V1_STR}/catalog/products",
        headers=headers,
        json={
            "sku": "SKU-MONITOR-4K",
            "name_en": "UltraHD 4K 27-inch Monitor",
            "unit_price_cents": 2500000,  # ₹25,000.00
            "tax_rate_basis_points": 1800,  # 18% GST
            "tax_inclusive": True,
            "stock_quantity": 50,
            "industry_attributes": {"serial_number": "SN-M4K-001", "warranty_months": 36},
        },
    )
    assert prod_res.status_code == 201
    prod = prod_res.json()
    prod_id = prod["product_id"]

    # 3. Create invoice with 2 units using idempotency key "idemp-test-key-999"
    invoice_payload = {
        "idempotency_key": "idemp-test-key-999",
        "customer_name": "Tech Corp Ltd",
        "customer_phone": "9876543210",
        "payment_method": "UPI",
        "payment_status": "PAID",
        "items": [
            {
                "product_id": prod_id,
                "product_name": "UltraHD 4K 27-inch Monitor",
                "quantity": 2,
                "unit_price_cents": 2500000,
                "tax_rate_basis_points": 1800,
                "tax_inclusive": True,
                "discount_cents": 100000,  # ₹1,000 discount
            }
        ],
    }

    inv_res = await client.post(f"{settings.API_V1_STR}/billing/invoices", headers=headers, json=invoice_payload)
    assert inv_res.status_code == 201
    inv = inv_res.json()
    assert inv["invoice_number"].startswith("INV-")
    assert inv["total_cents"] == 5000000  # Total recalculation
    assert inv["status"] == "ISSUED"

    # 4. Check that stock decreased from 50 to 48
    prod_check = await client.get(f"{settings.API_V1_STR}/catalog/products", headers=headers)
    assert prod_check.json()[0]["stock_quantity"] == 48

    # 5. Idempotency test: submit the EXACT same payload with same idempotency_key
    inv_dup = await client.post(f"{settings.API_V1_STR}/billing/invoices", headers=headers, json=invoice_payload)
    assert inv_dup.status_code == 200 or inv_dup.status_code == 201
    dup_data = inv_dup.json()
    assert dup_data["invoice_id"] == inv["invoice_id"]  # Returns same invoice

    # Verify stock did NOT decrement again (must still be 48!)
    prod_check_2 = await client.get(f"{settings.API_V1_STR}/catalog/products", headers=headers)
    assert prod_check_2.json()[0]["stock_quantity"] == 48

    # 6. Controlled Return: Process return for invoice
    return_res = await client.post(
        f"{settings.API_V1_STR}/billing/invoices/{inv['invoice_id']}/return",
        headers=headers,
        json={"reason": "Customer changed mind, intact in box"},
    )
    assert return_res.status_code == 200
    returned_inv = return_res.json()
    assert returned_inv["status"] == "RETURNED"

    # Verify stock restored back to 50!
    prod_check_3 = await client.get(f"{settings.API_V1_STR}/catalog/products", headers=headers)
    assert prod_check_3.json()[0]["stock_quantity"] == 50
