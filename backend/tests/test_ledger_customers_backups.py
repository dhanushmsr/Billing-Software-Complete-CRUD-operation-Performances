"""Field encryption, payment ledger (partial payments/refunds/balances), customers, encrypted backups."""
import asyncio
import hashlib
import hmac
import io
import json

import openpyxl
import pytest

from tests.gateway_helper import setup_gateway, KEY_SECRET

from app.core import field_crypto as fc
from app.core.config import settings
from app.services import backup_service as bs

API = settings.API_V1_STR
PW = "Vendor#Secure123"


def H(t):
    return {"Authorization": f"Bearer {t}"}


async def owner(client, mock_db, name="Ledger Shop", plan="pro", branches=("br-a", "br-b")):
    r = await client.post(f"{API}/auth/register-vendor", json={
        "business_name": name, "email": f"o@{name.lower().replace(' ', '')}.example.com", "password": PW,
        "owner_name": "Owner One", "plan_id": plan})
    d = r.json()
    await mock_db.tenants.update_one({"tenant_id": d["tenant_id"]}, {"$set": {"branches": [{"branch_id": b, "name": b} for b in branches], "plan_id": plan}})
    await mock_db.subscriptions.update_one({"tenant_id": d["tenant_id"]}, {"$set": {"plan_id": plan}})
    return d["tenant_id"], d["access_token"]


async def product(client, tok, sku="L1", price=10000, stock=50):
    r = await client.post(f"{API}/catalog/products", headers=H(tok), json={"sku": sku, "name_en": f"Product {sku}", "unit_price_cents": price, "stock_quantity": stock})
    return r.json()


def line(p, qty=1):
    return {"product_id": p["product_id"], "product_name": p["name_en"], "quantity": qty, "unit_price_cents": p["unit_price_cents"],
            "tax_rate_basis_points": 0, "tax_inclusive": True}


async def pending_invoice(client, tok, p, qty=1, **extra):
    r = await client.post(f"{API}/billing/invoices", headers=H(tok), json={"payment_method": "CASH", "payment_status": "PENDING", "items": [line(p, qty)], **extra})
    assert r.status_code == 201, r.text
    return r.json()


async def paid_invoice(client, tok, p, qty=1, **extra):
    r = await client.post(f"{API}/billing/invoices", headers=H(tok), json={"payment_method": "CASH", "payment_status": "PAID", "items": [line(p, qty)], **extra})
    assert r.status_code == 201, r.text
    return r.json()


async def staff(client, owner_tok, email, role="CASHIER", branch_ids=None):
    await client.post(f"{API}/users/", headers=H(owner_tok), json={"email": email, "full_name": "Staff Member", "password": PW, "role": role, "branch_ids": branch_ids or []})
    return (await client.post(f"{API}/auth/login", json={"email": email, "password": PW})).json()["access_token"]


# ================= field encryption =================

@pytest.mark.asyncio
async def test_customer_pii_encrypted_at_rest_searchable_by_exact_phone_only(client, mock_db):
    tid, tok = await owner(client, mock_db)
    r = await client.post(f"{API}/customers", headers=H(tok), json={"name": "Asha Rao", "phone": "+91 98765 43210", "email": "Asha@Example.com",
                                                                   "address": "12 MG Road", "tax_id": "29ABCDE1234F1Z5"})
    assert r.status_code == 201 and r.json()["phone"] == "+91 98765 43210"
    raw = await mock_db.customers.find_one({"tenant_id": tid})
    blob = json.dumps(raw, default=str)
    for secret in ("9876543210", "98765 43210", "Asha@Example.com", "12 MG Road", "29ABCDE1234F1Z5"):
        assert secret not in blob
    assert isinstance(raw["phone"], dict) and raw["phone"]["kid"] and raw["name"] == "Asha Rao"
    assert raw["phone_idx"] and "98765" not in raw["phone_idx"]

    assert len((await client.get(f"{API}/customers", headers=H(tok), params={"search": "919876543210"})).json()) == 1  # same number, other format
    assert (await client.get(f"{API}/customers", headers=H(tok), params={"search": "987654"})).json() == []           # partial phone: no match
    assert len((await client.get(f"{API}/customers", headers=H(tok), params={"search": "asha@example.com"})).json()) == 1
    assert len((await client.get(f"{API}/customers", headers=H(tok), params={"search": "asha"})).json()) == 1
    dup = await client.post(f"{API}/customers", headers=H(tok), json={"name": "Other", "phone": "9876543210"})
    assert dup.status_code == 400


@pytest.mark.asyncio
async def test_ciphertext_cannot_be_moved_between_records_and_legacy_plaintext_still_reads(client, mock_db):
    a = fc.enc("customers", "cus-A", "phone", "5551234567")
    assert fc.dec("customers", "cus-A", "phone", a) == "5551234567"
    assert fc.dec("customers", "cus-B", "phone", a) == ""            # moved to another record: refused, no crash
    assert fc.dec("customers", "cus-A", "address", a) == ""          # moved to another field: refused
    assert fc.dec("invoices", "inv-1", "customer_phone", "0099887766") == "0099887766"  # legacy plaintext
    assert fc.blind_index("phone", "(555) 123-4567") == fc.blind_index("phone", "5551234567")
    assert fc.blind_index("phone", "5551234567") != fc.blind_index("email", "5551234567")


@pytest.mark.asyncio
async def test_invoice_customer_data_encrypted_decrypted_searchable_and_exported(client, mock_db):
    tid, tok = await owner(client, mock_db)
    p = await product(client, tok)
    inv = await paid_invoice(client, tok, p, customer_name="Ravi", customer_phone="9123456780", customer_address="5 Park St", customer_tax_id="GSTIN123")
    assert inv["customer_phone"] == "9123456780" and inv["customer_address"] == "5 Park St"
    raw = await mock_db.invoices.find_one({"invoice_id": inv["invoice_id"]})
    assert "9123456780" not in json.dumps(raw, default=str) and "5 Park St" not in json.dumps(raw, default=str)
    got = (await client.get(f"{API}/billing/invoices/{inv['invoice_id']}", headers=H(tok))).json()
    assert got["customer_phone"] == "9123456780" and got["customer_tax_id"] == "GSTIN123"
    assert len((await client.get(f"{API}/billing/invoices", headers=H(tok), params={"search": "9123456780"})).json()) == 1
    assert (await client.get(f"{API}/billing/invoices", headers=H(tok), params={"search": "912345"})).json() == []
    xl = await client.get(f"{API}/excel/invoices/export", headers=H(tok))
    ws = openpyxl.load_workbook(io.BytesIO(xl.content)).active
    assert "9123456780" in [str(c.value) for row in ws.iter_rows() for c in row]
    # legacy plaintext invoice (created before encryption) remains readable
    await mock_db.invoices.update_one({"invoice_id": inv["invoice_id"]}, {"$set": {"customer_phone": "0011223344"}})
    assert (await client.get(f"{API}/billing/invoices/{inv['invoice_id']}", headers=H(tok))).json()["customer_phone"] == "0011223344"


@pytest.mark.asyncio
async def test_customers_are_tenant_scoped_and_used_on_invoices(client, mock_db):
    tid, tok = await owner(client, mock_db, "Alpha Cust")
    _, other = await owner(client, mock_db, "Beta Cust")
    c = (await client.post(f"{API}/customers", headers=H(tok), json={"name": "Asha", "phone": "9000000001"})).json()
    assert (await client.get(f"{API}/customers/{c['customer_id']}", headers=H(other))).status_code == 404
    assert (await client.put(f"{API}/customers/{c['customer_id']}", headers=H(other), json={"name": "Hijack"})).status_code == 404
    assert (await client.get(f"{API}/customers", headers=H(other))).json() == []
    p = await product(client, other)
    r = await client.post(f"{API}/billing/invoices", headers=H(other), json={"payment_method": "CASH", "payment_status": "PAID", "customer_id": c["customer_id"], "items": [line(p)]})
    assert r.status_code == 404  # another business's customer cannot be attached
    p2 = await product(client, tok)
    ok = await paid_invoice(client, tok, p2, customer_id=c["customer_id"])
    assert ok["customer_name"] == "Asha" and ok["customer_phone"] == "9000000001" and ok["customer_id"] == c["customer_id"]
    upd = await client.put(f"{API}/customers/{c['customer_id']}", headers=H(tok), json={"phone": "9000000002", "name": "Asha R"})
    assert upd.json()["phone"] == "9000000002" and upd.json()["name"] == "Asha R"
    assert (await client.post(f"{API}/customers", headers=H(tok), json={"name": "<b>x</b>"})).status_code == 422


# ================= payment ledger =================

@pytest.mark.asyncio
async def test_partial_payments_balance_overpayment_and_idempotency(client, mock_db):
    tid, tok = await owner(client, mock_db)
    p = await product(client, tok)
    inv = await pending_invoice(client, tok, p)
    iid = inv["invoice_id"]
    assert inv["payment_status"] == "PENDING" and inv["balance_cents"] == 10000
    r = await client.post(f"{API}/billing/invoices/{iid}/payments", headers=H(tok), json={"amount_cents": 4000, "method": "UPI", "idempotency_key": "k1"})
    assert r.status_code == 201 and r.json()["payment_status"] == "PARTIAL" and r.json()["paid_cents"] == 4000 and r.json()["balance_cents"] == 6000
    again = await client.post(f"{API}/billing/invoices/{iid}/payments", headers=H(tok), json={"amount_cents": 4000, "method": "UPI", "idempotency_key": "k1"})
    assert again.json()["paid_cents"] == 4000  # retry is a no-op
    over = await client.post(f"{API}/billing/invoices/{iid}/payments", headers=H(tok), json={"amount_cents": 7000})
    assert over.status_code == 400 and over.json()["detail"]["code"] == "OVERPAYMENT"
    done = await client.post(f"{API}/billing/invoices/{iid}/payments", headers=H(tok), json={"amount_cents": 6000})
    assert done.json()["payment_status"] == "PAID" and done.json()["balance_cents"] == 0
    led = (await client.get(f"{API}/billing/invoices/{iid}/payments", headers=H(tok))).json()
    assert led["net_paid_cents"] == 10000 and len(led["entries"]) == 2
    assert (await client.post(f"{API}/billing/invoices/{iid}/payments", headers=H(tok), json={"amount_cents": 1})).status_code == 400


@pytest.mark.asyncio
async def test_concurrent_payments_never_exceed_total(client, mock_db):
    tid, tok = await owner(client, mock_db)
    p = await product(client, tok)
    inv = await pending_invoice(client, tok, p)
    rs = await asyncio.gather(*[client.post(f"{API}/billing/invoices/{inv['invoice_id']}/payments", headers=H(tok), json={"amount_cents": 3000}) for _ in range(6)])
    ok = [r for r in rs if r.status_code == 201]
    assert 1 <= len(ok) <= 3
    led = (await client.get(f"{API}/billing/invoices/{inv['invoice_id']}/payments", headers=H(tok))).json()
    assert led["net_paid_cents"] <= 10000 and led["net_paid_cents"] == 3000 * len(ok)


@pytest.mark.asyncio
async def test_deposit_at_billing_time_is_partial_with_opening_ledger_entry(client, mock_db):
    tid, tok = await owner(client, mock_db)
    p = await product(client, tok)
    inv = await pending_invoice(client, tok, p, paid_cents=3000)
    assert inv["payment_status"] == "PARTIAL" and inv["paid_cents"] == 3000 and inv["balance_cents"] == 7000
    led = (await client.get(f"{API}/billing/invoices/{inv['invoice_id']}/payments", headers=H(tok))).json()
    assert len(led["entries"]) == 1 and led["entries"][0]["amount_cents"] == 3000


@pytest.mark.asyncio
async def test_refunds_are_bounded_idempotent_and_permissioned(client, mock_db):
    tid, tok = await owner(client, mock_db)
    p = await product(client, tok)
    inv = await paid_invoice(client, tok, p)
    iid = inv["invoice_id"]
    cashier = await staff(client, tok, "c@ledgershop.example.com")
    assert (await client.post(f"{API}/billing/invoices/{iid}/refunds", headers=H(cashier), json={"amount_cents": 100, "reason": "Goodwill"})).status_code == 403
    r = await client.post(f"{API}/billing/invoices/{iid}/refunds", headers=H(tok), json={"amount_cents": 4000, "reason": "Damaged", "idempotency_key": "r1"})
    assert r.status_code == 201 and r.json()["paid_cents"] == 6000 and r.json()["payment_status"] == "PARTIAL"
    assert (await client.post(f"{API}/billing/invoices/{iid}/refunds", headers=H(tok), json={"amount_cents": 4000, "reason": "Damaged", "idempotency_key": "r1"})).json()["paid_cents"] == 6000
    over = await client.post(f"{API}/billing/invoices/{iid}/refunds", headers=H(tok), json={"amount_cents": 7000, "reason": "Too much"})
    assert over.status_code == 400 and over.json()["detail"]["code"] == "REFUND_EXCEEDS_PAID"
    last = await client.post(f"{API}/billing/invoices/{iid}/refunds", headers=H(tok), json={"amount_cents": 6000, "reason": "Rest"})
    assert last.json()["payment_status"] == "REFUNDED" and last.json()["paid_cents"] == 0
    led = (await client.get(f"{API}/billing/invoices/{iid}/payments", headers=H(tok))).json()
    assert led["total_paid_cents"] == 10000 and led["total_refunded_cents"] == 10000 and len(led["entries"]) == 3


@pytest.mark.asyncio
async def test_return_leaves_refund_due_until_refunded(client, mock_db):
    tid, tok = await owner(client, mock_db)
    p = await product(client, tok)
    inv = await paid_invoice(client, tok, p)
    ret = await client.post(f"{API}/billing/invoices/{inv['invoice_id']}/return", headers=H(tok), json={"reason": "Customer return"})
    assert ret.json()["payment_status"] == "REFUND_DUE" and ret.json()["refund_due_cents"] == 10000
    done = await client.post(f"{API}/billing/invoices/{inv['invoice_id']}/refunds", headers=H(tok), json={"amount_cents": 10000, "reason": "Return refund"})
    assert done.json()["refund_due_cents"] == 0 and done.json()["payment_status"] == "REFUNDED"
    assert (await client.post(f"{API}/billing/invoices/{inv['invoice_id']}/payments", headers=H(tok), json={"amount_cents": 1})).status_code == 400  # not payable any more


@pytest.mark.asyncio
async def test_legacy_pre_ledger_invoice_is_backfilled_before_refund(client, mock_db):
    tid, tok = await owner(client, mock_db)
    p = await product(client, tok)
    inv = await paid_invoice(client, tok, p)
    await mock_db.invoice_payments.delete_many({"invoice_id": inv["invoice_id"]})  # simulate an invoice from before the ledger
    r = await client.post(f"{API}/billing/invoices/{inv['invoice_id']}/refunds", headers=H(tok), json={"amount_cents": 3000, "reason": "Partial refund"})
    assert r.status_code == 201 and r.json()["paid_cents"] == 7000
    led = (await client.get(f"{API}/billing/invoices/{inv['invoice_id']}/payments", headers=H(tok))).json()
    assert [e["amount_cents"] for e in led["entries"]] == [10000, -3000]


@pytest.mark.asyncio
async def test_gateway_payment_settles_only_the_remaining_balance(client, mock_db):
    tid, tok = await owner(client, mock_db)
    await setup_gateway(client, tok)
    p = await product(client, tok)
    inv = await pending_invoice(client, tok, p, paid_cents=4000)
    order = (await client.post(f"{API}/payments/razorpay/create-order", headers=H(tok), json={"invoice_id": inv["invoice_id"], "amount_cents": 6000})).json()
    assert (await client.post(f"{API}/payments/razorpay/create-order", headers=H(tok), json={"invoice_id": inv["invoice_id"], "amount_cents": 10000})).status_code == 400
    sig = hmac.new(KEY_SECRET.encode(), f"{order['order_id']}|pay_x".encode(), hashlib.sha256).hexdigest()
    ok = await client.post(f"{API}/payments/razorpay/verify", headers=H(tok), json={"order_id": order["order_id"], "payment_id": "pay_x", "signature": sig})
    assert ok.status_code == 200
    doc = await mock_db.invoices.find_one({"invoice_id": inv["invoice_id"]})
    assert doc["payment_status"] == "PAID" and doc["paid_cents"] == 10000
    led = (await client.get(f"{API}/billing/invoices/{inv['invoice_id']}/payments", headers=H(tok))).json()
    assert sorted(e["amount_cents"] for e in led["entries"]) == [4000, 6000]


@pytest.mark.asyncio
async def test_customer_balance_follows_the_ledger_and_credit_limit(client, mock_db):
    tid, tok = await owner(client, mock_db)
    p = await product(client, tok)
    c = (await client.post(f"{API}/customers", headers=H(tok), json={"name": "On Credit", "phone": "9111111111", "credit_limit_cents": 12000})).json()
    a = await pending_invoice(client, tok, p, customer_id=c["customer_id"])
    b = await pending_invoice(client, tok, p, customer_id=c["customer_id"], paid_cents=2000)
    bal = (await client.get(f"{API}/customers/{c['customer_id']}/balance", headers=H(tok))).json()
    assert bal["outstanding_cents"] == 18000 and bal["over_credit_limit"] is True and len(bal["unpaid_invoices"]) == 2
    await client.post(f"{API}/billing/invoices/{a['invoice_id']}/payments", headers=H(tok), json={"amount_cents": 10000})
    bal = (await client.get(f"{API}/customers/{c['customer_id']}/balance", headers=H(tok))).json()
    assert bal["outstanding_cents"] == 8000 and bal["over_credit_limit"] is False
    listed = (await client.get(f"{API}/customers", headers=H(tok))).json()
    assert listed[0]["outstanding_cents"] == 8000
    await client.post(f"{API}/billing/invoices/{b['invoice_id']}/void", headers=H(tok))
    assert (await client.get(f"{API}/customers/{c['customer_id']}/balance", headers=H(tok))).json()["outstanding_cents"] == 0  # voided invoices owe nothing


@pytest.mark.asyncio
async def test_editing_total_rederives_payment_status(client, mock_db):
    tid, tok = await owner(client, mock_db)
    p = await product(client, tok)
    inv = await paid_invoice(client, tok, p, qty=1)
    r = await client.put(f"{API}/billing/invoices/{inv['invoice_id']}", headers=H(tok), json={"payment_method": "CASH", "payment_status": "PAID", "items": [line(p, 2)]})
    assert r.status_code == 200 and r.json()["total_cents"] == 20000
    assert r.json()["payment_status"] == "PARTIAL" and r.json()["balance_cents"] == 10000  # no longer fully paid


# ================= backups =================

async def seed_data(client, mock_db, name="Backup Shop"):
    tid, tok = await owner(client, mock_db, name)
    p = await product(client, tok, "BK1", stock=20)
    c = (await client.post(f"{API}/customers", headers=H(tok), json={"name": "Backup Customer", "phone": "9222222222"})).json()
    inv = await paid_invoice(client, tok, p, qty=2, customer_id=c["customer_id"])
    return tid, tok, p, inv


@pytest.mark.asyncio
async def test_backup_is_encrypted_verified_and_downloadable(client, mock_db):
    tid, tok, p, inv = await seed_data(client, mock_db)
    r = await client.post(f"{API}/backups", headers=H(tok))
    assert r.status_code == 201 and r.json()["status"] == "VERIFIED" and r.json()["counts"]["invoices"] == 1 and r.json()["counts"]["products"] == 1
    bid = r.json()["backup_id"]
    stored = " ".join([c["data"] async for c in mock_db.backup_chunks.find({"backup_id": bid})])
    for secret in (p["name_en"], "Backup Customer", "9222222222", tid, inv["invoice_number"]):
        assert secret not in stored  # nothing readable in the stored blob
    dl = await client.get(f"{API}/backups/{bid}/download", headers=H(tok))
    assert dl.status_code == 200 and dl.headers["cache-control"] == "no-store"
    pkg = json.loads(dl.content)
    assert pkg["envelope"]["kid"] and "Backup Customer" not in dl.text
    assert (await client.get(f"{API}/backups", headers=H(tok))).json()[0]["backup_id"] == bid
    assert "ciphertext_sha256" not in (await client.get(f"{API}/backups", headers=H(tok))).text


@pytest.mark.asyncio
async def test_tampered_or_truncated_backup_fails_verification(client, mock_db):
    tid, tok, p, inv = await seed_data(client, mock_db)
    bid = (await client.post(f"{API}/backups", headers=H(tok))).json()["backup_id"]
    chunk = await mock_db.backup_chunks.find_one({"backup_id": bid, "idx": 0})
    flipped = ("A" if chunk["data"][10] != "A" else "B")
    await mock_db.backup_chunks.update_one({"_id": chunk["_id"]}, {"$set": {"data": chunk["data"][:10] + flipped + chunk["data"][11:]}})
    v = (await client.post(f"{API}/backups/{bid}/verify", headers=H(tok))).json()
    assert v["ok"] is False and "integrity" in v["problem"].lower()
    assert (await client.get(f"{API}/backups/{bid}/download", headers=H(tok))).status_code == 409
    assert (await client.post(f"{API}/backups/{bid}/restore-preview", headers=H(tok))).status_code == 400  # unverified: cannot restore
    # hash matches but ciphertext altered (attacker also recomputed the hash): AES-GCM tag still catches it
    bid2 = (await client.post(f"{API}/backups", headers=H(tok))).json()["backup_id"]
    ch = await mock_db.backup_chunks.find_one({"backup_id": bid2, "idx": 0})
    bad = ch["data"][:10] + ("A" if ch["data"][10] != "A" else "B") + ch["data"][11:]
    await mock_db.backup_chunks.update_one({"_id": ch["_id"]}, {"$set": {"data": bad}})
    await mock_db.backups.update_one({"backup_id": bid2}, {"$set": {"ciphertext_sha256": hashlib.sha256(bad.encode()).hexdigest()}})
    v2 = (await client.post(f"{API}/backups/{bid2}/verify", headers=H(tok))).json()
    assert v2["ok"] is False and "decrypt" in v2["problem"].lower()


@pytest.mark.asyncio
async def test_backups_are_tenant_isolated_and_owner_only(client, mock_db):
    tid, tok, p, inv = await seed_data(client, mock_db, "Alpha Backup")
    _, other = await owner(client, mock_db, "Beta Backup")
    bid = (await client.post(f"{API}/backups", headers=H(tok))).json()["backup_id"]
    assert (await client.get(f"{API}/backups", headers=H(other))).json() == []
    for method, path in [("get", f"/backups/{bid}/download"), ("post", f"/backups/{bid}/verify")]:
        assert (await getattr(client, method)(f"{API}{path}", headers=H(other))).status_code == 404
    assert (await client.post(f"{API}/backups/{bid}/restore-preview", headers=H(other))).status_code == 400
    mgr = await staff(client, tok, "m@alphabackup.example.com", role="MANAGER")
    assert (await client.post(f"{API}/backups", headers=H(mgr))).status_code == 403
    assert (await client.get(f"{API}/backups/{bid}/download", headers=H(mgr))).status_code == 403


@pytest.mark.asyncio
async def test_restore_requires_preview_token_replaces_data_and_takes_safety_copy(client, mock_db):
    tid, tok, p, inv = await seed_data(client, mock_db)
    bid = (await client.post(f"{API}/backups", headers=H(tok))).json()["backup_id"]
    # damage after the backup: delete the product, add a junk one, bump the invoice counter
    await mock_db.products.delete_many({"tenant_id": tid})
    await mock_db.products.insert_one({"product_id": "junk", "tenant_id": tid, "sku": "JUNK", "name_en": "Junk", "unit_price_cents": 1, "stock_quantity": 0})
    prev = (await client.post(f"{API}/backups/{bid}/restore-preview", headers=H(tok))).json()
    assert prev["backup_counts"]["products"] == 1 and prev["current_counts"]["products"] == 1 and prev["confirm_token"]
    assert (await client.post(f"{API}/backups/{bid}/restore", headers=H(tok), json={"confirm_token": "x" * 30})).status_code == 409
    res = await client.post(f"{API}/backups/{bid}/restore", headers=H(tok), json={"confirm_token": prev["confirm_token"]})
    assert res.status_code == 200
    assert {x["sku"] async for x in mock_db.products.find({"tenant_id": tid})} == {"BK1"}
    assert await mock_db.invoices.count_documents({"tenant_id": tid}) == 1
    safety = await mock_db.backups.find_one({"backup_id": res.json()["safety_backup_id"]})
    assert safety["kind"] == "PRE_RESTORE" and safety["status"] == "VERIFIED" and safety["counts"]["products"] == 1
    assert (await client.post(f"{API}/backups/{bid}/restore", headers=H(tok), json={"confirm_token": prev["confirm_token"]})).status_code == 409  # single use
    assert await mock_db.audit_logs.find_one({"action": "BACKUP_RESTORED"})
    from app.services import audit
    assert (await audit.verify_chain(mock_db, "audit_logs", tid))["ok"]  # restore never rewrites the audit chain


@pytest.mark.asyncio
async def test_failed_restore_puts_previous_data_back(client, mock_db, monkeypatch):
    tid, tok, p, inv = await seed_data(client, mock_db)
    bid = (await client.post(f"{API}/backups", headers=H(tok))).json()["backup_id"]
    await mock_db.products.insert_one({"product_id": "keep", "tenant_id": tid, "sku": "KEEP", "name_en": "Keep me", "unit_price_cents": 1, "stock_quantity": 3})
    prev = (await client.post(f"{API}/backups/{bid}/restore-preview", headers=H(tok))).json()

    real = bs._replace_all
    calls = {"n": 0}

    async def flaky(db, tenant_id, data):
        calls["n"] += 1
        if calls["n"] == 1:
            await db.products.delete_many({"tenant_id": tenant_id})  # partway: data already gone
            raise RuntimeError("disk full")
        return await real(db, tenant_id, data)

    monkeypatch.setattr(bs, "_replace_all", flaky)
    res = await client.post(f"{API}/backups/{bid}/restore", headers=H(tok), json={"confirm_token": prev["confirm_token"]})
    assert res.status_code == 409 and "put back" in res.json()["detail"]
    assert {x["sku"] async for x in mock_db.products.find({"tenant_id": tid})} == {"BK1", "KEEP"}  # exactly as before the attempt


@pytest.mark.asyncio
async def test_backup_containing_foreign_records_is_refused(client, mock_db, monkeypatch):
    tid, tok, p, inv = await seed_data(client, mock_db)
    real = bs._collect

    async def poisoned(db, tenant_id):
        data = await real(db, tenant_id)
        data["products"].append({"product_id": "evil", "tenant_id": "tnt-victim", "sku": "EVIL", "name_en": "x", "unit_price_cents": 1})
        return data

    monkeypatch.setattr(bs, "_collect", poisoned)
    bid = (await client.post(f"{API}/backups", headers=H(tok))).json()["backup_id"]
    monkeypatch.undo()
    prev = (await client.post(f"{API}/backups/{bid}/restore-preview", headers=H(tok))).json()
    res = await client.post(f"{API}/backups/{bid}/restore", headers=H(tok), json={"confirm_token": prev["confirm_token"]})
    assert res.status_code == 409
    assert await mock_db.products.count_documents({"sku": "EVIL"}) == 0
    assert await mock_db.products.count_documents({"tenant_id": tid, "sku": "BK1"}) == 1


@pytest.mark.asyncio
async def test_retention_and_scheduler(client, mock_db, monkeypatch):
    tid, tok, p, inv = await seed_data(client, mock_db)
    monkeypatch.setattr(settings, "BACKUP_RETENTION_COUNT", 2)
    ids = [(await client.post(f"{API}/backups", headers=H(tok))).json()["backup_id"] for _ in range(4)]
    left = [m["backup_id"] async for m in mock_db.backups.find({"tenant_id": tid})]
    assert len(left) == 2 and set(left) == set(ids[-2:])
    assert await mock_db.backup_chunks.count_documents({"backup_id": ids[0]}) == 0  # expired backup data is deleted, not just hidden
    monkeypatch.setattr(settings, "BACKUP_INTERVAL_HOURS", 24)
    made = await bs.run_scheduled(mock_db)
    assert made >= 1 and await mock_db.backups.count_documents({"tenant_id": tid, "kind": "SCHEDULED"}) == 1
    await mock_db.system_state.update_one({"key": "backup_scheduler"}, {"$set": {"locked_until": None}})
    assert await bs.run_scheduled(mock_db) == 0  # not due again yet
    monkeypatch.setattr(settings, "BACKUP_INTERVAL_HOURS", 0)
    assert await bs.run_scheduled(mock_db) == 0
