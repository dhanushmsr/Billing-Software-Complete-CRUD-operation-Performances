import os

# Tests must never inherit a local .env (which may say ENV=production).
os.environ["ENV"] = "test"
os.environ["RAZORPAY_MOCK_ORDERS"] = "true"
os.environ["RATE_LIMIT_ENABLED"] = "false"  # dedicated tests turn it on
os.environ["BREACHED_PASSWORD_CHECK"] = "false"  # no network in tests; mocked where tested
os.environ["REQUIRE_SUPER_ADMIN_MFA"] = "false"  # MFA behaviour is covered by dedicated tests that enable it
os.environ["MONGODB_URL"] = "mongodb://localhost:27017"
import pytest
import asyncio
from typing import AsyncGenerator
from mongomock_motor import AsyncMongoMockClient
from httpx import AsyncClient, ASGITransport

from app.main import app
from app.db.mongodb import get_database, create_indexes
from app.db.init_db import init_default_data
from app.core.config import settings
from app.db.init_db import bootstrap_super_admin

TEST_ADMIN_EMAIL = "test-admin@example.test"
TEST_ADMIN_PASSWORD = "Tr0ub4dor&Horse-9"


@pytest.fixture(scope="session")
def event_loop():
    """Create an instance of the default event loop for each test case."""
    loop = asyncio.get_event_loop_policy().new_event_loop()
    yield loop
    loop.close()


@pytest.fixture
async def mock_db():
    """Provides an isolated in-memory MongoMock database for testing."""
    client = AsyncMongoMockClient()
    db = client["test_universal_billing"]
    await create_indexes(db)
    await init_default_data(db)
    # Explicit bootstrap, then clear the forced-change flag so fixtures can use the account.
    await bootstrap_super_admin(db, TEST_ADMIN_EMAIL, TEST_ADMIN_PASSWORD)
    await db.users.update_one({"email": TEST_ADMIN_EMAIL}, {"$set": {"must_change_password": False}})
    yield db
    client.close()


@pytest.fixture
async def client(mock_db) -> AsyncGenerator[AsyncClient, None]:
    """Provides an AsyncClient bound to the FastAPI application with mock DB dependency override."""
    app.dependency_overrides[get_database] = lambda: mock_db

    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        yield ac

    app.dependency_overrides.clear()


@pytest.fixture
async def super_admin_token(client: AsyncClient) -> str:
    res = await client.post(
        f"{settings.API_V1_STR}/auth/login",
        json={"email": TEST_ADMIN_EMAIL, "password": TEST_ADMIN_PASSWORD},
    )
    return res.json()["access_token"]


async def register_approved_vendor(client: AsyncClient, mock_db, reg_payload: dict, plan: str | None = None) -> dict:
    """Test helper: registers a vendor, approves it in mock_db (simulating Super Admin approval), and logs in."""
    reg_res = await client.post(f"{settings.API_V1_STR}/auth/register-vendor", json=reg_payload)
    assert reg_res.status_code == 201, reg_res.text
    tid = reg_res.json()["tenant_id"]
    upd = {"status": "ACTIVE"}
    sub_upd = {"status": "ACTIVE"}
    if plan is not None:
        upd["plan_id"] = plan
        sub_upd["plan_id"] = plan
    await mock_db.tenants.update_one({"tenant_id": tid}, {"$set": upd})
    await mock_db.subscriptions.update_one({"tenant_id": tid}, {"$set": sub_upd})
    login_res = await client.post(
        f"{settings.API_V1_STR}/auth/login",
        json={"email": reg_payload["email"], "password": reg_payload["password"]},
    )
    assert login_res.status_code == 200, login_res.text
    return login_res.json()


@pytest.fixture
async def vendor_token(client: AsyncClient, mock_db) -> str:
    reg_payload = {
        "business_name": "Test Global Enterprises",
        "legal_name": "Test Global Ltd",
        "email": "vendor@testglobal.com",
        "password": "VendorSecure123!",
        "owner_name": "John Vendor",
        "phone": "+91 91234 56789",
        "tax_id": "33AABCT1234R1ZZ",
        "industry_type": "retail",
        "plan_id": "pro",
    }
    data = await register_approved_vendor(client, mock_db, reg_payload, plan="pro")
    return data["access_token"]

