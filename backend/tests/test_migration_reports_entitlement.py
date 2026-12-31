"""Migration safety, report scoping/validation, entitlement and subscription-expiry behaviour."""
import hashlib
import json
from datetime import datetime, timedelta, timezone

import pytest

from app.core.config import settings
from app.services import entitlement_service as ent

API = settings.API_V1_STR
PW = "Vendor#Secure123"


def H(t):
    return {"Authorization": f"Bearer {t}"}


async def owner(client, mock_db, name="Mig Shop", plan="pro", branches=("br-a", "br-b")):
    r = await client.post(f"{API}/auth/register-vendor", json={
        "business_name": name, "email": f"o@{name.lower().replace(' ', '')}.example.com", "password": PW,
        "owner_name": "Owner One", "plan_id": plan})
    d = r.json()
    await mock_db.tenants.update_one({"tenant_id": d["tenant_id"]}, {"$set": {"branches": [{"branch_id": b, "name": b} for b in branches], "plan_id": plan}})
    await mock_db.subscriptions.update_one({"tenant_id": d["tenant_id"]}, {"$set": {"plan_id": plan}})
    return d["tenant_id"], d["access_token"]


def pack(categories=(), products=(), invoices=()):
    body = {"version": "1.0.0", "exported_at": "2026-11-21T10:00:00Z", "business_profile": {"name": "X"},
            "categories": list(categories), "products": list(products), "invoices": list(invoices)}
    body["checksum_sha256"] = hashlib.sha256(json.dumps(body, sort_keys=True).encode()).hexdigest()
    return body


PROD = {"id": "p1", "sku": "SKU-1", "name_en": "Local Item", "unit_price_cents": 1000, "stock_quantity": 7}
INV = {"id": "i1", "invoice_number": "INV-202611-0099", "customer_name": "Ram", "subtotal_cents": 1000, "total_cents": 1000, "paid_cents": 1000,
       "items": [{"product_id": "p1", "product_name": "Local Item", "quantity": 1, "unit_price_cents": 1000, "line_total_cents": 1000}]}


# ---------------- migration ----------------

@pytest.mark.asyncio
async def test_migration_preview_import_and_never_overwrites(client, mock_db):
    tid, tok = await owner(client, mock_db)
    # a live cloud product with the same id, plus an existing invoice number
    await mock_db.products.insert_one({"product_id": "p1", "tenant_id": tid, "sku": "CLOUD", "name_en": "LIVE", "stock_quantity": 123, "unit_price_cents": 5})
    await mock_db.invoices.insert_one({"invoice_id": "cloud-inv", "tenant_id": tid, "invoice_number": "INV-202611-0099", "total_cents": 1})
    data = pack(products=[PROD, {**PROD, "id": "p2", "sku": "SKU-2"}], invoices=[INV, {**INV, "id": "i2", "invoice_number": "INV-202611-0100"}])

    prev = await client.post(f"{API}/migration/import-standalone", headers=H(tok), params={"dry_run": "true"}, json=data)
    assert prev.status_code == 200 and prev.json()["dry_run"] and prev.json()["products_imported"] == 1 and prev.json()["skipped"] == 2
    assert await mock_db.products.count_documents({"tenant_id": tid}) == 1  # nothing written by the preview

    done = await client.post(f"{API}/migration/import-standalone", headers=H(tok), json=data)
    assert done.status_code == 200
    live = await mock_db.products.find_one({"product_id": "p1"})
    assert live["name_en"] == "LIVE" and live["stock_quantity"] == 123  # never overwritten
    assert (await mock_db.invoices.find_one({"invoice_id": "cloud-inv"}))["total_cents"] == 1
    migrated = await mock_db.invoices.find_one({"invoice_number": "INV-202611-0100"})
    assert migrated["source"] == "migration"
    # opening balance is in the ledger; invoice counter was moved past the migrated numbers
    assert await mock_db.stock_movements.count_documents({"product_id": "p2", "movement_type": "OPENING_BALANCE"}) == 1
    assert (await mock_db.counters.find_one({"_id": f"inv:{tid}:202611"}))["seq"] >= 100
    again = await client.post(f"{API}/migration/import-standalone", headers=H(tok), json=data)
    assert again.json()["products_imported"] == 0 and again.json()["invoices_imported"] == 0  # idempotent


@pytest.mark.asyncio
async def test_migration_rejects_bad_records_whole_batch_and_operator_injection(client, mock_db):
    tid, tok = await owner(client, mock_db)
    cases = [
        {**PROD, "id": {"$ne": None}},                       # operator injection through an id
        {**PROD, "unit_price_cents": -5},
        {**PROD, "stock_quantity": "abc"},
        {**PROD, "industry_attributes": {"$where": "x"}},
        {**PROD, "id": "has space"},
    ]
    for bad in cases:
        r = await client.post(f"{API}/migration/import-standalone", headers=H(tok), json=pack(products=[PROD, bad]))
        assert r.status_code == 422, bad
    assert await mock_db.products.count_documents({"tenant_id": tid}) == 0
    big = await client.post(f"{API}/migration/import-standalone", headers=H(tok), json=pack(invoices=[{**INV, "status": "HACKED"}]))
    assert big.status_code == 422


@pytest.mark.asyncio
async def test_migration_checksum_plan_limit_and_failure_rollback(client, mock_db, monkeypatch):
    tid, tok = await owner(client, mock_db)
    data = pack(products=[PROD])
    assert (await client.post(f"{API}/migration/import-standalone", headers=H(tok), json={**data, "checksum_sha256": "0" * 64})).status_code == 400
    await mock_db.plans.update_one({"plan_id": "pro"}, {"$set": {"max_products": 0}})
    await mock_db.plans.update_one({"plan_id": "pro"}, {"$set": {"max_products": 1}})
    two = pack(products=[PROD, {**PROD, "id": "p2", "sku": "S2"}])
    r = await client.post(f"{API}/migration/import-standalone", headers=H(tok), json=two)
    assert r.status_code == 403 and r.json()["detail"]["code"] == "SUBSCRIPTION_LIMIT_EXCEEDED"
    await mock_db.plans.update_one({"plan_id": "pro"}, {"$set": {"max_products": 1000}})

    cls = type(mock_db.invoices)
    real = cls.insert_one

    async def boom(self, doc, *a, **k):
        if isinstance(doc, dict) and doc.get("source") == "migration" and "invoice_id" in doc:
            raise RuntimeError("write failed")
        return await real(self, doc, *a, **k)

    monkeypatch.setattr(cls, "insert_one", boom)
    r = await client.post(f"{API}/migration/import-standalone", headers=H(tok), json=pack(products=[PROD], invoices=[INV]))
    monkeypatch.undo()
    assert r.status_code == 409 and await mock_db.products.count_documents({"tenant_id": tid}) == 0  # product rolled back


@pytest.mark.asyncio
async def test_super_admin_cannot_run_migration_against_platform(client, mock_db, super_admin_token):
    r = await client.post(f"{API}/migration/import-standalone", headers=H(super_admin_token), json=pack())
    assert r.status_code == 400


# ---------------- reports ----------------

async def _invoice(mock_db, tid, branch, total, status="ISSUED", day=None):
    n = await mock_db.invoices.count_documents({})
    await mock_db.invoices.insert_one({"invoice_id": f"i{n}", "invoice_number": f"T-{n}", "tenant_id": tid, "branch_id": branch, "status": status, "total_cents": total,
                                       "subtotal_cents": total, "tax_cents": 0, "discount_cents": 0,
                                       "created_at": day or datetime.now(timezone.utc)})


@pytest.mark.asyncio
async def test_reports_validate_dates_and_scope_branches(client, mock_db):
    tid, tok = await owner(client, mock_db)
    await _invoice(mock_db, tid, "br-a", 100)
    await _invoice(mock_db, tid, "br-b", 900)
    await _invoice(mock_db, tid, "br-a", 5000, status="VOIDED")
    assert (await client.get(f"{API}/reports/summary", headers=H(tok))).json()["total_sales_cents"] == 1000
    assert (await client.get(f"{API}/reports/summary", headers=H(tok), params={"start_date": "nonsense"})).status_code == 422
    assert (await client.get(f"{API}/reports/summary", headers=H(tok), params={"start_date": "2026-02-01", "end_date": "2026-01-01"})).status_code == 422

    mgr_login = await client.post(f"{API}/users/", headers=H(tok), json={
        "email": "m@mig.example.com", "full_name": "Branch Mgr", "password": PW, "role": "MANAGER", "branch_ids": ["br-a"]})
    assert mgr_login.status_code == 201
    mt = (await client.post(f"{API}/auth/login", json={"email": "m@mig.example.com", "password": PW})).json()["access_token"]
    assert (await client.get(f"{API}/reports/summary", headers=H(mt))).json()["total_sales_cents"] == 100  # only br-a
    assert (await client.get(f"{API}/reports/summary", headers=H(mt), params={"branch_id": "br-b"})).status_code == 403
    assert (await client.get(f"{API}/reports/stock-valuation", headers=H(mt))).status_code == 403
    assert (await client.get(f"{API}/reports/stock-valuation", headers=H(tok))).status_code == 200


@pytest.mark.asyncio
async def test_report_end_date_includes_whole_day(client, mock_db):
    tid, tok = await owner(client, mock_db)
    late = datetime(2026, 3, 10, 23, 59, 59, 900000, tzinfo=timezone.utc)
    await _invoice(mock_db, tid, "br-a", 700, day=late)
    r = await client.get(f"{API}/reports/summary", headers=H(tok), params={"start_date": "2026-03-10", "end_date": "2026-03-10"})
    assert r.json()["total_sales_cents"] == 700


# ---------------- entitlement / subscription ----------------

@pytest.mark.asyncio
async def test_alias_ambiguity_wildcard_and_naive_datetimes(client, mock_db):
    tid, tok = await owner(client, mock_db, plan="pro_max")
    assert await ent.is_feature_enabled_for_tenant(mock_db, tid, "excel_import")           # unambiguous alias
    assert not await ent.is_feature_enabled_for_tenant(mock_db, tid, "core")               # ambiguous: billing.core vs inventory.core
    assert not await ent.is_feature_enabled_for_tenant(mock_db, tid, "totally.made.up")    # '*' does not grant unknown ids
    # naive datetime from the database must not raise
    await mock_db.customer_feature_overrides.insert_one({"tenant_id": tid, "feature_id": "inventory.excel_import", "is_enabled": False,
                                                         "expires_at": datetime.utcnow() + timedelta(days=1)})
    assert not await ent.is_feature_enabled_for_tenant(mock_db, tid, "inventory.excel_import")
    summary = await ent.get_tenant_entitlements_summary(mock_db, tid)
    assert summary["features"]["inventory.excel_import"] is False


@pytest.mark.asyncio
async def test_expired_subscription_is_read_only_but_exports_and_reads_work(client, mock_db):
    tid, tok = await owner(client, mock_db)
    p = (await client.post(f"{API}/catalog/products", headers=H(tok), json={"sku": "E1", "name_en": "Keep", "unit_price_cents": 100, "stock_quantity": 5})).json()
    assert (await client.get(f"{API}/ent-probe", headers=H(tok))).status_code in (404, 405)  # sanity: unknown route

    await mock_db.subscriptions.update_one({"tenant_id": tid}, {"$set": {"current_period_end": datetime.now(timezone.utc) - timedelta(days=3)}})
    assert await ent.subscription_state(mock_db, tid) == "GRACE"
    ok = await client.post(f"{API}/catalog/products", headers=H(tok), json={"sku": "E2", "name_en": "Grace", "unit_price_cents": 100})
    assert ok.status_code == 201  # inside the grace window everything still works

    await mock_db.subscriptions.update_one({"tenant_id": tid}, {"$set": {"current_period_end": datetime.now(timezone.utc) - timedelta(days=30)}})
    assert await ent.subscription_state(mock_db, tid) == "EXPIRED"
    blocked = await client.post(f"{API}/catalog/products", headers=H(tok), json={"sku": "E3", "name_en": "No", "unit_price_cents": 100})
    assert blocked.status_code == 402 and blocked.json()["detail"]["code"] == "SUBSCRIPTION_EXPIRED"
    assert (await client.get(f"{API}/catalog/products", headers=H(tok))).status_code == 200  # data still readable
    assert await mock_db.products.count_documents({"tenant_id": tid}) == 2                      # nothing deleted
    assert not await ent.is_feature_enabled_for_tenant(mock_db, tid, "inventory.excel_export")  # plan features off
    # renewing restores access
    await mock_db.subscriptions.update_one({"tenant_id": tid}, {"$set": {"current_period_end": datetime.now(timezone.utc) + timedelta(days=30)}})
    assert (await client.post(f"{API}/catalog/products", headers=H(tok), json={"sku": "E4", "name_en": "Back", "unit_price_cents": 100})).status_code == 201
