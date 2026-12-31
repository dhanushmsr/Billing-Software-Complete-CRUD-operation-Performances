"""Catalog stock/privacy, tenant settings/branches, and invoice-template schema validation."""
import asyncio

import pytest

from app.core.config import settings

API = settings.API_V1_STR
PW = "Vendor#Secure123"


def H(t):
    return {"Authorization": f"Bearer {t}"}


async def owner(client, name="Cat Shop", plan="pro", db=None):
    r = await client.post(f"{API}/auth/register-vendor", json={
        "business_name": name, "email": f"o@{name.lower().replace(' ', '')}.example.com", "password": PW,
        "owner_name": "Owner One", "plan_id": plan})
    d = r.json()
    if db is not None and plan != "basic":
        await db.tenants.update_one({"tenant_id": d["tenant_id"]}, {"$set": {"plan_id": plan}})
        await db.subscriptions.update_one({"tenant_id": d["tenant_id"]}, {"$set": {"plan_id": plan}})
    return d["tenant_id"], d["access_token"]


async def product(client, tok, sku="C1", stock=10, barcode="", cost=40):
    r = await client.post(f"{API}/catalog/products", headers=H(tok), json={
        "sku": sku, "name_en": f"Item {sku}", "unit_price_cents": 100, "purchase_price_cents": cost, "stock_quantity": stock, "barcode": barcode})
    assert r.status_code == 201, r.text
    return r.json()


# ---------------- catalog ----------------

@pytest.mark.asyncio
async def test_stock_adjustment_is_atomic_never_negative_and_idempotent(client, mock_db):
    tid, tok = await owner(client)
    p = await product(client, tok, stock=10)
    url = f"{API}/catalog/products/{p['product_id']}/adjust-stock"
    rs = await asyncio.gather(*[client.post(url, headers=H(tok), params={"quantity_delta": -3}) for _ in range(6)])
    assert sorted(r.status_code for r in rs).count(200) == 3  # only 3 x -3 fit into 10
    assert (await mock_db.products.find_one({"product_id": p["product_id"]}))["stock_quantity"] == 1
    assert (await client.post(url, headers=H(tok), params={"quantity_delta": 0})).status_code == 400
    assert (await client.post(url, headers=H(tok), params={"quantity_delta": 1, "movement_type": "SALE"})).status_code == 400
    h = {**H(tok), "Idempotency-Key": "adj-1"}
    r1 = await client.post(url, headers=h, params={"quantity_delta": 5})
    r2 = await client.post(url, headers=h, params={"quantity_delta": 5})
    assert r1.status_code == r2.status_code == 200
    assert (await mock_db.products.find_one({"product_id": p["product_id"]}))["stock_quantity"] == 6  # applied once


@pytest.mark.asyncio
async def test_adjustment_does_not_overwrite_concurrent_sale(client, mock_db):
    tid, tok = await owner(client)
    p = await product(client, tok, stock=10)
    await mock_db.products.update_one({"product_id": p["product_id"]}, {"$inc": {"stock_quantity": -4}})  # a sale lands first
    r = await client.post(f"{API}/catalog/products/{p['product_id']}/adjust-stock", headers=H(tok), params={"quantity_delta": 2})
    assert r.json()["stock_quantity"] == 8  # 6 + 2, not 10 + 2


@pytest.mark.asyncio
async def test_cost_hidden_from_cashier_barcodes_unique_stock_not_editable_via_update(client, mock_db):
    tid, tok = await owner(client)
    p = await product(client, tok, "A", barcode="111", cost=40)
    cashier = await client.post(f"{API}/users/", headers=H(tok), json={"email": "c@catshop.example.com", "full_name": "Cashier One", "password": PW, "role": "CASHIER"})
    assert cashier.status_code == 201
    ct = (await client.post(f"{API}/auth/login", json={"email": "c@catshop.example.com", "password": PW})).json()["access_token"]
    got = (await client.get(f"{API}/catalog/products/{p['product_id']}", headers=H(ct))).json()
    assert got["purchase_price_cents"] == 0 and got["unit_price_cents"] == 100
    assert (await client.get(f"{API}/catalog/products", headers=H(ct))).json()[0]["purchase_price_cents"] == 0
    assert (await client.get(f"{API}/catalog/products/{p['product_id']}", headers=H(tok))).json()["purchase_price_cents"] == 40
    dup = await client.post(f"{API}/catalog/products", headers=H(tok), json={"sku": "B", "name_en": "B", "unit_price_cents": 1, "barcode": "111"})
    assert dup.status_code == 400
    q = await product(client, tok, "Q", barcode="222")
    assert (await client.put(f"{API}/catalog/products/{q['product_id']}", headers=H(tok), json={"barcode": "111"})).status_code == 400
    await client.put(f"{API}/catalog/products/{q['product_id']}", headers=H(tok), json={"stock_quantity": 9999, "name_en": "Renamed"})
    assert (await mock_db.products.find_one({"product_id": q["product_id"]}))["stock_quantity"] == 10  # ignored: ledger only
    assert (await client.post(f"{API}/catalog/products", headers=H(tok), json={"sku": "N", "name_en": "N", "unit_price_cents": 1, "stock_quantity": -5})).status_code == 422


@pytest.mark.asyncio
async def test_product_limit_search_regex_and_paging_caps(client, mock_db):
    tid, tok = await owner(client, db=mock_db)
    await mock_db.plans.update_one({"plan_id": "pro"}, {"$set": {"max_products": 2}})
    await product(client, tok, "L1")
    await product(client, tok, "L2")
    r = await client.post(f"{API}/catalog/products", headers=H(tok), json={"sku": "L3", "name_en": "x", "unit_price_cents": 1})
    assert r.status_code == 403 and r.json()["detail"]["code"] == "SUBSCRIPTION_LIMIT_EXCEEDED"
    assert (await client.get(f"{API}/catalog/products", headers=H(tok), params={"search": ".*"})).json() == []
    assert (await client.get(f"{API}/catalog/products", headers=H(tok), params={"limit": 99999})).status_code == 422
    assert (await client.get(f"{API}/catalog/stock-movements", headers=H(tok), params={"limit": 99999})).status_code == 422


# ---------------- tenant settings / branches / profile ----------------

@pytest.mark.asyncio
async def test_settings_are_validated_whitelisted_and_merged(client, mock_db):
    tid, tok = await owner(client)
    ok = await client.put(f"{API}/tenants/settings", headers=H(tok), json={"inventory_settings": {"tracking_mode": "selective"}})
    assert ok.status_code == 200 and ok.json()["inventory_settings"]["tracking_mode"] == "SELECTIVE"
    assert ok.json()["inventory_settings"]["allow_negative_stock"] is False  # sibling keys survive a partial update
    for bad in [{"inventory_settings": {"tracking_mode": "EVERYTHING"}}, {"inventory_settings": {"allow_negative_stock": "maybe"}},
                {"billing_settings": {"max_cash_discount_percent": 500}}, {"invoice_settings": {"paper_size": "HUGE"}},
                {"billing_settings": {"payment_methods": ["BITCOIN"]}}]:
        assert (await client.put(f"{API}/tenants/settings", headers=H(tok), json=bad)).status_code == 422, bad
    evil = await client.put(f"{API}/tenants/settings", headers=H(tok), json={"plan_id": "pro_max", "tenant_id": "other", "$set": {"x": 1}, "inventory_settings": {"low_stock_threshold": 3}})
    assert evil.status_code == 200
    doc = await mock_db.tenant_settings.find_one({"tenant_id": tid})
    assert "plan_id" not in doc and "$set" not in doc and doc["tenant_id"] == tid and doc["inventory_settings"]["low_stock_threshold"] == 3
    assert (await client.put(f"{API}/tenants/settings", headers=H(tok), json={})).status_code == 400
    assert await mock_db.audit_logs.find_one({"action": "SETTINGS_CHANGED"})
    await client.post(f"{API}/users/", headers=H(tok), json={"email": "m@catshop.example.com", "full_name": "Mgr One", "password": PW, "role": "MANAGER"})
    mt = (await client.post(f"{API}/auth/login", json={"email": "m@catshop.example.com", "password": PW})).json()["access_token"]
    assert (await client.put(f"{API}/tenants/settings", headers=H(mt), json={"inventory_settings": {"tracking_mode": "DISABLED"}})).status_code == 403


@pytest.mark.asyncio
async def test_branch_plan_limit_and_profile_validation(client, mock_db):
    tid, tok = await owner(client, "Branchy", plan="pro", db=mock_db)  # pro: 3 branches, 1 already exists
    for i in range(2):
        assert (await client.post(f"{API}/tenants/branches", headers=H(tok), params={"branch_name": f"B{i}"})).status_code == 201
    r = await client.post(f"{API}/tenants/branches", headers=H(tok), params={"branch_name": "B-extra"})
    assert r.status_code == 403 and r.json()["detail"]["code"] == "SUBSCRIPTION_LIMIT_EXCEEDED"
    assert len((await mock_db.tenants.find_one({"tenant_id": tid}))["branches"]) == 3
    assert (await client.post(f"{API}/tenants/branches", headers=H(tok), params={"branch_name": ""})).status_code == 422
    for bad in [{"logo_url": "javascript:alert(1)"}, {"currency_code": "rupees"}, {"email": "nope"}, {"invoice_template": {"$where": "1"}}, {"business_name": ""}]:
        assert (await client.put(f"{API}/tenants/profile", headers=H(tok), json=bad)).status_code == 422, bad
    ok = await client.put(f"{API}/tenants/profile", headers=H(tok), json={"business_name": "Renamed", "logo_url": "https://cdn.example.com/l.png", "currency_code": "INR"})
    assert ok.status_code == 200 and ok.json()["business_name"] == "Renamed"


# ---------------- invoice templates ----------------

@pytest.mark.asyncio
async def test_template_schema_rejects_css_html_and_unknown_components(client, mock_db):
    tid, tok = await owner(client, "Designer", plan="pro", db=mock_db)
    base = {"name": "Mine", "paper_size": "A4", "components": [{"id": "items_table", "name": "Items", "settings": {"columns": {"name": True, "total": True}}}]}
    ok = await client.post(f"{API}/invoice-templates", headers=H(tok), json=base)
    assert ok.status_code in (200, 201), ok.text
    assert ok.json()["custom_css"] == ""
    bad_cases = [
        {**base, "custom_css": "body{background:url(http://evil)}"},
        {**base, "name": "<script>alert(1)</script>"},
        {**base, "components": [{"id": "script_runner", "name": "x"}]},
        {**base, "components": [{"id": "footer", "name": "f", "settings": {"text": "<img src=x onerror=alert(1)>"}}]},
        {**base, "components": [{"id": "logo", "name": "l", "settings": {"logo_url": "http://insecure/logo.png"}}]},
        {**base, "components": [{"id": "qr_code", "name": "q", "settings": {"upi_vpa": "not a vpa"}}]},
        {**base, "components": [{"id": "footer", "name": "a"}, {"id": "footer", "name": "b"}]},
        {**base, "components": [{"id": "items_table", "name": "i", "settings": {"columns": {"evil": True}}}]},
        {**base, "styling": {"primary_color": "red; background:url(x)"}},
        {**base, "styling": {"font_family": "Comic Sans"}},
        {**base, "paper_size": "CUSTOM"},
    ]
    for bad in bad_cases:
        r = await client.post(f"{API}/invoice-templates", headers=H(tok), json=bad)
        assert r.status_code == 422, bad
    custom = await client.post(f"{API}/invoice-templates", headers=H(tok), json={**base, "name": "Roll", "paper_size": "CUSTOM", "custom_width_mm": 76, "custom_height_mm": 200})
    assert custom.status_code in (200, 201) and custom.json()["custom_width_mm"] == 76
    upd = await client.put(f"{API}/invoice-templates/{ok.json()['template_id']}", headers=H(tok), json={"custom_css": "x{}"})
    assert upd.status_code == 422
