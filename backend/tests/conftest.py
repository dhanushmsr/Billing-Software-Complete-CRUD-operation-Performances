import pytest
import asyncio
from typing import AsyncGenerator
from mongomock_motor import AsyncMongoMockClient
from httpx import AsyncClient, ASGITransport

from app.main import app
from app.db.mongodb import get_database, create_indexes
from app.db.init_db import init_default_data
from app.core.config import settings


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
        json={"email": settings.SUPER_ADMIN_EMAIL, "password": settings.SUPER_ADMIN_PASSWORD},
    )
    return res.json()["access_token"]


@pytest.fixture
async def vendor_token(client: AsyncClient) -> str:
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
    res = await client.post(f"{settings.API_V1_STR}/auth/register-vendor", json=reg_payload)
    return res.json()["access_token"]

