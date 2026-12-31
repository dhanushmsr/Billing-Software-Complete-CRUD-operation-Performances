"""Excel import/export hardening."""
import io
import os
import zipfile

import openpyxl
import pytest

from app.core.config import settings
from app.services.excel_service import generate_product_template, parse_and_validate_products_excel
from app.services import xlsx_safety as xs

API = settings.API_V1_STR
PW = "Vendor#Secure123"
HEAD = ["SKU *", "Product Name *", "Barcode", "Unit", "Selling Price *", "Purchase Price", "Tax Rate %",
        "Tax Inclusive (Yes/No)", "Stock Quantity", "Min Stock Alert", "Category"]


def H(t):
    return {"Authorization": f"Bearer {t}"}


def book(rows, headers=HEAD, title="Products Template"):
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = title
    ws.append(headers)
    for r in rows:
        ws.append(r)
    b = io.BytesIO()
    wb.save(b)
    return b.getvalue()


def row(sku="S1", name="Widget", barcode="", unit="PCS", price=10, cost=5, tax=18, inc="Yes", stock=5, alert=2, cat="X"):
    return [sku, name, barcode, unit, price, cost, tax, inc, stock, alert, cat]


async def owner(client, mock_db, name="XL Shop", plan="pro"):
    r = await client.post(f"{API}/auth/register-vendor", json={
        "business_name": name, "email": f"o@{name.lower().replace(' ', '')}.example.com", "password": PW,
        "owner_name": "Owner One", "plan_id": plan})
    assert r.status_code == 201, r.text
    tid = r.json()["tenant_id"]
    if plan != "basic":
        await mock_db.tenants.update_one({"tenant_id": tid}, {"$set": {"plan_id": plan}})
        await mock_db.subscriptions.update_one({"tenant_id": tid}, {"$set": {"plan_id": plan}})
    return tid, r.json()["access_token"]


async def upload(client, tok, data, name="p.xlsx", **params):
    return await client.post(f"{API}/excel/products/import", headers=H(tok), params=params,
                             files={"file": (name, data, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")})


# ---------------- archive safety ----------------

def test_zip_bomb_macro_and_garbage_rejected():
    good = book([row()])
    assert parse_and_validate_products_excel(good)[0]

    def with_entry(name, payload):
        out = io.BytesIO()
        with zipfile.ZipFile(io.BytesIO(good)) as src, zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as dst:
            for i in src.infolist():
                dst.writestr(i, src.read(i.filename))
            dst.writestr(name, payload)
        return out.getvalue()

    bomb = with_entry("xl/padding.bin", b"\0" * (70 * 1024 * 1024))  # ~70KB on the wire, 70MB expanded
    assert len(bomb) < xs.MAX_UPLOAD_BYTES
    for bad, why in [(bomb, "expands"), (with_entry("xl/vbaProject.bin", b"x"), "Macro"), (b"PK\x03\x04garbage", "valid"),
                     (b"not a zip at all", "Invalid file format"), (b"", "Invalid file format")]:
        with pytest.raises(ValueError) as e:
            parse_and_validate_products_excel(bad)
        assert why.lower() in str(e.value).lower()

    # error text must not expose library internals
    try:
        parse_and_validate_products_excel(b"PK\x03\x04garbage")
    except ValueError as e:
        assert "openpyxl" not in str(e) and "zipfile" not in str(e).lower() and "Traceback" not in str(e)


def test_row_cap_enforced():
    wb = openpyxl.Workbook(write_only=True)
    ws = wb.create_sheet("Products Template")
    ws.append(HEAD)
    for i in range(xs.MAX_DATA_ROWS + 5):
        ws.append(row(sku=f"S{i}"))
    b = io.BytesIO()
    wb.save(b)
    with pytest.raises(ValueError, match="Too many rows"):
        parse_and_validate_products_excel(b.getvalue())


# ---------------- strict headers and typed values ----------------

def test_strict_headers_exact_match_only():
    with pytest.raises(ValueError, match="Unexpected column"):
        parse_and_validate_products_excel(book([row() + ["junk"]], HEAD + ["Notes"]))
    with pytest.raises(ValueError, match="Missing required"):
        parse_and_validate_products_excel(book([["S", 1]], ["SKU", "Selling Price"]))
    with pytest.raises(ValueError, match="more than once"):
        parse_and_validate_products_excel(book([["S", "N", 1, 2]], ["SKU", "Product Name", "Selling Price", "Selling Price"]))
    # "Purchase Price" must never be mistaken for the selling price
    rows, errs = parse_and_validate_products_excel(book([["S1", "N", 7, 3]], ["SKU", "Product Name", "Selling Price", "Purchase Price"]))
    assert rows[0]["unit_price_cents"] == 700 and rows[0]["purchase_price_cents"] == 300


def test_money_uses_decimal_and_rejects_bad_numbers():
    rows, errs = parse_and_validate_products_excel(book([row(price=1.005, cost="0.10", tax=5.25)]))
    assert rows[0]["unit_price_cents"] == 101 and rows[0]["purchase_price_cents"] == 10 and rows[0]["tax_rate_basis_points"] == 525
    bad = [row(sku="a", price=float("inf")), row(sku="b", price=float("nan")), row(sku="c", price=1e300),
           row(sku="d", price=-1), row(sku="e", stock=12.9), row(sku="f", stock=1e12), row(sku="g", inc="maybe"),
           row(sku="h", tax=150), row(sku="i", price=True), row(sku="j", alert="x")]
    rows, errs = parse_and_validate_products_excel(book(bad))
    assert rows == [] and {e["row"] for e in errs} == set(range(2, 12))  # every bad row reported, none crashed


def test_values_are_stored_raw_and_formulas_are_rejected():
    rows, errs = parse_and_validate_products_excel(book([row(sku="-5", name="@home"), row(sku="F1", name="=SUM(A1)")]))
    assert rows[0]["sku"] == "-5" and rows[0]["name_en"] == "@home"  # escaping happens on export only
    assert len(rows) == 1 and errs[0]["field"] == "formula" and errs[0]["row"] == 3


def test_duplicate_sku_case_and_barcode_in_file():
    rows, errs = parse_and_validate_products_excel(book([row("abc", barcode="111"), row("ABC", barcode="222"), row("x", barcode="111")]))
    assert len(rows) == 1 and {e["field"] for e in errs} == {"sku", "barcode"}


# ---------------- endpoint behaviour ----------------

@pytest.mark.asyncio
async def test_upload_limits_and_type_checks(client, mock_db):
    _, tok = await owner(client, mock_db)
    big = os.urandom(xs.MAX_UPLOAD_BYTES + 1024)
    assert (await upload(client, tok, big)).status_code == 413
    assert (await upload(client, tok, b"x", name="p.csv")).status_code == 400
    assert (await upload(client, tok, b"PK\x03\x04junk")).status_code == 400


@pytest.mark.asyncio
async def test_all_or_nothing_dry_run_and_history(client, mock_db):
    tid, tok = await owner(client, mock_db)
    mixed = book([row("OK1"), row("OK2", price=-3)])
    r = await upload(client, tok, mixed)
    assert r.json()["success"] is False and await mock_db.products.count_documents({"tenant_id": tid}) == 0  # nothing partial

    good = book([row("A1", barcode="9001"), row("A2", barcode="9002")])
    prev = await upload(client, tok, good, dry_run="true")
    assert prev.json()["success"] and prev.json()["imported_count"] == 2 and await mock_db.products.count_documents({"tenant_id": tid}) == 0
    done = await upload(client, tok, good)
    assert done.json()["imported_count"] == 2 and await mock_db.products.count_documents({"tenant_id": tid}) == 2
    hist = (await client.get(f"{API}/excel/products/imports", headers=H(tok))).json()
    assert {j["status"] for j in hist} >= {"REJECTED_INVALID_ROWS", "PREVIEW", "COMMITTED"}
    jid = next(j["import_id"] for j in hist if j["status"] == "REJECTED_INVALID_ROWS")
    rep = await client.get(f"{API}/excel/products/imports/{jid}/errors", headers=H(tok))
    assert rep.status_code == 200 and rep.headers["cache-control"] == "no-store"
    ws = openpyxl.load_workbook(io.BytesIO(rep.content)).active
    assert ws.max_row >= 2
    # ledger rows exist for initial stock, even for imports
    assert await mock_db.stock_movements.count_documents({"movement_type": "INITIAL_STOCK", "reference_id": done.json()["import_id"]}) == 2


@pytest.mark.asyncio
async def test_duplicate_strategies_and_barcode_collisions(client, mock_db):
    tid, tok = await owner(client, mock_db)
    await upload(client, tok, book([row("A1", name="Old", barcode="9001", stock=5)]))
    skip = (await upload(client, tok, book([row("A1", name="New", barcode="9001")]), duplicate_strategy="skip")).json()
    assert skip["skipped_count"] == 1 and (await mock_db.products.find_one({"sku": "A1"}))["name_en"] == "Old"
    rej = (await upload(client, tok, book([row("A1")]), duplicate_strategy="reject")).json()
    assert rej["success"] is False and (await mock_db.products.find_one({"sku": "A1"}))["name_en"] == "Old"
    clash = (await upload(client, tok, book([row("B9", barcode="9001")]))).json()
    assert clash["success"] is False and clash["errors"][0]["field"] == "barcode"
    upd = (await upload(client, tok, book([row("A1", name="New", barcode="9001", stock=12)]), duplicate_strategy="update")).json()
    p = await mock_db.products.find_one({"sku": "A1"})
    assert upd["updated_count"] == 1 and p["name_en"] == "New" and p["stock_quantity"] == 12
    mv = [m async for m in mock_db.stock_movements.find({"product_id": p["product_id"], "movement_type": "IMPORT_ADJUSTMENT"})]
    assert len(mv) == 1 and mv[0]["quantity_delta"] == 7


@pytest.mark.asyncio
async def test_failure_midway_rolls_everything_back(client, mock_db, monkeypatch):
    tid, tok = await owner(client, mock_db)
    await upload(client, tok, book([row("E1", name="Before", stock=3)]))
    cls = type(mock_db.products)
    real = cls.insert_one
    calls = {"n": 0}

    async def flaky(self, doc, *a, **k):
        if isinstance(doc, dict) and "product_id" in doc and doc.get("sku", "").startswith("N"):
            calls["n"] += 1
            if calls["n"] == 2:
                raise RuntimeError("disk full")
        return await real(self, doc, *a, **k)

    monkeypatch.setattr(cls, "insert_one", flaky)
    before = await mock_db.products.count_documents({"tenant_id": tid})
    r = await upload(client, tok, book([row("E1", name="After", stock=99), row("N1"), row("N2")]), duplicate_strategy="update")
    assert r.status_code == 409
    monkeypatch.undo()
    assert await mock_db.products.count_documents({"tenant_id": tid}) == before
    e1 = await mock_db.products.find_one({"sku": "E1"})
    assert e1["name_en"] == "Before" and e1["stock_quantity"] == 3  # the update was reverted too


@pytest.mark.asyncio
async def test_plan_limit_checked_before_any_write_and_tenant_isolation(client, mock_db):
    tid, tok = await owner(client, mock_db, "Tiny Shop", plan="pro")
    await mock_db.plans.update_one({"plan_id": "pro"}, {"$set": {"max_products": 2}})
    r = (await upload(client, tok, book([row("P1"), row("P2"), row("P3")]))).json()
    assert r["success"] is False and r["errors"][0]["field"] == "plan_limit" and await mock_db.products.count_documents({"tenant_id": tid}) == 0
    await upload(client, tok, book([row("P1"), row("P2")]))
    t2, tok2 = await owner(client, mock_db, "Other Shop", plan="pro")
    await mock_db.plans.update_one({"plan_id": "pro"}, {"$set": {"max_products": 1000}})
    ok = (await upload(client, tok2, book([row("P1")]))).json()  # same SKU in another tenant is fine
    assert ok["imported_count"] == 1
    assert await mock_db.products.count_documents({"tenant_id": tid}) == 2


# ---------------- export safety ----------------

@pytest.mark.asyncio
async def test_exports_neutralise_formulas_everywhere_and_validate_dates(client, mock_db):
    tid, tok = await owner(client, mock_db)
    await mock_db.products.insert_one({
        "product_id": "pz", "tenant_id": tid, "sku": "=cmd|' /C calc'!A1", "name_en": "+HYPERLINK(\"http://x\")",
        "unit": "=1+1", "barcode": "@x", "unit_price_cents": 100, "purchase_price_cents": 50, "tax_rate_basis_points": 0,
        "stock_quantity": 1, "min_stock_alert": 1, "is_active": True, "created_at": __import__("datetime").datetime.utcnow()})
    r = await client.get(f"{API}/excel/products/export", headers=H(tok))
    assert r.status_code == 200 and r.headers["cache-control"] == "no-store"
    ws = openpyxl.load_workbook(io.BytesIO(r.content)).active
    for c in ws[2]:
        if isinstance(c.value, str):
            assert not c.value.lstrip().startswith(("=", "+", "-", "@")), c.value
    assert (await client.get(f"{API}/excel/invoices/export", headers=H(tok), params={"start_date": "garbage"})).status_code == 400
    assert (await client.get(f"{API}/excel/invoices/export", headers=H(tok), params={"start_date": "2024-01-01", "end_date": "2024-12-31"})).status_code == 200
    assert (await client.get(f"{API}/excel/products/export", headers=H(tok), params={"search": "(a+)+$"})).status_code == 200


def test_template_round_trips_and_is_sanitised():
    rows, errs = parse_and_validate_products_excel(generate_product_template())
    assert len(rows) == 2 and not errs
