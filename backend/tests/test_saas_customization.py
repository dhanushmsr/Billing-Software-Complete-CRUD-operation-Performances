import pytest
from httpx import AsyncClient
from datetime import datetime, timezone

from app.services.excel_service import (
    generate_product_template,
    parse_and_validate_products_excel,
    export_products_to_excel,
    export_invoices_to_excel,
)


@pytest.mark.asyncio
async def test_excel_service_template_generation():
    template_bytes = generate_product_template()
    assert template_bytes is not None
    assert template_bytes.startswith(b"PK\x03\x04")  # Valid xlsx / zip magic bytes

    # Parsing the freshly generated template (has 2 sample rows)
    rows, errors = parse_and_validate_products_excel(template_bytes)
    assert len(errors) == 0
    assert len(rows) == 2
    assert rows[0]["sku"] == "PRD-001"
    assert rows[0]["unit_price_cents"] == 1250
    assert rows[0]["tax_rate_basis_points"] == 1800
    assert rows[0]["tax_inclusive"] is True


@pytest.mark.asyncio
async def test_excel_service_sanitization_and_validation():
    # Test formula injection protection
    from app.services.excel_service import sanitize_cell_value
    assert sanitize_cell_value("=cmd|' /C calc'!A0") == "'=cmd|' /C calc'!A0"
    assert sanitize_cell_value("+12345") == "'+12345"
    assert sanitize_cell_value("@SUM(A1:A10)") == "'@SUM(A1:A10)"
    assert sanitize_cell_value("Normal Name") == "Normal Name"


@pytest.mark.asyncio
async def test_excel_export_products_and_invoices():
    sample_products = [
        {
            "sku": "SKU-001",
            "name_en": "Test Product",
            "barcode": "123456",
            "unit": "PCS",
            "unit_price_cents": 1000,
            "purchase_price_cents": 600,
            "tax_rate_basis_points": 1800,
            "tax_inclusive": True,
            "stock_quantity": 42,
            "min_stock_alert": 5,
            "is_active": True,
        }
    ]
    p_bytes = export_products_to_excel(sample_products)
    assert p_bytes.startswith(b"PK\x03\x04")

    sample_invoices = [
        {
            "invoice_number": "INV-202611-0001",
            "customer_name": "Alice Corp",
            "customer_phone": "9876543210",
            "payment_method": "UPI",
            "payment_status": "PAID",
            "subtotal_cents": 1000,
            "tax_cents": 180,
            "discount_cents": 0,
            "total_cents": 1180,
            "paid_cents": 1180,
            "status": "ISSUED",
            "created_at": datetime.now(timezone.utc),
        }
    ]
    inv_bytes = export_invoices_to_excel(sample_invoices)
    assert inv_bytes.startswith(b"PK\x03\x04")


@pytest.mark.asyncio
async def test_feature_registry_and_entitlements(client: AsyncClient, super_admin_token: str, vendor_token: str):
    # 1. Super Admin inspects feature registry
    res = await client.get(
        "/api/v1/super-admin/features",
        headers={"Authorization": f"Bearer {super_admin_token}"},
    )
    assert res.status_code == 200
    features = res.json()
    assert len(features) >= 10
    feature_ids = [f["feature_id"] for f in features]
    assert "inventory.excel_import" in feature_ids
    assert "inventory.stock_tracking" in feature_ids
    assert "invoice.custom_designer" in feature_ids

    # 2. Vendor gets own entitlements summary
    res_ent = await client.get(
        "/api/v1/tenants/me/entitlements",
        headers={"Authorization": f"Bearer {vendor_token}"},
    )
    assert res_ent.status_code == 200
    data = res_ent.json()
    assert "plan_id" in data
    assert "features" in data
    assert "limits" in data


@pytest.mark.asyncio
async def test_tenant_settings_and_inventory_toggle(client: AsyncClient, vendor_token: str):
    # 1. Get current tenant settings
    res = await client.get(
        "/api/v1/tenants/settings",
        headers={"Authorization": f"Bearer {vendor_token}"},
    )
    assert res.status_code == 200
    settings = res.json()
    assert "inventory_settings" in settings
    assert settings["inventory_settings"]["tracking_mode"] in ["ENABLED", "DISABLED"]

    # 2. Update tenant inventory tracking to DISABLED
    res_update = await client.put(
        "/api/v1/tenants/settings",
        headers={"Authorization": f"Bearer {vendor_token}"},
        json={
            "inventory_settings": {
                "tracking_mode": "DISABLED",
                "allow_negative_stock": False,
                "low_stock_notification": False,
            }
        },
    )
    assert res_update.status_code == 200
    updated = res_update.json()
    assert updated["inventory_settings"]["tracking_mode"] == "DISABLED"


@pytest.mark.asyncio
async def test_invoice_templates_endpoints(client: AsyncClient, vendor_token: str):
    # 1. List invoice templates (auto-creates default)
    res = await client.get(
        "/api/v1/invoice-templates",
        headers={"Authorization": f"Bearer {vendor_token}"},
    )
    assert res.status_code == 200
    templates = res.json()
    assert len(templates) >= 1
    assert templates[0]["paper_size"] == "THERMAL_80MM"
    assert templates[0]["is_default"] is True

    # 2. Get default template
    res_def = await client.get(
        "/api/v1/invoice-templates/default",
        headers={"Authorization": f"Bearer {vendor_token}"},
    )
    assert res_def.status_code == 200
    assert res_def.json()["template_id"] == templates[0]["template_id"]


@pytest.mark.asyncio
async def test_filter_presets_and_device_registration(client: AsyncClient, vendor_token: str):
    # 1. Create a filter preset
    res = await client.post(
        "/api/v1/filters",
        headers={"Authorization": f"Bearer {vendor_token}"},
        json={
            "name": "High Value Orders",
            "module": "invoices",
            "criteria": {"min_total_cents": 50000},
            "is_shared": True,
        },
    )
    assert res.status_code == 201
    preset = res.json()
    preset_id = preset["preset_id"]

    # 2. List filter presets
    res_list = await client.get(
        "/api/v1/filters?module=invoices",
        headers={"Authorization": f"Bearer {vendor_token}"},
    )
    assert res_list.status_code == 200
    assert any(p["preset_id"] == preset_id for p in res_list.json())

    # 3. Register a terminal device
    res_dev = await client.post(
        "/api/v1/devices/register",
        headers={"Authorization": f"Bearer {vendor_token}"},
        json={
            "device_fingerprint": "win-desktop-counter-01-hash",
            "device_name": "Billing Counter Terminal 1",
            "os_type": "WINDOWS",
            "client_version": "2.4.0",
        },
    )
    assert res_dev.status_code == 200
    dev = res_dev.json()
    assert dev["device_name"] == "Billing Counter Terminal 1"
    assert dev["is_active"] is True

    # 4. List devices
    res_dev_list = await client.get(
        "/api/v1/devices",
        headers={"Authorization": f"Bearer {vendor_token}"},
    )
    assert res_dev_list.status_code == 200
    assert any(d["device_fingerprint"] == "win-desktop-counter-01-hash" for d in res_dev_list.json())
