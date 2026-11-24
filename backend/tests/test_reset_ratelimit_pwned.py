"""Phase B: password reset, per-IP rate limiting, breached-password screening."""
import hashlib
import re
from datetime import datetime, timedelta, timezone

import httpx
import pytest

from app.core import rate_limit as rl
from app.core.config import settings
from app.services import mailer as mailer_mod
from app.services import pwned
from tests.conftest import TEST_ADMIN_EMAIL, TEST_ADMIN_PASSWORD

API = "/api/v1"
OWNER_EMAIL = "owner@resetshop.com"
OWNER_PW = "Vendor#Secure123"


class FakeMailer:
    def __init__(self):
        self.sent = []

    async def send(self, to, subject, body):
        self.sent.append((to, subject, body))
        return True

    def last_code(self):
        return re.search(r"\n\n([A-Za-z0-9_\-]{30,})\n\n", self.sent[-1][2]).group(1)


@pytest.fixture
def fake_mail():
    m = FakeMailer()
    old = mailer_mod.get_mailer()
    mailer_mod.set_mailer(m)
    yield m
    mailer_mod.set_mailer(old)


@pytest.fixture
async def owner(client):
    r = await client.post(f"{API}/auth/register-vendor", json={
        "business_name": "Reset Shop", "email": OWNER_EMAIL, "password": OWNER_PW,
        "owner_name": "Owner One", "plan_id": "basic"})
    assert r.status_code == 201, r.text
    return r.json()


# ---------------- Password reset ----------------

@pytest.mark.asyncio
async def test_reset_flow_end_to_end_and_notifications(client, owner, fake_mail, mock_db):
    r = await client.post(f"{API}/auth/forgot-password", json={"email": OWNER_EMAIL})
    assert r.status_code == 200
    code = fake_mail.last_code()
    stored = await mock_db.password_resets.find_one({})
    assert stored["token_hash"] == hashlib.sha256(code.encode()).hexdigest() and code not in str(stored)

    new_pw = "Fresh#Passw0rd-77"
    ok = await client.post(f"{API}/auth/reset-password", json={"token": code, "new_password": new_pw})
    assert ok.status_code == 200
    # old session and old password are dead; new password works
    assert (await client.get(f"{API}/auth/me", headers={"Authorization": f"Bearer {owner['access_token']}"})).status_code == 401
    assert (await client.post(f"{API}/auth/login", json={"email": OWNER_EMAIL, "password": OWNER_PW})).status_code == 401
    assert (await client.post(f"{API}/auth/login", json={"email": OWNER_EMAIL, "password": new_pw})).status_code == 200
    assert any(s[1] == "Your password was changed" for s in fake_mail.sent)  # change notification


@pytest.mark.asyncio
async def test_reset_code_is_single_use(client, owner, fake_mail):
    await client.post(f"{API}/auth/forgot-password", json={"email": OWNER_EMAIL})
    code = fake_mail.last_code()
    assert (await client.post(f"{API}/auth/reset-password", json={"token": code, "new_password": "Fresh#Passw0rd-77"})).status_code == 200
    again = await client.post(f"{API}/auth/reset-password", json={"token": code, "new_password": "Other#Passw0rd-88"})
    assert again.status_code == 400


@pytest.mark.asyncio
async def test_reset_code_expires_and_newer_code_supersedes_older(client, owner, fake_mail, mock_db):
    await client.post(f"{API}/auth/forgot-password", json={"email": OWNER_EMAIL})
    first = fake_mail.last_code()
    await client.post(f"{API}/auth/forgot-password", json={"email": OWNER_EMAIL})
    second = fake_mail.last_code()
    assert (await client.post(f"{API}/auth/reset-password", json={"token": first, "new_password": "Fresh#Passw0rd-77"})).status_code == 400
    await mock_db.password_resets.update_one({}, {"$set": {"expires_at": datetime.now(timezone.utc) - timedelta(seconds=1)}})
    assert (await client.post(f"{API}/auth/reset-password", json={"token": second, "new_password": "Fresh#Passw0rd-77"})).status_code == 400


@pytest.mark.asyncio
async def test_weak_new_password_does_not_burn_the_code(client, owner, fake_mail):
    await client.post(f"{API}/auth/forgot-password", json={"email": OWNER_EMAIL})
    code = fake_mail.last_code()
    assert (await client.post(f"{API}/auth/reset-password", json={"token": code, "new_password": "123456"})).status_code == 400
    assert (await client.post(f"{API}/auth/reset-password", json={"token": code, "new_password": "Fresh#Passw0rd-77"})).status_code == 200


@pytest.mark.asyncio
async def test_forgot_password_no_enumeration_and_super_admin_excluded(client, owner, fake_mail):
    known = await client.post(f"{API}/auth/forgot-password", json={"email": OWNER_EMAIL})
    unknown = await client.post(f"{API}/auth/forgot-password", json={"email": "nobody@nowhere.com"})
    admin = await client.post(f"{API}/auth/forgot-password", json={"email": TEST_ADMIN_EMAIL})
    assert known.status_code == unknown.status_code == admin.status_code == 200
    assert known.json() == unknown.json() == admin.json()
    assert [s[0] for s in fake_mail.sent] == [OWNER_EMAIL]  # only the real, non-admin account got mail


@pytest.mark.asyncio
async def test_reset_clears_lockout(client, owner, fake_mail, mock_db):
    for _ in range(5):
        await client.post(f"{API}/auth/login", json={"email": OWNER_EMAIL, "password": "wrong-password-1"})
    assert (await mock_db.users.find_one({"email": OWNER_EMAIL})).get("locked_until")
    await client.post(f"{API}/auth/forgot-password", json={"email": OWNER_EMAIL})
    await client.post(f"{API}/auth/reset-password", json={"token": fake_mail.last_code(), "new_password": "Fresh#Passw0rd-77"})
    assert (await client.post(f"{API}/auth/login", json={"email": OWNER_EMAIL, "password": "Fresh#Passw0rd-77"})).status_code == 200


@pytest.mark.asyncio
async def test_change_password_sends_notification(client, owner, fake_mail):
    h = {"Authorization": f"Bearer {owner['access_token']}"}
    r = await client.post(f"{API}/auth/change-password", headers=h,
                          json={"current_password": OWNER_PW, "new_password": "Fresh#Passw0rd-77"})
    assert r.status_code == 200 and fake_mail.sent[-1][1] == "Your password was changed"


# ---------------- Rate limiting ----------------

@pytest.fixture
def limits_on(monkeypatch):
    monkeypatch.setattr(settings, "RATE_LIMIT_ENABLED", True)
    rl.reset_rate_limits()
    yield
    rl.reset_rate_limits()


@pytest.mark.asyncio
async def test_login_rate_limited_per_ip(client, limits_on):
    codes = [(await client.post(f"{API}/auth/login", json={"email": "x@y.com", "password": "nope-nope-1"})).status_code
             for _ in range(22)]
    assert codes[:20] == [401] * 20 and codes[20:] == [429, 429]
    r = await client.post(f"{API}/auth/login", json={"email": "x@y.com", "password": "nope-nope-1"})
    assert r.status_code == 429 and int(r.headers["retry-after"]) >= 1


@pytest.mark.asyncio
async def test_forgot_password_rate_limited(client, limits_on):
    codes = [(await client.post(f"{API}/auth/forgot-password", json={"email": "a@b.com"})).status_code for _ in range(7)]
    assert codes == [200] * 5 + [429] * 2


@pytest.mark.asyncio
async def test_x_forwarded_for_cannot_be_spoofed_to_evade_limit(client, limits_on, monkeypatch):
    # No trusted proxy: the header is ignored, so rotating it does not reset the counter.
    monkeypatch.setattr(settings, "TRUSTED_PROXY_HOPS", 0)
    codes = [(await client.post(f"{API}/auth/forgot-password", json={"email": "a@b.com"},
                                headers={"X-Forwarded-For": f"10.0.0.{i}"})).status_code for i in range(6)]
    assert codes[-1] == 429
    # One trusted proxy: we use the right-most entry (appended by our proxy), not a client-supplied left one.
    rl.reset_rate_limits()
    monkeypatch.setattr(settings, "TRUSTED_PROXY_HOPS", 1)
    codes = [(await client.post(f"{API}/auth/forgot-password", json={"email": "a@b.com"},
                                headers={"X-Forwarded-For": f"6.6.6.{i}, 203.0.113.9"})).status_code for i in range(6)]
    assert codes[-1] == 429


@pytest.mark.asyncio
async def test_different_clients_have_separate_buckets(client, limits_on, monkeypatch):
    monkeypatch.setattr(settings, "TRUSTED_PROXY_HOPS", 1)
    for _ in range(5):
        await client.post(f"{API}/auth/forgot-password", json={"email": "a@b.com"}, headers={"X-Forwarded-For": "203.0.113.1"})
    blocked = await client.post(f"{API}/auth/forgot-password", json={"email": "a@b.com"}, headers={"X-Forwarded-For": "203.0.113.1"})
    other = await client.post(f"{API}/auth/forgot-password", json={"email": "a@b.com"}, headers={"X-Forwarded-For": "203.0.113.2"})
    assert blocked.status_code == 429 and other.status_code == 200


# ---------------- Breached-password screening ----------------

def _hibp_response(password: str, count: int = 5):
    sha = hashlib.sha1(password.encode()).hexdigest().upper()
    return sha[:5], f"0018A45C4D1DEF81644B54AB7F969B88D65:1\r\n{sha[5:]}:{count}\r\nFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF:0"


def _patch_httpx(monkeypatch, handler):
    real = httpx.AsyncClient
    monkeypatch.setattr(pwned.httpx, "AsyncClient", lambda **kw: real(transport=httpx.MockTransport(handler), **kw))


@pytest.mark.asyncio
async def test_breached_password_detected_with_k_anonymity(monkeypatch):
    monkeypatch.setattr(settings, "BREACHED_PASSWORD_CHECK", True)
    pw = "Summer#2024-Breached"
    prefix, body = _hibp_response(pw)
    seen = []

    def handler(request: httpx.Request):
        seen.append(str(request.url))
        return httpx.Response(200, text=body)

    _patch_httpx(monkeypatch, handler)
    assert await pwned.is_breached(pw) is True
    # only the 5-char prefix left the server: neither the password nor the full hash
    assert seen == [f"https://api.pwnedpasswords.com/range/{prefix}"]
    assert pw not in seen[0] and hashlib.sha1(pw.encode()).hexdigest().upper() not in seen[0]
    # zero-count padding rows and other suffixes are not matches
    assert await pwned.is_breached("Different#Pass-99") is False


@pytest.mark.asyncio
async def test_breach_check_fails_open_on_outage(monkeypatch):
    monkeypatch.setattr(settings, "BREACHED_PASSWORD_CHECK", True)

    def boom(request):
        raise httpx.ConnectError("down")

    _patch_httpx(monkeypatch, boom)
    assert await pwned.is_breached("Whatever#Pass-12345") is False


@pytest.mark.asyncio
async def test_breached_password_rejected_on_register_and_change(client, monkeypatch, owner):
    monkeypatch.setattr(settings, "BREACHED_PASSWORD_CHECK", True)
    bad = "Pwned#Passw0rd-55"
    _, body = _hibp_response(bad)
    _patch_httpx(monkeypatch, lambda req: httpx.Response(200, text=body))
    reg = await client.post(f"{API}/auth/register-vendor", json={
        "business_name": "Other Shop", "email": "other@resetshop.com", "password": bad, "owner_name": "Owner Two", "plan_id": "basic"})
    assert reg.status_code == 400 and "breach" in reg.json()["detail"]
    h = {"Authorization": f"Bearer {owner['access_token']}"}
    ch = await client.post(f"{API}/auth/change-password", headers=h, json={"current_password": OWNER_PW, "new_password": bad})
    assert ch.status_code == 400 and "breach" in ch.json()["detail"]
