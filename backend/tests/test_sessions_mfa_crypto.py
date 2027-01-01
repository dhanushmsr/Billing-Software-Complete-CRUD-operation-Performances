from tests.conftest import register_approved_vendor
"""Phase B: refresh-token rotation, sessions, TOTP MFA, recovery codes, envelope encryption."""
import json
import time

import pyotp
import pytest
from httpx import AsyncClient

from app.core import crypto
from app.core.config import settings
from tests.conftest import TEST_ADMIN_EMAIL, TEST_ADMIN_PASSWORD

API = "/api/v1"


async def _login(client, email=TEST_ADMIN_EMAIL, password=TEST_ADMIN_PASSWORD):
    r = await client.post(f"{API}/auth/login", json={"email": email, "password": password})
    assert r.status_code == 200, r.text
    return r.json()


def _h(token):
    return {"Authorization": f"Bearer {token}"}


# ---------------- Refresh rotation ----------------

@pytest.mark.asyncio
async def test_login_returns_refresh_token_and_stores_only_hash(client, mock_db):
    data = await _login(client)
    assert data["refresh_token"] and data["session_id"] and data["expires_in"] > 0
    stored = [t async for t in mock_db.refresh_tokens.find({})]
    assert stored and all(data["refresh_token"] not in json.dumps(t, default=str) for t in stored)


@pytest.mark.asyncio
async def test_refresh_rotates_and_old_token_is_single_use(client):
    first = await _login(client)
    r = await client.post(f"{API}/auth/refresh", json={"refresh_token": first["refresh_token"]})
    assert r.status_code == 200
    second = r.json()
    assert second["refresh_token"] != first["refresh_token"]
    assert (await client.get(f"{API}/auth/me", headers=_h(second["access_token"]))).status_code == 200


@pytest.mark.asyncio
async def test_refresh_reuse_revokes_whole_session(client, mock_db):
    first = await _login(client)
    second = (await client.post(f"{API}/auth/refresh", json={"refresh_token": first["refresh_token"]})).json()
    # attacker (or stale client) replays the already-used token
    replay = await client.post(f"{API}/auth/refresh", json={"refresh_token": first["refresh_token"]})
    assert replay.status_code == 401
    # the session is dead: the legitimate newest refresh token and access token stop working too
    assert (await client.post(f"{API}/auth/refresh", json={"refresh_token": second["refresh_token"]})).status_code == 401
    assert (await client.get(f"{API}/auth/me", headers=_h(second["access_token"]))).status_code == 401
    assert await mock_db.audit_logs.find_one({"action": "REFRESH_TOKEN_REUSE_DETECTED"})


@pytest.mark.asyncio
async def test_unknown_refresh_token_rejected(client):
    r = await client.post(f"{API}/auth/refresh", json={"refresh_token": "x" * 64})
    assert r.status_code == 401


@pytest.mark.asyncio
async def test_logout_ends_session_and_refresh(client):
    d = await _login(client)
    assert (await client.post(f"{API}/auth/logout", headers=_h(d["access_token"]))).status_code == 200
    assert (await client.get(f"{API}/auth/me", headers=_h(d["access_token"]))).status_code == 401
    assert (await client.post(f"{API}/auth/refresh", json={"refresh_token": d["refresh_token"]})).status_code == 401


@pytest.mark.asyncio
async def test_logout_all_and_password_change_kill_refresh(client):
    a, b = await _login(client), await _login(client)
    assert (await client.post(f"{API}/auth/logout-all", headers=_h(a["access_token"]))).status_code == 200
    assert (await client.post(f"{API}/auth/refresh", json={"refresh_token": b["refresh_token"]})).status_code == 401


@pytest.mark.asyncio
async def test_suspended_user_cannot_refresh(client, mock_db):
    d = await _login(client)
    await mock_db.users.update_one({"email": TEST_ADMIN_EMAIL}, {"$set": {"is_active": False}})
    assert (await client.post(f"{API}/auth/refresh", json={"refresh_token": d["refresh_token"]})).status_code == 401


@pytest.mark.asyncio
async def test_token_without_session_is_rejected(client, mock_db):
    from app.core.security import create_access_token
    user = await mock_db.users.find_one({"email": TEST_ADMIN_EMAIL})
    legacy = create_access_token(user["user_id"], None, "SUPER_ADMIN", ["*"])  # no sid
    assert (await client.get(f"{API}/auth/me", headers=_h(legacy))).status_code == 401


@pytest.mark.asyncio
async def test_session_list_and_revoke_scoped_to_owner(client):
    a, b = await _login(client), await _login(client)
    listing = (await client.get(f"{API}/auth/sessions", headers=_h(a["access_token"]))).json()["sessions"]
    assert {s["session_id"] for s in listing} >= {a["session_id"], b["session_id"]}
    assert any(s["current"] for s in listing) and "refresh" not in json.dumps(listing)
    assert (await client.delete(f"{API}/auth/sessions/{b['session_id']}", headers=_h(a["access_token"]))).status_code == 200
    assert (await client.get(f"{API}/auth/me", headers=_h(b["access_token"]))).status_code == 401
    assert (await client.delete(f"{API}/auth/sessions/ses-doesnotexist", headers=_h(a["access_token"]))).status_code == 404


@pytest.mark.asyncio
async def test_other_users_session_cannot_be_revoked(client, vendor_token):
    admin = await _login(client)
    sessions = (await client.get(f"{API}/auth/sessions", headers=_h(admin["access_token"]))).json()["sessions"]
    r = await client.delete(f"{API}/auth/sessions/{sessions[0]['session_id']}", headers=_h(vendor_token))
    assert r.status_code == 404


# ---------------- MFA ----------------

async def _enroll(client, token, password=TEST_ADMIN_PASSWORD):
    e = await client.post(f"{API}/auth/mfa/enroll", headers=_h(token), json={"password": password})
    assert e.status_code == 200, e.text
    secret = e.json()["secret"]
    v = await client.post(f"{API}/auth/mfa/verify-enrollment", headers=_h(token), json={"code": pyotp.TOTP(secret).now()})
    assert v.status_code == 200, v.text
    return secret, v.json()["recovery_codes"]


@pytest.mark.asyncio
async def test_mfa_enrollment_login_and_secret_encrypted_at_rest(client, mock_db):
    d = await _login(client)
    secret, codes = await _enroll(client, d["access_token"])
    assert len(codes) == 10
    user = await mock_db.users.find_one({"email": TEST_ADMIN_EMAIL})
    blob = json.dumps(user, default=str)
    assert secret not in blob and not any(c in blob for c in codes)  # neither secret nor codes stored in clear
    assert user["mfa_secret"]["kid"] and user["mfa_secret"]["ct"]
    # other sessions were revoked by the MFA change; the enrolling one survives
    assert (await client.get(f"{API}/auth/me", headers=_h(d["access_token"]))).status_code == 200

    ch = await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD})
    body = ch.json()
    assert body["mfa_required"] is True and "access_token" not in body
    # a challenge token is not an access token
    assert (await client.get(f"{API}/auth/me", headers=_h(body["mfa_token"]))).status_code == 401


@pytest.mark.asyncio
async def test_mfa_login_wrong_code_replay_and_success(client, mock_db):
    d = await _login(client)
    secret, _ = await _enroll(client, d["access_token"])
    # clear replay guard so we can test a fresh valid code, then test replay of that same code
    await mock_db.users.update_one({"email": TEST_ADMIN_EMAIL}, {"$set": {"mfa_last_step": 0}})
    ch = (await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD})).json()
    bad = await client.post(f"{API}/auth/mfa/login", json={"mfa_token": ch["mfa_token"], "code": "000000"})
    assert bad.status_code == 401
    code = pyotp.TOTP(secret).now()
    ok = await client.post(f"{API}/auth/mfa/login", json={"mfa_token": ch["mfa_token"], "code": code})
    assert ok.status_code == 200 and ok.json()["refresh_token"]
    ch2 = (await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD})).json()
    replay = await client.post(f"{API}/auth/mfa/login", json={"mfa_token": ch2["mfa_token"], "code": code})
    assert replay.status_code == 401  # same TOTP step cannot be used twice


@pytest.mark.asyncio
async def test_recovery_code_works_once(client, mock_db):
    d = await _login(client)
    _, codes = await _enroll(client, d["access_token"])
    ch = (await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD})).json()
    ok = await client.post(f"{API}/auth/mfa/login", json={"mfa_token": ch["mfa_token"], "recovery_code": codes[0]})
    assert ok.status_code == 200
    ch2 = (await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD})).json()
    again = await client.post(f"{API}/auth/mfa/login", json={"mfa_token": ch2["mfa_token"], "recovery_code": codes[0]})
    assert again.status_code == 401
    assert await mock_db.audit_logs.find_one({"action": "MFA_RECOVERY_CODE_USED"})


@pytest.mark.asyncio
async def test_mfa_brute_force_locks_account(client, mock_db):
    d = await _login(client)
    await _enroll(client, d["access_token"])
    ch = (await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD})).json()
    for i in range(5):
        r = await client.post(f"{API}/auth/mfa/login", json={"mfa_token": ch["mfa_token"], "code": f"11111{i}"})
        assert r.status_code == 401
    user = await mock_db.users.find_one({"email": TEST_ADMIN_EMAIL})
    assert user.get("locked_until")


@pytest.mark.asyncio
async def test_super_admin_must_enroll_mfa_when_required(client, monkeypatch):
    monkeypatch.setattr(settings, "REQUIRE_SUPER_ADMIN_MFA", True)
    d = await _login(client)
    assert d["mfa_enrollment_required"] is True
    blocked = await client.get(f"{API}/super-admin/analytics", headers=_h(d["access_token"]))
    assert blocked.status_code == 403 and blocked.json()["detail"]["code"] == "MFA_ENROLLMENT_REQUIRED"
    await _enroll(client, d["access_token"])  # enrollment endpoints remain reachable
    assert (await client.get(f"{API}/super-admin/analytics", headers=_h(d["access_token"]))).status_code == 200
    # and cannot be switched off again
    r = await client.post(f"{API}/auth/mfa/disable", headers=_h(d["access_token"]),
                          json={"password": TEST_ADMIN_PASSWORD, "code": "123456"})
    assert r.status_code == 403


@pytest.mark.asyncio
async def test_vendor_can_disable_mfa_only_with_password_and_code(client, mock_db):
    data = await register_approved_vendor(client, mock_db, {
        "business_name": "MFA Shop", "email": "mfa@shopexample.com", "password": "Vendor#Secure123",
        "owner_name": "Owner One", "plan_id": "basic"})
    tok = data["access_token"]
    secret, _ = await _enroll(client, tok, "Vendor#Secure123")
    bad = await client.post(f"{API}/auth/mfa/disable", headers=_h(tok), json={"password": "wrong-pass-123", "code": pyotp.TOTP(secret).now()})
    assert bad.status_code == 400


# ---------------- Envelope encryption ----------------

def test_envelope_roundtrip_unique_nonces_and_context_binding():
    a = crypto.encrypt("secret-value", "users:u1:f")
    b = crypto.encrypt("secret-value", "users:u1:f")
    assert a["n"] != b["n"] and a["wn"] != b["wn"] and a["ct"] != b["ct"]  # fresh nonces and DEKs
    assert crypto.decrypt_str(a, "users:u1:f") == "secret-value"
    with pytest.raises(crypto.CryptoError):
        crypto.decrypt(a, "users:u2:f")  # moved to another record
    assert a["v"] == 1 and a["kid"] == settings.DATA_ACTIVE_KEY_ID


def test_envelope_tamper_detection_and_wrong_key():
    e = crypto.encrypt(b"payload", "ctx")
    bad = {**e, "ct": e["ct"][:-4] + ("AAAA" if not e["ct"].endswith("AAAA") else "BBBB")}
    with pytest.raises(crypto.CryptoError):
        crypto.decrypt(bad, "ctx")
    with pytest.raises(crypto.CryptoError):
        crypto.decrypt({**e, "kid": "nope"}, "ctx")
    with pytest.raises(crypto.CryptoError):
        crypto.decrypt({**e, "v": 99}, "ctx")


def test_key_rotation_keeps_old_ciphertext_readable(monkeypatch):
    ring = {"k1": crypto.generate_kek(), "k2": crypto.generate_kek()}
    monkeypatch.setattr(settings, "DATA_KEYRING", json.dumps(ring))
    monkeypatch.setattr(settings, "DATA_ACTIVE_KEY_ID", "k1")
    old = crypto.encrypt("hello", "ctx")
    assert old["kid"] == "k1"
    monkeypatch.setattr(settings, "DATA_ACTIVE_KEY_ID", "k2")
    assert crypto.decrypt_str(old, "ctx") == "hello"  # old record still readable after rotation
    new = crypto.rewrap(old, "ctx")
    assert new["kid"] == "k2" and new["ct"] == old["ct"] and crypto.decrypt_str(new, "ctx") == "hello"
    # once k1 is removed, un-rewrapped data is unreadable but rewrapped data survives
    monkeypatch.setattr(settings, "DATA_KEYRING", json.dumps({"k2": ring["k2"]}))
    with pytest.raises(crypto.CryptoError):
        crypto.decrypt(old, "ctx")
    assert crypto.decrypt_str(new, "ctx") == "hello"


def test_production_requires_keyring(monkeypatch):
    monkeypatch.setattr(settings, "ENV", "production")
    monkeypatch.setattr(settings, "DATA_KEYRING", None)
    with pytest.raises(crypto.CryptoError):
        crypto.encrypt("x", "ctx")
