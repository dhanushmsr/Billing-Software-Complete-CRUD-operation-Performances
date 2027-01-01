from tests.conftest import register_approved_vendor
"""Per-business payment gateways: the platform holds no keys; each business has its own, encrypted."""
import hashlib
import hmac
import json

import httpx
import pytest

from app.core.config import settings
from app.services import payment_service as ps
from tests.gateway_helper import setup_gateway, KEY_ID, KEY_SECRET, WEBHOOK_SECRET

API = settings.API_V1_STR
PW = "Vendor#Secure123"


def H(t):
    return {"Authorization": f"Bearer {t}"}


def sig(secret, raw):
    return hmac.new(secret.encode(), raw, hashlib.sha256).hexdigest()


async def owner(client, name):
    from app.db.mongodb import get_database
    from app.main import app
    database = app.dependency_overrides[get_database]()
    d = await register_approved_vendor(client, database, {
        "business_name": name, "email": f"o@{name.lower().replace(' ', '')}.example.com", "password": PW,
        "owner_name": "Owner One", "plan_id": "pro"}, plan="pro")
    return d["tenant_id"], d["access_token"]


async def pending_invoice_with_order(client, tok, secret_gw):
    p = (await client.post(f"{API}/catalog/products", headers=H(tok), json={"sku": "G1", "name_en": "Gadget", "unit_price_cents": 5000, "stock_quantity": 5})).json()
    inv = (await client.post(f"{API}/billing/invoices", headers=H(tok), json={
        "payment_method": "UPI", "payment_status": "PENDING",
        "items": [{"product_id": p["product_id"], "product_name": "Gadget", "quantity": 1, "unit_price_cents": 5000, "tax_rate_basis_points": 0, "tax_inclusive": True}]})).json()
    order = (await client.post(f"{API}/payments/razorpay/create-order", headers=H(tok), json={"invoice_id": inv["invoice_id"], "amount_cents": inv["total_cents"]})).json()
    return inv, order


def captured(order_id, amount, pid="pay_g", eid="evt_g"):
    return json.dumps({"id": eid, "event": "payment.captured", "payload": {"payment": {"entity": {
        "id": pid, "order_id": order_id, "amount": amount, "currency": "INR"}}}}).encode()


@pytest.mark.asyncio
async def test_keys_stored_encrypted_never_returned_and_secret_shown_once(client, mock_db):
    tid, tok = await owner(client, "Gate One")
    r = await client.put(f"{API}/payments/gateway", headers=H(tok), json={"key_id": KEY_ID, "key_secret": KEY_SECRET})
    assert r.status_code == 200
    body = r.json()
    assert body["webhook_secret_shown_once"] and body["mode"] == "test" and body["webhook_url_path"].startswith(f"{API}/payments/webhook/razorpay/")
    assert KEY_SECRET not in r.text
    raw = await mock_db.payment_gateways.find_one({"tenant_id": tid})
    blob = json.dumps(raw, default=str)
    assert KEY_SECRET not in blob and body["webhook_secret_shown_once"] not in blob  # nothing readable at rest
    assert isinstance(raw["key_secret"], dict) and raw["key_secret"]["kid"]
    got = await client.get(f"{API}/payments/gateway", headers=H(tok))
    assert got.json()["configured"] and KEY_SECRET not in got.text and "webhook_secret" not in got.text
    # saving again keeps the same webhook address (so the dashboard setup does not break) but never re-shows secrets
    again = await client.put(f"{API}/payments/gateway", headers=H(tok), json={"key_id": KEY_ID, "key_secret": KEY_SECRET, "webhook_secret": WEBHOOK_SECRET})
    assert again.json()["webhook_url_path"] == body["webhook_url_path"] and "webhook_secret_shown_once" not in again.json()
    # audit trail has no secrets
    logs = json.dumps([d async for d in mock_db.audit_logs.find({"tenant_id": tid})], default=str)
    assert "PAYMENT_GATEWAY_SAVED" in logs and KEY_SECRET not in logs and WEBHOOK_SECRET not in logs


@pytest.mark.asyncio
async def test_only_the_owner_can_manage_the_gateway_and_input_is_validated(client, mock_db):
    tid, tok = await owner(client, "Gate Two")
    await client.post(f"{API}/users/", headers=H(tok), json={"email": "m@gatetwo.example.com", "full_name": "Manager One", "password": PW, "role": "MANAGER"})
    mt = (await client.post(f"{API}/auth/login", json={"email": "m@gatetwo.example.com", "password": PW})).json()["access_token"]
    body = {"key_id": KEY_ID, "key_secret": KEY_SECRET}
    assert (await client.put(f"{API}/payments/gateway", headers=H(mt), json=body)).status_code == 403
    assert (await client.get(f"{API}/payments/gateway", headers=H(mt))).status_code == 403
    assert (await client.delete(f"{API}/payments/gateway", headers=H(mt))).status_code == 403
    for bad in [{"key_id": "not-a-key", "key_secret": KEY_SECRET}, {"key_id": KEY_ID, "key_secret": "short"},
                {"key_id": KEY_ID, "key_secret": KEY_SECRET, "webhook_secret": "x"}, {"provider": "STRIPE", "key_id": KEY_ID, "key_secret": KEY_SECRET}]:
        assert (await client.put(f"{API}/payments/gateway", headers=H(tok), json=bad)).status_code == 422, bad
    assert await mock_db.payment_gateways.count_documents({"tenant_id": tid}) == 0


@pytest.mark.asyncio
async def test_keys_rejected_by_the_provider_are_not_saved(client, mock_db, monkeypatch):
    tid, tok = await owner(client, "Gate Three")
    monkeypatch.setattr(settings, "RAZORPAY_MOCK_ORDERS", False)  # exercise the real validation path with a fake transport
    real = httpx.AsyncClient
    monkeypatch.setattr(ps.httpx, "AsyncClient", lambda **kw: real(transport=httpx.MockTransport(lambda req: httpx.Response(401, json={"error": {}})), **kw))
    r = await client.put(f"{API}/payments/gateway", headers=H(tok), json={"key_id": KEY_ID, "key_secret": KEY_SECRET})
    assert r.status_code == 400 and "rejected" in r.json()["detail"]
    assert await mock_db.payment_gateways.count_documents({"tenant_id": tid}) == 0
    seen = {}

    def ok(req: httpx.Request):
        seen["auth"] = req.headers.get("authorization", "")
        return httpx.Response(200, json={"items": []})

    monkeypatch.setattr(ps.httpx, "AsyncClient", lambda **kw: real(transport=httpx.MockTransport(ok), **kw))
    assert (await client.put(f"{API}/payments/gateway", headers=H(tok), json={"key_id": KEY_ID, "key_secret": KEY_SECRET})).status_code == 200
    assert seen["auth"].startswith("Basic ")  # keys were checked against the provider with HTTP basic auth


@pytest.mark.asyncio
async def test_no_gateway_means_online_payment_unavailable_but_manual_payments_work(client, mock_db):
    tid, tok = await owner(client, "Gate Four")
    p = (await client.post(f"{API}/catalog/products", headers=H(tok), json={"sku": "M1", "name_en": "Item", "unit_price_cents": 1000, "stock_quantity": 5})).json()
    inv = (await client.post(f"{API}/billing/invoices", headers=H(tok), json={
        "payment_method": "CASH", "payment_status": "PENDING",
        "items": [{"product_id": p["product_id"], "product_name": "Item", "quantity": 1, "unit_price_cents": 1000, "tax_rate_basis_points": 0, "tax_inclusive": True}]})).json()
    r = await client.post(f"{API}/payments/razorpay/create-order", headers=H(tok), json={"invoice_id": inv["invoice_id"], "amount_cents": 1000})
    assert r.status_code == 503 and "not set up" in r.json()["detail"]
    m = (await client.get(f"{API}/payments/methods", headers=H(tok))).json()
    assert m["online_gateway"] is None and "CASH" in m["offline_methods"]
    paid = await client.post(f"{API}/billing/invoices/{inv['invoice_id']}/payments", headers=H(tok), json={"amount_cents": 1000, "method": "UPI"})
    assert paid.status_code == 201 and paid.json()["payment_status"] == "PAID"
    await setup_gateway(client, tok)
    assert (await client.get(f"{API}/payments/methods", headers=H(tok))).json()["online_gateway"] == "RAZORPAY"


@pytest.mark.asyncio
async def test_one_business_webhook_can_never_settle_another_businesses_invoice(client, mock_db):
    ta, tok_a = await owner(client, "Gate Alpha")
    tb, tok_b = await owner(client, "Gate Beta")
    gw_a = await setup_gateway(client, tok_a, key_secret="alpha-key-secret-123", webhook_secret="alpha-webhook-secret-123")
    gw_b = await setup_gateway(client, tok_b, key_secret="beta-key-secret-1234", webhook_secret="beta-webhook-secret-1234")
    assert gw_a["webhook_url_path"] != gw_b["webhook_url_path"]
    inv_b, order_b = await pending_invoice_with_order(client, tok_b, gw_b)
    raw = captured(order_b["order_id"], inv_b["total_cents"])
    # Alpha (a valid, signed webhook of its OWN) names Beta's order: nothing happens to Beta
    r = await client.post(gw_a["webhook_url_path"], content=raw, headers={"X-Razorpay-Signature": sig("alpha-webhook-secret-123", raw)})
    assert r.status_code == 200
    assert (await mock_db.invoices.find_one({"invoice_id": inv_b["invoice_id"]}))["payment_status"] == "PENDING"
    # Alpha's secret at Beta's address is rejected
    bad = await client.post(gw_b["webhook_url_path"], content=raw, headers={"X-Razorpay-Signature": sig("alpha-webhook-secret-123", raw)})
    assert bad.status_code == 401
    # Beta's own correctly signed webhook works
    ok = await client.post(gw_b["webhook_url_path"], content=raw, headers={"X-Razorpay-Signature": sig("beta-webhook-secret-1234", raw)})
    assert ok.status_code == 200
    assert (await mock_db.invoices.find_one({"invoice_id": inv_b["invoice_id"]}))["payment_status"] == "PAID"
    # a business cannot verify with the other's keys either
    inv_b2, order_b2 = await pending_invoice_with_order_for(client, tok_b)
    wrong = sig("alpha-key-secret-123", f"{order_b2['order_id']}|pay_z".encode())
    assert (await client.post(f"{API}/payments/razorpay/verify", headers=H(tok_b), json={"order_id": order_b2["order_id"], "payment_id": "pay_z", "signature": wrong})).status_code == 400


async def pending_invoice_with_order_for(client, tok):
    p = (await client.post(f"{API}/catalog/products", headers=H(tok), json={"sku": "G2", "name_en": "Gadget2", "unit_price_cents": 3000, "stock_quantity": 5})).json()
    inv = (await client.post(f"{API}/billing/invoices", headers=H(tok), json={
        "payment_method": "UPI", "payment_status": "PENDING",
        "items": [{"product_id": p["product_id"], "product_name": "Gadget2", "quantity": 1, "unit_price_cents": 3000, "tax_rate_basis_points": 0, "tax_inclusive": True}]})).json()
    order = (await client.post(f"{API}/payments/razorpay/create-order", headers=H(tok), json={"invoice_id": inv["invoice_id"], "amount_cents": inv["total_cents"]})).json()
    return inv, order


@pytest.mark.asyncio
async def test_rotating_the_webhook_secret_invalidates_the_old_one(client, mock_db):
    tid, tok = await owner(client, "Gate Rotate")
    gw = await setup_gateway(client, tok, webhook_secret="first-webhook-secret-1")
    inv, order = await pending_invoice_with_order(client, tok, gw)
    raw = captured(order["order_id"], inv["total_cents"])
    await setup_gateway(client, tok, webhook_secret="second-webhook-secret-2")
    old = await client.post(gw["webhook_url_path"], content=raw, headers={"X-Razorpay-Signature": sig("first-webhook-secret-1", raw)})
    assert old.status_code == 401
    new = await client.post(gw["webhook_url_path"], content=raw, headers={"X-Razorpay-Signature": sig("second-webhook-secret-2", raw)})
    assert new.status_code == 200
    assert (await mock_db.invoices.find_one({"invoice_id": inv["invoice_id"]}))["payment_status"] == "PAID"


@pytest.mark.asyncio
async def test_old_global_webhook_route_is_gone(client, mock_db):
    r = await client.post(f"{API}/payments/webhook/razorpay", content=b"{}", headers={"X-Razorpay-Signature": "x"})
    assert r.status_code in (404, 405)
