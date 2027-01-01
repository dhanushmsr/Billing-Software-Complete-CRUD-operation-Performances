from tests.conftest import register_approved_vendor
"""Phase C: billing/stock integrity, idempotency, branch scoping, permission and cross-tenant adversarial tests."""
import asyncio
import hashlib
import hmac
import json

import pytest
from httpx import AsyncClient

from app.core.config import settings
from app.api.v1.endpoints import payments as payments_mod
from tests.gateway_helper import setup_gateway, KEY_SECRET, WEBHOOK_SECRET

API = settings.API_V1_STR
PW = "Vendor#Secure123"


def H(tok):
    return {"Authorization": f"Bearer {tok}"}


async def make_owner(client, mock_db, name="Shop", branches=("br-a", "br-b")):
    email = f"owner@{name.lower().replace(' ', '')}.example.com"
    data = await register_approved_vendor(client, mock_db, {
        "business_name": name, "email": email, "password": PW, "owner_name": "Owner One", "plan_id": "pro"}, plan="pro")
    await mock_db.tenants.update_one({"tenant_id": data["tenant_id"]},
                                     {"$set": {"branches": [{"branch_id": b, "name": b} for b in branches]}})
    return data["tenant_id"], data["access_token"]


async def make_product(client, tok, sku="SKU-1", price=10000, stock=10, tax=0):
    r = await client.post(f"{API}/catalog/products", headers=H(tok), json={
        "sku": sku, "name_en": f"Item {sku}", "unit_price_cents": price, "stock_quantity": stock, "tax_rate_basis_points": tax})
    assert r.status_code == 201, r.text
    return r.json()


def line(prod, qty=1, price=None):
    return {"product_id": prod["product_id"], "product_name": prod["name_en"], "quantity": qty,
            "unit_price_cents": prod["unit_price_cents"] if price is None else price,
            "tax_rate_basis_points": prod.get("tax_rate_basis_points", 0), "tax_inclusive": True}


async def sale(client, tok, prod, qty=1, price=None, **extra):
    body = {"payment_method": "CASH", "payment_status": "PAID", "items": [line(prod, qty, price)], **extra}
    return await client.post(f"{API}/billing/invoices", headers=H(tok), json=body)


async def stock(mock_db, prod):
    return (await mock_db.products.find_one({"product_id": prod["product_id"]}))["stock_quantity"]


async def make_staff(client, owner_tok, email, role="CASHIER", branch_ids=None, permissions=None):
    body = {"email": email, "full_name": "Staff Member", "password": PW, "role": role, "branch_ids": branch_ids or []}
    if permissions is not None:
        body["permissions"] = permissions
    r = await client.post(f"{API}/users/", headers=H(owner_tok), json=body)
    assert r.status_code == 201, r.text
    login = await client.post(f"{API}/auth/login", json={"email": email, "password": PW})
    return login.json()["access_token"]


# ---------------- numbering, idempotency, concurrency ----------------

@pytest.mark.asyncio
async def test_concurrent_invoices_get_unique_sequential_numbers_and_exact_stock(client, mock_db):
    _, tok = await make_owner(client, mock_db)
    p = await make_product(client, tok, stock=100)
    results = await asyncio.gather(*[sale(client, tok, p) for _ in range(20)])
    assert all(r.status_code == 201 for r in results)
    numbers = sorted(r.json()["invoice_number"] for r in results)
    assert len(set(numbers)) == 20
    seqs = [int(n.rsplit("-", 1)[1]) for n in numbers]
    assert seqs == list(range(1, 21))  # no gaps, no duplicates
    assert await stock(mock_db, p) == 80
    assert await mock_db.stock_movements.count_documents({"product_id": p["product_id"], "movement_type": "SALE"}) == 20


@pytest.mark.asyncio
async def test_numbering_continues_from_existing_invoices(client, mock_db):
    tid, tok = await make_owner(client, mock_db)
    p = await make_product(client, tok, stock=5)
    from datetime import datetime, timezone
    ym = datetime.now(timezone.utc).strftime("%Y%m")
    await mock_db.invoices.insert_one({"tenant_id": tid, "invoice_id": "legacy", "invoice_number": f"INV-{ym}-0041"})
    r = await sale(client, tok, p)
    assert r.json()["invoice_number"] == f"INV-{ym}-0042"


@pytest.mark.asyncio
async def test_parallel_requests_with_same_idempotency_key_create_one_invoice_and_deduct_once(client, mock_db):
    _, tok = await make_owner(client, mock_db)
    p = await make_product(client, tok, stock=10)
    rs = await asyncio.gather(*[sale(client, tok, p, qty=2, idempotency_key="key-123") for _ in range(6)])
    assert {r.status_code for r in rs} <= {200, 201}
    assert len({r.json()["invoice_id"] for r in rs}) == 1
    assert await stock(mock_db, p) == 8
    assert await mock_db.invoices.count_documents({"idempotency_key": "key-123"}) == 1


@pytest.mark.asyncio
async def test_no_overselling_under_concurrency(client, mock_db):
    _, tok = await make_owner(client, mock_db)
    p = await make_product(client, tok, stock=5)
    rs = await asyncio.gather(*[sale(client, tok, p) for _ in range(12)])
    ok = [r for r in rs if r.status_code == 201]
    assert len(ok) == 5 and all(r.status_code == 400 and r.json()["detail"]["code"] == "INSUFFICIENT_STOCK" for r in rs if r.status_code != 201)
    assert await stock(mock_db, p) == 0
    # failed attempts consumed no invoice numbers and left no stray movements
    assert await mock_db.invoices.count_documents({}) == 5
    assert await mock_db.stock_movements.count_documents({"movement_type": "SALE"}) == 5


@pytest.mark.asyncio
async def test_multi_line_failure_rolls_back_earlier_reservations(client, mock_db):
    _, tok = await make_owner(client, mock_db)
    a, b = await make_product(client, tok, "A", stock=10), await make_product(client, tok, "B", stock=1)
    r = await client.post(f"{API}/billing/invoices", headers=H(tok), json={
        "payment_method": "CASH", "payment_status": "PAID", "items": [line(a, 3), line(b, 5)]})
    assert r.status_code == 400
    assert await stock(mock_db, a) == 10 and await stock(mock_db, b) == 1


# ---------------- returns and voids ----------------

@pytest.mark.asyncio
async def test_return_restores_stock_exactly_once_even_when_repeated_or_concurrent(client, mock_db):
    _, tok = await make_owner(client, mock_db)
    p = await make_product(client, tok, stock=10)
    inv = (await sale(client, tok, p, qty=4)).json()
    assert await stock(mock_db, p) == 6
    rs = await asyncio.gather(*[client.post(f"{API}/billing/invoices/{inv['invoice_id']}/return", headers=H(tok), json={"reason": "Defective"}) for _ in range(4)])
    assert sorted(r.status_code for r in rs) == [200, 400, 400, 400]
    assert await stock(mock_db, p) == 10
    assert await mock_db.stock_movements.count_documents({"movement_type": "RETURN"}) == 1


@pytest.mark.asyncio
async def test_void_and_return_are_mutually_exclusive_no_double_restore(client, mock_db):
    _, tok = await make_owner(client, mock_db)
    p = await make_product(client, tok, stock=10)
    inv = (await sale(client, tok, p, qty=3)).json()
    assert (await client.post(f"{API}/billing/invoices/{inv['invoice_id']}/return", headers=H(tok), json={"reason": "Customer return"})).status_code == 200
    assert (await client.post(f"{API}/billing/invoices/{inv['invoice_id']}/void", headers=H(tok))).status_code == 400
    assert await stock(mock_db, p) == 10  # not 13
    inv2 = (await sale(client, tok, p, qty=2)).json()
    assert (await client.post(f"{API}/billing/invoices/{inv2['invoice_id']}/void", headers=H(tok))).status_code == 200
    assert (await client.post(f"{API}/billing/invoices/{inv2['invoice_id']}/return", headers=H(tok), json={"reason": "Customer return"})).status_code == 400
    assert await stock(mock_db, p) == 10


@pytest.mark.asyncio
async def test_disabled_tracking_never_touches_stock_on_sale_return_or_void(client, mock_db):
    tid, tok = await make_owner(client, mock_db)
    p = await make_product(client, tok, stock=3)
    await mock_db.tenant_settings.update_one({"tenant_id": tid}, {"$set": {"inventory_settings": {"tracking_mode": "DISABLED"}}}, upsert=True)
    inv = (await sale(client, tok, p, qty=50)).json()  # more than stock: allowed, no warning, no deduction
    assert await stock(mock_db, p) == 3
    await client.post(f"{API}/billing/invoices/{inv['invoice_id']}/return", headers=H(tok), json={"reason": "Customer return"})
    assert await stock(mock_db, p) == 3  # a return must not CREATE stock that was never deducted
    # no sale/return movements were written (the catalog's initial-stock entry is unrelated)
    assert await mock_db.stock_movements.count_documents({"movement_type": {"$in": ["SALE", "RETURN", "VOID_RESTORE"]}}) == 0


@pytest.mark.asyncio
async def test_switching_tracking_mode_does_not_corrupt_restore(client, mock_db):
    tid, tok = await make_owner(client, mock_db)
    p = await make_product(client, tok, stock=10)
    inv = (await sale(client, tok, p, qty=4)).json()  # tracked sale: -4
    await mock_db.tenant_settings.update_one({"tenant_id": tid}, {"$set": {"inventory_settings": {"tracking_mode": "DISABLED"}}}, upsert=True)
    await client.post(f"{API}/billing/invoices/{inv['invoice_id']}/void", headers=H(tok))
    assert await stock(mock_db, p) == 10  # restores what WAS deducted, regardless of the current mode


@pytest.mark.asyncio
async def test_selective_mode_only_tracks_flagged_products(client, mock_db):
    tid, tok = await make_owner(client, mock_db)
    tracked, untracked = await make_product(client, tok, "T", stock=10), await make_product(client, tok, "U", stock=10)
    await mock_db.products.update_one({"product_id": untracked["product_id"]}, {"$set": {"track_inventory": False}})
    await mock_db.tenant_settings.update_one({"tenant_id": tid}, {"$set": {"inventory_settings": {"tracking_mode": "SELECTIVE"}}}, upsert=True)
    r = await client.post(f"{API}/billing/invoices", headers=H(tok), json={
        "payment_method": "CASH", "payment_status": "PAID", "items": [line(tracked, 2), line(untracked, 2)]})
    assert r.status_code == 201
    assert await stock(mock_db, tracked) == 8 and await stock(mock_db, untracked) == 10


# ---------------- price / discount / permission enforcement ----------------

@pytest.mark.asyncio
async def test_cashier_cannot_change_price_tax_or_sell_adhoc_items_or_discount(client, mock_db):
    _, owner = await make_owner(client, mock_db)
    p = await make_product(client, owner, price=50000, stock=10, tax=1800)
    cashier = await make_staff(client, owner, "cashier@shop.example.com")
    cheap = await sale(client, cashier, p, price=1)
    assert cheap.status_code == 403 and cheap.json()["detail"]["code"] == "PRICE_OVERRIDE_NOT_ALLOWED"
    no_tax = await client.post(f"{API}/billing/invoices", headers=H(cashier), json={
        "payment_method": "CASH", "payment_status": "PAID",
        "items": [{**line(p), "tax_rate_basis_points": 0}]})
    assert no_tax.status_code == 403
    adhoc = await client.post(f"{API}/billing/invoices", headers=H(cashier), json={
        "payment_method": "CASH", "payment_status": "PAID",
        "items": [{"product_id": "made-up", "product_name": "Free-for-all", "quantity": 1, "unit_price_cents": 1}]})
    assert adhoc.status_code == 403
    disc = await client.post(f"{API}/billing/invoices", headers=H(cashier), json={
        "payment_method": "CASH", "payment_status": "PAID", "items": [{**line(p), "discount_cents": 100}]})
    assert disc.status_code == 403 and disc.json()["detail"]["code"] == "DISCOUNT_NOT_ALLOWED"
    ok = await sale(client, cashier, p)
    assert ok.status_code == 201 and ok.json()["total_cents"] == 50000
    assert await stock(mock_db, p) == 9  # rejected attempts took no stock


@pytest.mark.asyncio
async def test_owner_and_granted_cashier_can_override(client, mock_db):
    _, owner = await make_owner(client, mock_db)
    p = await make_product(client, owner, price=50000, stock=10)
    r = await client.post(f"{API}/billing/invoices", headers=H(owner), json={
        "payment_method": "CASH", "payment_status": "PAID", "items": [line(p, 1, price=40000)]})
    assert r.status_code == 201 and r.json()["total_cents"] == 40000
    trusted = await make_staff(client, owner, "trusted@shop.example.com", permissions=["billing:create", "billing:override_price", "billing:apply_discount"])
    r2 = await client.post(f"{API}/billing/invoices", headers=H(trusted), json={
        "payment_method": "CASH", "payment_status": "PAID", "items": [{**line(p, 1, price=45000), "discount_cents": 500}]})
    assert r2.status_code == 201


@pytest.mark.asyncio
async def test_pending_invoice_is_not_marked_paid_and_partial_paid_status_rejected(client, mock_db):
    _, tok = await make_owner(client, mock_db)
    p = await make_product(client, tok, price=10000)
    pend = await client.post(f"{API}/billing/invoices", headers=H(tok), json={"payment_method": "UPI", "payment_status": "PENDING", "items": [line(p)]})
    assert pend.json()["paid_cents"] == 0 and pend.json()["payment_status"] == "PENDING"
    short = await client.post(f"{API}/billing/invoices", headers=H(tok), json={"payment_method": "CASH", "payment_status": "PAID", "paid_cents": 5000, "items": [line(p)]})
    assert short.status_code == 400 and short.json()["detail"]["code"] == "UNDERPAID"


# ---------------- edit ----------------

@pytest.mark.asyncio
async def test_edit_requires_permission_and_adjusts_stock_atomically(client, mock_db):
    _, owner = await make_owner(client, mock_db)
    p = await make_product(client, owner, stock=10)
    pend = (await client.post(f"{API}/billing/invoices", headers=H(owner), json={"payment_method": "UPI", "payment_status": "PENDING", "items": [line(p, 2)]})).json()
    assert await stock(mock_db, p) == 8
    inv_staff = await make_staff(client, owner, "inv@shop.example.com", role="INVENTORY_STAFF")
    denied = await client.put(f"{API}/billing/invoices/{pend['invoice_id']}", headers=H(inv_staff),
                              json={"payment_method": "UPI", "payment_status": "PENDING", "items": [line(p, 1)]})
    assert denied.status_code == 403  # previously any authenticated user could edit unpaid invoices
    ok = await client.put(f"{API}/billing/invoices/{pend['invoice_id']}", headers=H(owner),
                          json={"payment_method": "UPI", "payment_status": "PENDING", "items": [line(p, 5)]})
    assert ok.status_code == 200 and await stock(mock_db, p) == 5
    too_many = await client.put(f"{API}/billing/invoices/{pend['invoice_id']}", headers=H(owner),
                                json={"payment_method": "UPI", "payment_status": "PENDING", "items": [line(p, 50)]})
    assert too_many.status_code == 400 and await stock(mock_db, p) == 5  # failed edit changed nothing
    inv_after = await mock_db.invoices.find_one({"invoice_id": pend["invoice_id"]})
    assert inv_after["items"][0]["quantity"] == 5


@pytest.mark.asyncio
async def test_return_after_edit_restores_net_amount(client, mock_db):
    _, owner = await make_owner(client, mock_db)
    p = await make_product(client, owner, stock=10)
    inv = (await client.post(f"{API}/billing/invoices", headers=H(owner), json={"payment_method": "UPI", "payment_status": "PENDING", "items": [line(p, 2)]})).json()
    await client.put(f"{API}/billing/invoices/{inv['invoice_id']}", headers=H(owner), json={"payment_method": "UPI", "payment_status": "PENDING", "items": [line(p, 5)]})
    assert await stock(mock_db, p) == 5
    await client.post(f"{API}/billing/invoices/{inv['invoice_id']}/void", headers=H(owner))
    assert await stock(mock_db, p) == 10


# ---------------- branch isolation ----------------

@pytest.mark.asyncio
async def test_branch_restricted_staff_cannot_cross_branches(client, mock_db):
    tid, owner = await make_owner(client, mock_db)
    p = await make_product(client, owner, stock=50)
    inv_a = (await sale(client, owner, p, branch_id="br-a")).json()
    inv_b = (await sale(client, owner, p, branch_id="br-b")).json()
    mgr = await make_staff(client, owner, "mgr-a@shop.example.com", role="MANAGER", branch_ids=["br-a"])

    listing = (await client.get(f"{API}/billing/invoices", headers=H(mgr))).json()
    assert {i["invoice_id"] for i in listing} == {inv_a["invoice_id"]}
    assert (await client.post(f"{API}/billing/invoices/{inv_b['invoice_id']}/void", headers=H(mgr))).status_code == 404
    assert (await client.post(f"{API}/billing/invoices/{inv_b['invoice_id']}/return", headers=H(mgr), json={"reason": "Customer return"})).status_code == 404
    assert (await client.get(f"{API}/billing/invoices/{inv_b['invoice_id']}/audit-logs", headers=H(mgr))).status_code == 404
    assert (await client.put(f"{API}/billing/invoices/{inv_b['invoice_id']}", headers=H(mgr),
                             json={"payment_method": "CASH", "payment_status": "PAID", "items": [line(p)]})).status_code == 404
    forbidden = await sale(client, mgr, p, branch_id="br-b")
    assert forbidden.status_code == 403 and forbidden.json()["detail"]["code"] == "BRANCH_FORBIDDEN"
    bogus = await sale(client, owner, p, branch_id="br-does-not-exist")
    assert bogus.status_code == 400 and bogus.json()["detail"]["code"] == "INVALID_BRANCH"
    default_branch = await sale(client, mgr, p)  # single-branch staff default to their branch
    assert default_branch.status_code == 201 and default_branch.json()["branch_id"] == "br-a"
    assert (await client.post(f"{API}/billing/invoices/{inv_a['invoice_id']}/void", headers=H(mgr))).status_code == 200


# ---------------- cross-tenant (BOLA/IDOR) ----------------

@pytest.mark.asyncio
async def test_other_tenant_cannot_touch_invoices_orders_or_payments(client, mock_db):
    _, a = await make_owner(client, mock_db, "Alpha Store")
    _, b = await make_owner(client, mock_db, "Beta Store")
    p = await make_product(client, a, stock=10)
    inv = (await client.post(f"{API}/billing/invoices", headers=H(a), json={"payment_method": "UPI", "payment_status": "PENDING", "items": [line(p)]})).json()
    iid = inv["invoice_id"]
    for method, path, body in [
        ("get", f"/billing/invoices/{iid}/audit-logs", None),
        ("post", f"/billing/invoices/{iid}/void", None),
        ("post", f"/billing/invoices/{iid}/return", {"reason": "Customer return"}),
        ("put", f"/billing/invoices/{iid}", {"payment_method": "CASH", "payment_status": "PAID", "items": [line(p)]}),
        ("post", "/payments/razorpay/create-order", {"invoice_id": iid, "amount_cents": inv["total_cents"]}),
    ]:
        r = await getattr(client, method)(f"{API}{path}", headers=H(b), **({"json": body} if body else {}))
        assert r.status_code == 404, (method, path, r.status_code)
    assert (await client.get(f"{API}/billing/invoices", headers=H(b))).json() == []
    assert await stock(mock_db, p) == 9  # untouched by B's attempts
    # B cannot sell A's product (lookup is tenant-scoped, so it is treated as an unknown ad-hoc item at catalog price 0 rules)
    other = await client.post(f"{API}/billing/invoices", headers=H(b), json={"payment_method": "CASH", "payment_status": "PAID", "items": [line(p)]})
    assert await stock(mock_db, p) == 9
    assert other.status_code in (201,)  # owner of B may bill ad-hoc lines, but A's stock is never affected


@pytest.mark.asyncio
async def test_invoice_search_is_not_a_regex(client, mock_db):
    _, tok = await make_owner(client, mock_db)
    p = await make_product(client, tok, stock=5)
    await sale(client, tok, p)
    assert (await client.get(f"{API}/billing/invoices", headers=H(tok), params={"search": ".*"})).json() == []
    assert (await client.get(f"{API}/billing/invoices", headers=H(tok), params={"search": "(a+)+$"})).json() == []
    assert len((await client.get(f"{API}/billing/invoices", headers=H(tok), params={"search": "INV-"})).json()) == 1
    assert (await client.get(f"{API}/billing/invoices", headers=H(tok), params={"limit": 100000})).status_code == 422


# ---------------- payments ----------------

def _sig(secret, raw):
    return hmac.new(secret.encode(), raw, hashlib.sha256).hexdigest()


async def _pending_invoice_with_order(client, mock_db, name="Pay Shop"):
    tid, tok = await make_owner(client, mock_db, name)
    gw = await setup_gateway(client, tok)
    p = await make_product(client, tok, stock=10, price=25000)
    inv = (await client.post(f"{API}/billing/invoices", headers=H(tok), json={"payment_method": "UPI", "payment_status": "PENDING", "items": [line(p)]})).json()
    order = (await client.post(f"{API}/payments/razorpay/create-order", headers=H(tok), json={"invoice_id": inv["invoice_id"], "amount_cents": inv["total_cents"]})).json()
    order["gw"] = gw
    return tid, tok, inv, order


def _captured_event(order_id, payment_id, amount, event_id="evt_1", currency="INR"):
    return json.dumps({"id": event_id, "event": "payment.captured", "payload": {"payment": {"entity": {
        "id": payment_id, "order_id": order_id, "amount": amount, "currency": currency}}}}).encode()


@pytest.mark.asyncio
async def test_order_amount_must_equal_balance_and_paid_invoice_not_payable(client, mock_db):
    tid, tok, inv, order = await _pending_invoice_with_order(client, mock_db)
    wrong = await client.post(f"{API}/payments/razorpay/create-order", headers=H(tok), json={"invoice_id": inv["invoice_id"], "amount_cents": 1})
    assert wrong.status_code == 400
    sig = _sig(KEY_SECRET, f"{order['order_id']}|pay_1".encode())
    ok = await client.post(f"{API}/payments/razorpay/verify", headers=H(tok), json={"order_id": order["order_id"], "payment_id": "pay_1", "signature": sig})
    assert ok.status_code == 200
    again = await client.post(f"{API}/payments/razorpay/verify", headers=H(tok), json={"order_id": order["order_id"], "payment_id": "pay_1", "signature": sig})
    assert again.status_code == 200  # idempotent, no second state change
    assert await mock_db.audit_logs.count_documents({"action": "PAYMENT_VERIFIED_CAPTURED"}) == 1
    paid_again = await client.post(f"{API}/payments/razorpay/create-order", headers=H(tok), json={"invoice_id": inv["invoice_id"], "amount_cents": inv["total_cents"]})
    assert paid_again.status_code == 400


@pytest.mark.asyncio
async def test_other_tenant_cannot_verify_my_order(client, mock_db):
    _, _, inv, order = await _pending_invoice_with_order(client, mock_db, "Alpha Pay")
    _, other = await make_owner(client, mock_db, "Beta Pay")
    await setup_gateway(client, other)  # Beta has its own keys, but Alpha's order is not Beta's
    sig = _sig(KEY_SECRET, f"{order['order_id']}|pay_x".encode())
    r = await client.post(f"{API}/payments/razorpay/verify", headers=H(other), json={"order_id": order["order_id"], "payment_id": "pay_x", "signature": sig})
    assert r.status_code == 404
    assert (await mock_db.invoices.find_one({"invoice_id": inv["invoice_id"]}))["payment_status"] == "PENDING"


@pytest.mark.asyncio
async def test_webhook_marks_paid_once_and_replay_is_ignored(client, mock_db):
    tid, tok, inv, order = await _pending_invoice_with_order(client, mock_db)
    raw = _captured_event(order["order_id"], "pay_w1", inv["total_cents"])
    hdr = {"X-Razorpay-Signature": _sig(WEBHOOK_SECRET, raw), "Content-Type": "application/json"}
    r1 = await client.post(order["gw"]["webhook_url_path"], content=raw, headers=hdr)
    r2 = await client.post(order["gw"]["webhook_url_path"], content=raw, headers=hdr)
    assert r1.json()["status"] == "ok" and r2.json()["status"] == "already_processed"
    assert (await mock_db.invoices.find_one({"invoice_id": inv["invoice_id"]}))["payment_status"] == "PAID"
    assert await mock_db.audit_logs.count_documents({"action": "PAYMENT_VERIFIED_CAPTURED", "tenant_id": tid}) == 1


@pytest.mark.asyncio
async def test_webhook_rejects_bad_signature_and_fails_closed_without_secret(client, mock_db, monkeypatch):
    _, tok, inv, order = await _pending_invoice_with_order(client, mock_db)
    raw = _captured_event(order["order_id"], "pay_w2", inv["total_cents"])
    bad = await client.post(order["gw"]["webhook_url_path"], content=raw, headers={"X-Razorpay-Signature": "00" * 32})
    assert bad.status_code == 401
    unicode_sig = await client.post(order["gw"]["webhook_url_path"], content=raw, headers={"X-Razorpay-Signature": "ß".encode("latin-1") * 4})
    assert unicode_sig.status_code in (400, 401)  # must not crash (500) on non-ASCII
    path = order["gw"]["webhook_url_path"]
    assert (await client.post(path.rsplit("/", 1)[0] + "/not-a-real-token-xyz", content=raw,
                              headers={"X-Razorpay-Signature": _sig(WEBHOOK_SECRET, raw)})).status_code == 404  # unknown address
    assert (await client.delete(f"{API}/payments/gateway", headers=H(tok))).status_code == 200
    gone = await client.post(path, content=raw, headers={"X-Razorpay-Signature": _sig(WEBHOOK_SECRET, raw)})
    assert gone.status_code == 404  # business removed its gateway: the address no longer exists
    assert (await mock_db.invoices.find_one({"invoice_id": inv["invoice_id"]}))["payment_status"] == "PENDING"


@pytest.mark.asyncio
async def test_webhook_amount_mismatch_and_voided_invoice_do_not_mark_paid(client, mock_db):
    tid, tok, inv, order = await _pending_invoice_with_order(client, mock_db)
    short = _captured_event(order["order_id"], "pay_s", 100, event_id="evt_short")
    r = await client.post(order["gw"]["webhook_url_path"], content=short, headers={"X-Razorpay-Signature": _sig(WEBHOOK_SECRET, short)})
    assert r.status_code == 200
    assert (await mock_db.invoices.find_one({"invoice_id": inv["invoice_id"]}))["payment_status"] == "PENDING"
    assert await mock_db.audit_logs.find_one({"action": "WEBHOOK_AMOUNT_MISMATCH"})

    await client.post(f"{API}/billing/invoices/{inv['invoice_id']}/void", headers=H(tok))
    good = _captured_event(order["order_id"], "pay_v", inv["total_cents"], event_id="evt_void")
    await client.post(order["gw"]["webhook_url_path"], content=good, headers={"X-Razorpay-Signature": _sig(WEBHOOK_SECRET, good)})
    doc = await mock_db.invoices.find_one({"invoice_id": inv["invoice_id"]})
    assert doc["payment_status"] != "PAID" and doc["status"] == "VOIDED"
    assert (await mock_db.payments.find_one({"gateway_order_id": order["order_id"]}))["status"] == "NEEDS_REVIEW"
    assert await mock_db.audit_logs.find_one({"action": "PAYMENT_FOR_INACTIVE_INVOICE"})


@pytest.mark.asyncio
async def test_failed_webhook_processing_is_retried_not_lost(client, mock_db, monkeypatch):
    _, _, inv, order = await _pending_invoice_with_order(client, mock_db)
    raw = _captured_event(order["order_id"], "pay_r", inv["total_cents"], event_id="evt_retry")
    hdr = {"X-Razorpay-Signature": _sig(WEBHOOK_SECRET, raw)}
    real = payments_mod._settle
    calls = {"n": 0}

    async def flaky(*a, **kw):
        calls["n"] += 1
        if calls["n"] == 1:
            raise RuntimeError("database hiccup")
        return await real(*a, **kw)

    monkeypatch.setattr(payments_mod, "_settle", flaky)
    from httpx import ASGITransport
    from app.main import app
    async with AsyncClient(transport=ASGITransport(app=app, raise_app_exceptions=False), base_url="http://test") as c:
        first = await c.post(order["gw"]["webhook_url_path"], content=raw, headers=hdr)
        assert first.status_code == 500  # gateway will retry
        assert (await mock_db.webhook_events.find_one({"event_id": {"$regex": "evt_retry$"}}))["status"] == "FAILED"
        second = await c.post(order["gw"]["webhook_url_path"], content=raw, headers=hdr)
    assert second.status_code == 200 and second.json()["status"] == "ok"
    assert (await mock_db.invoices.find_one({"invoice_id": inv["invoice_id"]}))["payment_status"] == "PAID"


@pytest.mark.asyncio
async def test_order_creation_fails_closed_in_production_style_config_without_credentials(client, mock_db, monkeypatch):
    _, tok = await make_owner(client, mock_db)
    p = await make_product(client, tok, stock=3)
    inv = (await client.post(f"{API}/billing/invoices", headers=H(tok), json={"payment_method": "UPI", "payment_status": "PENDING", "items": [line(p)]})).json()
    monkeypatch.setattr(settings, "RAZORPAY_MOCK_ORDERS", False)
    r = await client.post(f"{API}/payments/razorpay/create-order", headers=H(tok), json={"invoice_id": inv["invoice_id"], "amount_cents": inv["total_cents"]})
    assert r.status_code == 503


@pytest.mark.asyncio
async def test_get_single_invoice_is_tenant_and_branch_scoped(client, mock_db):
    _, owner = await make_owner(client, mock_db, "Alpha Get")
    _, other = await make_owner(client, mock_db, "Beta Get")
    p = await make_product(client, owner, stock=20)
    a = (await sale(client, owner, p, branch_id="br-a")).json()
    b = (await sale(client, owner, p, branch_id="br-b")).json()
    mgr = await make_staff(client, owner, "mgr-get@shop.example.com", role="MANAGER", branch_ids=["br-a"])
    assert (await client.get(f"{API}/billing/invoices/{a['invoice_id']}", headers=H(owner))).json()["invoice_number"] == a["invoice_number"]
    assert (await client.get(f"{API}/billing/invoices/{a['invoice_id']}", headers=H(mgr))).status_code == 200
    assert (await client.get(f"{API}/billing/invoices/{b['invoice_id']}", headers=H(mgr))).status_code == 404
    assert (await client.get(f"{API}/billing/invoices/{a['invoice_id']}", headers=H(other))).status_code == 404
    assert (await client.get(f"{API}/billing/invoices/inv-nope", headers=H(owner))).status_code == 404
