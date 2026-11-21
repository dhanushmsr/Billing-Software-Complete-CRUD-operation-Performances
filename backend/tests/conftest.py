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
