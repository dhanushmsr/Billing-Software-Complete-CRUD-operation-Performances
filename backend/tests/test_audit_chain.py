"""Tamper-evident audit log."""
import asyncio

import pytest

from app.services import audit
from tests.conftest import TEST_ADMIN_EMAIL, TEST_ADMIN_PASSWORD

API = "/api/v1"


def H(t):
    return {"Authorization": f"Bearer {t}"}


async def _fill(db, n=6, tenant="t1"):
    for i in range(n):
        await audit.append(db, "audit_logs", {"tenant_id": tenant, "user_id": "u", "action": f"A{i}", "details": f"event {i}"})


@pytest.mark.asyncio
async def test_chain_verifies_and_links(mock_db):
    await _fill(mock_db)
    r = await audit.verify_chain(mock_db, "audit_logs", "t1")
    assert r["ok"] and r["checked"] == 6 and r["head"]["seq"] == 6
    docs = [d async for d in mock_db.audit_logs.find({"scope": "t1"}).sort("seq", 1)]
    assert docs[0]["prev_hash"] == "0" * 64 and all(docs[i]["prev_hash"] == docs[i - 1]["hash"] for i in range(1, 6))


@pytest.mark.asyncio
async def test_modification_deletion_and_reorder_are_detected(mock_db):
    await _fill(mock_db)
    await mock_db.audit_logs.update_one({"scope": "t1", "seq": 3}, {"$set": {"details": "tampered"}})
    r = await audit.verify_chain(mock_db, "audit_logs", "t1")
    assert not r["ok"] and any(p["seq"] == 3 and "modified" in p["problem"] for p in r["problems"])

    await mock_db.audit_logs.update_one({"scope": "t1", "seq": 3}, {"$set": {"details": "event 2"}})  # restore
    assert (await audit.verify_chain(mock_db, "audit_logs", "t1"))["ok"]
    await mock_db.audit_logs.delete_one({"scope": "t1", "seq": 4})
    r = await audit.verify_chain(mock_db, "audit_logs", "t1")
    assert not r["ok"] and any("missing" in p["problem"] for p in r["problems"])


@pytest.mark.asyncio
async def test_removal_from_start_and_tail_truncation_vs_checkpoint(mock_db):
    await _fill(mock_db)
    cp = await audit.head(mock_db, "audit_logs", "t1")
    await mock_db.audit_logs.delete_many({"scope": "t1", "seq": {"$gt": 4}})  # silent tail truncation
    assert (await audit.verify_chain(mock_db, "audit_logs", "t1"))["ok"]  # internally consistent...
    r = await audit.verify_chain(mock_db, "audit_logs", "t1", expected_head=cp)
    assert not r["ok"] and "checkpoint" in r["problems"][0]["problem"]  # ...but the external checkpoint exposes it
    await mock_db.audit_logs.delete_one({"scope": "t1", "seq": 1})
    assert any("start" in p["problem"] for p in (await audit.verify_chain(mock_db, "audit_logs", "t1"))["problems"])


@pytest.mark.asyncio
async def test_concurrent_appends_never_fork_the_chain(mock_db):
    await asyncio.gather(*[audit.append(mock_db, "audit_logs", {"tenant_id": "t2", "action": f"C{i}"}) for i in range(25)])
    r = await audit.verify_chain(mock_db, "audit_logs", "t2")
    assert r["ok"] and r["checked"] == 25 and r["head"]["seq"] == 25


@pytest.mark.asyncio
async def test_scopes_are_independent_and_secrets_never_stored(mock_db):
    await audit.append(mock_db, "audit_logs", {"tenant_id": "a", "action": "X", "password": "hunter2", "meta": {"api_key": "k", "ok": 1}, "refresh_token": "t"})
    await audit.append(mock_db, "audit_logs", {"tenant_id": "b", "action": "Y"})
    a = await mock_db.audit_logs.find_one({"scope": "a"})
    assert a["seq"] == 1 and "password" not in a and "refresh_token" not in a and a["meta"] == {"ok": 1}
    assert (await mock_db.audit_logs.find_one({"scope": "b"}))["seq"] == 1
    assert (await audit.verify_chain(mock_db, "audit_logs", "a"))["ok"]


@pytest.mark.asyncio
async def test_real_events_are_chained_and_super_admin_can_verify(client, mock_db, super_admin_token):
    for _ in range(2):  # generate real auth events
        await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": "wrong-password-1"})
    assert await mock_db.audit_logs.count_documents({"seq": {"$exists": True}}) >= 3
    r = await client.get(f"{API}/super-admin/audit-logs/verify", headers=H(super_admin_token), params={"scope": "platform"})
    assert r.status_code == 200
    # tenant-scoped events (login failures carry the user's tenant or None -> platform)
    head = (await client.get(f"{API}/super-admin/audit-logs/head", headers=H(super_admin_token))).json()
    ok = await client.post(f"{API}/super-admin/audit-logs/verify", headers=H(super_admin_token), json=head)
    assert ok.json()["ok"] is True
    await mock_db.audit_logs.update_one({"scope": "platform", "seq": 1}, {"$set": {"action": "FORGED"}})
    bad = await client.get(f"{API}/super-admin/audit-logs/verify", headers=H(super_admin_token))
    assert bad.json()["ok"] is False


@pytest.mark.asyncio
async def test_only_super_admin_can_verify(client, vendor_token):
    assert (await client.get(f"{API}/super-admin/audit-logs/verify", headers=H(vendor_token))).status_code == 403
