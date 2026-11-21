import hashlib
import json
import pytest
from httpx import AsyncClient
from app.core.config import settings


@pytest.mark.asyncio
async def test_standalone_to_saas_migration_wizard(client: AsyncClient):
    # 1. Register vendor
    reg_res = await client.post(
        f"{settings.API_V1_STR}/auth/register-vendor",
        json={
            "business_name": "Migrating Grocery",
            "email": "owner@migrating.com",
            "password": "Password123!",
            "owner_name": "Mohan Lal",
        },
    )
    headers = {"Authorization": f"Bearer {reg_res.json()['access_token']}"}

    # 2. Build standalone export data
    backup_payload = {
        "version": "1.0.0",
        "exported_at": "2026-11-21T10:00:00.000Z",
        "business_profile": {
            "name": "Migrating Grocery",
            "tax_id": "33AABCM1234K1ZX",
            "currency_code": "INR",
        },
        "categories": [
            {"id": "cat-local-1", "name": "Beverages", "description": "Drinks and juices"},
            {"id": "cat-local-2", "name": "Snacks", "description": "Biscuits and chips"},
        ],
        "products": [
            {
                "id": "prod-local-1",
                "category_id": "cat-local-1",
                "sku": "SKU-ORANGE-JUICE",
                "barcode": "8901234567890",
                "name_en": "Fresh Orange Juice 1L",
                "unit": "BTL",
                "unit_price_cents": 12000,
                "purchase_price_cents": 8000,
                "tax_rate_basis_points": 1200,
                "stock_quantity": 40,
                "industry_attributes_json": '{"is_weighed": false}',
            }
        ],
        "invoices": [
            {
                "id": "inv-local-1",
                "invoice_number": "INV-202611-0001",
                "customer_name": "Ramesh",
                "subtotal_cents": 12000,
                "tax_cents": 1440,
                "discount_cents": 0,
                "total_cents": 13440,
                "paid_cents": 13440,
                "payment_method": "CASH",
                "items": [
                    {
                        "product_id": "prod-local-1",
                        "product_name": "Fresh Orange Juice 1L",
                        "quantity": 1,
                        "unit_price_cents": 12000,
                        "tax_rate_basis_points": 1200,
                        "tax_cents": 1440,
                        "line_total_cents": 12000,
                    }
                ],
            }
        ],
    }

    # 3. Compute SHA256 checksum
    canonical_json = json.dumps(backup_payload, sort_keys=True)
    valid_checksum = hashlib.sha256(canonical_json.encode("utf-8")).hexdigest()

    # 4. Tampered Checksum -> MUST BE REJECTED with HTTP 400
    tampered_payload = dict(backup_payload)
    tampered_payload["checksum_sha256"] = "f" * 64
    fail_res = await client.post(
        f"{settings.API_V1_STR}/migration/import-standalone",
        headers=headers,
        json=tampered_payload,
    )
    assert fail_res.status_code == 400
    assert "Integrity verification failed" in fail_res.json()["detail"]

    # 5. Valid Import -> MUST SUCCEED
    valid_import_payload = dict(backup_payload)
    valid_import_payload["checksum_sha256"] = valid_checksum
    success_res = await client.post(
        f"{settings.API_V1_STR}/migration/import-standalone",
        headers=headers,
        json=valid_import_payload,
    )
    assert success_res.status_code == 200
    res_data = success_res.json()
    assert res_data["success"] is True
    assert res_data["categories_imported"] == 2
    assert res_data["products_imported"] == 1
    assert res_data["invoices_imported"] == 1

    # 6. Verify imported products are now live in tenant's cloud catalog
    prods_res = await client.get(f"{settings.API_V1_STR}/catalog/products", headers=headers)
    assert prods_res.status_code == 200
    prods = prods_res.json()
    assert len(prods) == 1
    assert prods[0]["sku"] == "SKU-ORANGE-JUICE"
    assert prods[0]["stock_quantity"] == 40
