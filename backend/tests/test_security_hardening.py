"""Security regression tests for the authentication, configuration and licensing hardening."""
import base64
import json

import pytest
from httpx import AsyncClient

from app.core.config import Settings, ConfigurationError
from app.core.security import (
    KNOWN_COMPROMISED_PASSWORDS,
    UNUSABLE_PASSWORD_HASH,
    hash_password,
    validate_password_strength,
    verify_password,
    password_needs_rehash,
    create_access_token,
    decode_access_token,
)
from app.db.init_db import BootstrapError, bootstrap_super_admin, quarantine_compromised_accounts
from app.services.license_service import LicenseService, generate_keypair
from tests.conftest import TEST_ADMIN_EMAIL, TEST_ADMIN_PASSWORD

API = "/api/v1"
BACKDOOR_PASSWORDS = ["123", "123456", "AdminDevSecure#2026", "DemoPassword#2026", "VendorDevSecure#2026"]
BACKDOOR_IDENTITIES = [
    "dhanush", "dhanush@universalbilling.io", "superadmin", "admin@universalbilling.io",
    "vendor", "vendor@universalbilling.io", "demo_vendor", "demo.vendor@universalbilling.io",
]


# ---------------- Authentication backdoors ----------------

@pytest.mark.asyncio
@pytest.mark.parametrize("identity", BACKDOOR_IDENTITIES)
@pytest.mark.parametrize("password", BACKDOOR_PASSWORDS)
async def test_former_backdoor_credentials_fail_and_create_nothing(client: AsyncClient, mock_db, identity, password):
    res = await client.post(f"{API}/auth/login", json={"email": identity, "password": password})
    assert res.status_code == 401
    assert res.json()["detail"] == "Incorrect email or password"
    # Login must never create accounts or tenants as a side effect.
    assert await mock_db.users.find_one({"email": identity}) is None
    assert await mock_db.users.find_one({"username": identity}) is None
    assert await mock_db.tenants.find_one({"tenant_id": "tnt-promax-demo"}) is None


@pytest.mark.asyncio
async def test_startup_does_not_seed_any_admin(mock_db):
    admins = [u async for u in mock_db.users.find({"role": "SUPER_ADMIN"})]
    assert len(admins) == 1 and admins[0]["email"] == TEST_ADMIN_EMAIL  # only the explicit bootstrap
    for ident in BACKDOOR_IDENTITIES:
        assert await mock_db.users.find_one({"$or": [{"email": ident}, {"username": ident}]}) is None


@pytest.mark.asyncio
async def test_known_weak_hash_is_not_reset_to_weak_password(client: AsyncClient, mock_db):
    """The old code overwrote the stored hash with the backdoor password on login."""
    await mock_db.users.insert_one({
        "user_id": "usr-x", "tenant_id": None, "email": "dhanush@universalbilling.io", "username": "dhanush",
        "full_name": "x", "hashed_password": hash_password("SomethingElse#9xyz"), "role": "SUPER_ADMIN",
        "permissions": ["*"], "is_active": True,
    })
    res = await client.post(f"{API}/auth/login", json={"email": "dhanush", "password": "123"})
    assert res.status_code == 401
    stored = (await mock_db.users.find_one({"user_id": "usr-x"}))["hashed_password"]
    assert verify_password("SomethingElse#9xyz", stored)
    assert not verify_password("123", stored)


@pytest.mark.asyncio
async def test_quarantine_locks_legacy_accounts_with_compromised_password(mock_db):
    await mock_db.users.insert_one({
        "user_id": "usr-superadmin-dhanush", "tenant_id": None, "email": "dhanush@universalbilling.io",
        "username": "dhanush", "full_name": "legacy", "hashed_password": hash_password("123"),
        "role": "SUPER_ADMIN", "permissions": ["*"], "is_active": True,
    })
    assert await quarantine_compromised_accounts(mock_db) == 1
    u = await mock_db.users.find_one({"user_id": "usr-superadmin-dhanush"})
    assert u["hashed_password"] == UNUSABLE_PASSWORD_HASH and u["must_change_password"] is True
    assert not verify_password("123", u["hashed_password"])
    assert await quarantine_compromised_accounts(mock_db) == 0  # idempotent


# ---------------- Bootstrap ----------------

@pytest.mark.asyncio
async def test_bootstrap_refuses_second_admin_even_when_first_disabled(mock_db):
    with pytest.raises(BootstrapError):
        await bootstrap_super_admin(mock_db, "second@example.test", "Another#Strong9pass")
    await mock_db.users.update_one({"email": TEST_ADMIN_EMAIL}, {"$set": {"is_active": False}})
    with pytest.raises(BootstrapError):
        await bootstrap_super_admin(mock_db, "third@example.test", "Another#Strong9pass")


@pytest.mark.asyncio
async def test_bootstrap_rejects_weak_password_and_forces_change():
    from mongomock_motor import AsyncMongoMockClient
    db = AsyncMongoMockClient()["fresh"]
    for pw in ["123", "123456", "AdminDevSecure#2026", "short1!"]:
        with pytest.raises(BootstrapError):
            await bootstrap_super_admin(db, "a@example.test", pw)
    uid = await bootstrap_super_admin(db, "a@example.test", "Valid#Passw0rd-long")
    user = await db.users.find_one({"user_id": uid})
    assert user["must_change_password"] is True and user["hashed_password"].startswith("$argon2id$")


@pytest.mark.asyncio
async def test_forced_password_change_blocks_api_until_changed(client: AsyncClient, mock_db):
    await mock_db.users.update_one({"email": TEST_ADMIN_EMAIL}, {"$set": {"must_change_password": True}})
    login = await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD})
    assert login.status_code == 200 and login.json()["must_change_password"] is True
    h = {"Authorization": f"Bearer {login.json()['access_token']}"}
    blocked = await client.get(f"{API}/auth/me", headers=h)
    assert blocked.status_code == 403 and blocked.json()["detail"]["code"] == "PASSWORD_CHANGE_REQUIRED"
    weak = await client.post(f"{API}/auth/change-password", headers=h,
                             json={"current_password": TEST_ADMIN_PASSWORD, "new_password": "123456"})
    assert weak.status_code == 400
    ok = await client.post(f"{API}/auth/change-password", headers=h,
                           json={"current_password": TEST_ADMIN_PASSWORD, "new_password": "Brand#New-Passw0rd"})
    assert ok.status_code == 200
    # the old token is void after a password change; the new password works
    assert (await client.get(f"{API}/auth/me", headers=h)).status_code == 401
    relogin = await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": "Brand#New-Passw0rd"})
    assert relogin.status_code == 200 and relogin.json()["must_change_password"] is False


@pytest.mark.asyncio
async def test_lockout_after_repeated_failures(client: AsyncClient):
    for _ in range(5):
        r = await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": "wrong-password"})
        assert r.status_code == 401
    r = await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD})
    assert r.status_code == 401 and r.json()["detail"] == "Incorrect email or password"


@pytest.mark.asyncio
async def test_unknown_and_wrong_password_responses_identical(client: AsyncClient):
    a = await client.post(f"{API}/auth/login", json={"email": "nobody@example.test", "password": "whatever-123"})
    b = await client.post(f"{API}/auth/login", json={"email": TEST_ADMIN_EMAIL, "password": "whatever-123"})
    assert a.status_code == b.status_code == 401 and a.json() == b.json()


# ---------------- Password hashing ----------------

def test_argon2id_hash_and_legacy_bcrypt_upgrade():
    import bcrypt
    h = hash_password("Correct#Horse9battery")
    assert h.startswith("$argon2id$") and hash_password("Correct#Horse9battery") != h  # unique salt
    assert verify_password("Correct#Horse9battery", h) and not verify_password("nope", h)
    assert not password_needs_rehash(h)
    legacy = bcrypt.hashpw(b"Legacy#Passw0rd1", bcrypt.gensalt(4)).decode()
    assert verify_password("Legacy#Passw0rd1", legacy) and password_needs_rehash(legacy)


def test_password_policy_rejects_compromised_values():
    for pw in KNOWN_COMPROMISED_PASSWORDS:
        assert validate_password_strength(pw)
    assert not validate_password_strength("Tr0ub4dor&Horse-9")


# ---------------- JWT validation ----------------

def test_jwt_rejects_wrong_audience_type_and_alg_none():
    import jwt as pyjwt
    from app.core.config import settings
    good = create_access_token("u1", None, "CASHIER", [])
    assert decode_access_token(good)["sub"] == "u1"
    base = {"sub": "u1", "jti": "j", "iss": settings.JWT_ISSUER, "exp": 9999999999, "iat": 1}
    bad_aud = pyjwt.encode({**base, "aud": "other", "typ": "access"}, settings.effective_secret_key, algorithm="HS256")
    with pytest.raises(Exception):
        decode_access_token(bad_aud)
    wrong_type = pyjwt.encode({**base, "aud": settings.JWT_AUDIENCE, "typ": "refresh"},
                              settings.effective_secret_key, algorithm="HS256")
    with pytest.raises(Exception):
        decode_access_token(wrong_type)
    header = base64.urlsafe_b64encode(b'{"alg":"none","typ":"JWT"}').rstrip(b"=").decode()
    body = base64.urlsafe_b64encode(json.dumps({"sub": "u1"}).encode()).rstrip(b"=").decode()
    with pytest.raises(Exception):
        decode_access_token(f"{header}.{body}.")


@pytest.mark.asyncio
async def test_tampered_token_rejected(client: AsyncClient, super_admin_token):
    t = super_admin_token
    tampered = t[:-3] + ("AAA" if not t.endswith("AAA") else "BBB")
    r = await client.get(f"{API}/auth/me", headers={"Authorization": f"Bearer {tampered}"})
    assert r.status_code == 401


@pytest.mark.asyncio
async def test_logout_all_invalidates_existing_tokens(client: AsyncClient, super_admin_token):
    h = {"Authorization": f"Bearer {super_admin_token}"}
    assert (await client.get(f"{API}/auth/me", headers=h)).status_code == 200
    assert (await client.post(f"{API}/auth/logout-all", headers=h)).status_code == 200
    assert (await client.get(f"{API}/auth/me", headers=h)).status_code == 401


# ---------------- Production configuration ----------------

def _prod(**kw):
    base = dict(ENV="production", SECRET_KEY="k" * 48, MONGODB_URL="mongodb+srv://x",
                ALLOWED_ORIGINS="https://app.example.com", LICENSE_SIGNING_PRIVATE_KEY="abc", DATA_KEYRING='{"kek-1":"x"}', DATA_BLIND_INDEX_KEY="y",
                REQUIRE_SUPER_ADMIN_MFA=True, RAZORPAY_MOCK_ORDERS=False, _env_file=None)
    base.update(kw)
    return Settings(**base)


def test_production_refuses_missing_or_default_secrets():
    _prod().validate_production_config()  # valid baseline
    for override in [
        {"SECRET_KEY": None},
        {"SECRET_KEY": "dev_secret_key_universal_billing_platform_minimum_32_bytes"},
        {"SECRET_KEY": "short"},
        {"MONGODB_URL": None},
        {"ALLOWED_ORIGINS": None},
        {"ALLOWED_ORIGINS": "*"},
        {"ALLOWED_ORIGINS": "http://insecure.example.com"},
        {"ALLOWED_ORIGINS": "https://*.vercel.app"},
        {"LICENSE_SIGNING_PRIVATE_KEY": None},
        {"ACCESS_TOKEN_EXPIRE_MINUTES": 1440},
        {"DATA_KEYRING": None},
        {"DATA_BLIND_INDEX_KEY": None},
        {"REQUIRE_SUPER_ADMIN_MFA": False},
    ]:
        with pytest.raises(ConfigurationError):
            _prod(**override).validate_production_config()


def test_no_hardcoded_default_secrets_in_settings(monkeypatch):
    s = Settings(_env_file=None)
    assert s.SECRET_KEY is None and s.LICENSE_SIGNING_PRIVATE_KEY is None
    assert not hasattr(s, "RAZORPAY_KEY_SECRET") and not hasattr(s, "RAZORPAY_WEBHOOK_SECRET")  # platform holds no gateway keys
    assert s.ACCESS_TOKEN_EXPIRE_MINUTES <= 60


@pytest.mark.asyncio
async def test_cors_not_open_to_arbitrary_vercel_origins(client: AsyncClient):
    r = await client.get("/", headers={"Origin": "https://attacker.vercel.app"})
    assert "access-control-allow-origin" not in r.headers


@pytest.mark.asyncio
async def test_unhandled_error_is_generic():
    from httpx import ASGITransport
    from app.main import app

    @app.get("/__boom")
    async def boom():
        raise RuntimeError("secret internal detail mongodb://user:pw@host")

    async with AsyncClient(transport=ASGITransport(app=app, raise_app_exceptions=False), base_url="http://test") as c:
        r = await c.get("/__boom")
    assert r.status_code == 500 and "secret" not in r.text and "mongodb" not in r.text


# ---------------- Ed25519 licensing ----------------

def test_license_sign_verify_and_forgery_rejection():
    kp, other = generate_keypair(), generate_keypair()
    svc = LicenseService(kp["private_key"], "k1")
    issued = svc.issue_license("MCH-AAAA-BBBB-CCCC", owner_ref="Acme")
    trusted = {"k1": kp["public_key"]}
    payload = LicenseService.verify_token(issued["token"], trusted)
    assert payload and payload["mch"] == "AAAABBBBCCCC" and payload["exp"] is None
    assert LicenseService.verify_token(issued["token"], {"k1": other["public_key"]}) is None  # wrong key
    assert LicenseService.verify_token(issued["token"], {"k2": kp["public_key"]}) is None  # unknown key id
    prefix, body, sig = issued["token"].split(".")
    data = json.loads(base64.urlsafe_b64decode(body + "=="))
    data["mch"] = "000000000000"
    forged = base64.urlsafe_b64encode(
        json.dumps(data, sort_keys=True, separators=(",", ":")).encode()).rstrip(b"=").decode()
    assert LicenseService.verify_token(f"{prefix}.{forged}.{sig}", trusted) is None  # modified payload
    assert LicenseService.verify_token("SBILL-AAAA-BBBB-CCCC-DDDD", trusted) is None  # retired HMAC format


@pytest.mark.asyncio
async def test_license_endpoint_fails_closed_without_key_and_issues_with_one(client, super_admin_token, monkeypatch):
    from app.core.config import settings
    h = {"Authorization": f"Bearer {super_admin_token}"}
    body = {"client_name": "Acme", "machine_fingerprint": "MCH-AAAA-BBBB-CCCC", "license_type": "STANDALONE_LIFETIME"}
    monkeypatch.setattr(settings, "LICENSE_SIGNING_PRIVATE_KEY", None)
    assert (await client.post(f"{API}/super-admin/licenses/generate", headers=h, json=body)).status_code == 503
    kp = generate_keypair()
    monkeypatch.setattr(settings, "LICENSE_SIGNING_PRIVATE_KEY", kp["private_key"])
    r = await client.post(f"{API}/super-admin/licenses/generate", headers=h, json=body)
    assert r.status_code == 201
    assert LicenseService.verify_token(r.json()["license_key"], {settings.LICENSE_SIGNING_KEY_ID: kp["public_key"]})


@pytest.mark.asyncio
async def test_register_vendor_forces_basic_plan_regardless_of_request(client, mock_db):
    r = await client.post(f"{API}/auth/register-vendor", json={
        "business_name": "Self Upgrade Attempt",
        "email": "escalate@example.com",
        "password": "StrongPassword#2026!",
        "owner_name": "Test Owner",
        "plan_id": "pro_max",
    })
    assert r.status_code == 201
    tenant_id = r.json()["tenant_id"]
    tenant = await mock_db.tenants.find_one({"tenant_id": tenant_id})
    sub = await mock_db.subscriptions.find_one({"tenant_id": tenant_id})
    assert tenant["plan_id"] == "basic"
    assert sub["plan_id"] == "basic"
    assert tenant["status"] == "PENDING_APPROVAL"
    assert sub["status"] == "PENDING_APPROVAL"
    assert "access_token" not in r.json()
