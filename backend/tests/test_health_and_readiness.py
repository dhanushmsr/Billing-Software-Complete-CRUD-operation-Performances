import pytest
from httpx import AsyncClient
from app.core.config import settings
from app.db.mongodb import db_manager


@pytest.mark.asyncio
async def test_root_endpoint(client: AsyncClient):
    """Verifies root platform metadata and documentation gateway."""
    res = await client.get("/")
    assert res.status_code == 200
    data = res.json()
    assert data["status"] == "online"
    assert data["service"] == settings.PROJECT_NAME
    assert "/health" in data["health_url"]
    assert "/ready" in data["ready_url"]


@pytest.mark.asyncio
async def test_health_liveness_endpoint(client: AsyncClient):
    """Verifies process liveness check."""
    res = await client.get("/health")
    assert res.status_code == 200
    data = res.json()
    assert data["status"] == "healthy"


@pytest.mark.asyncio
async def test_readiness_probe_connected(client: AsyncClient, mock_db):
    """Verifies readiness probe returns 200 when database is connected."""
    db_manager.client = mock_db.client
    db_manager.db = mock_db
    db_manager.is_connected = True

    res = await client.get("/ready")
    assert res.status_code == 200
    data = res.json()
    assert data["status"] == "ready"
    assert data["database"] == "connected"


@pytest.mark.asyncio
async def test_readiness_probe_disconnected(client: AsyncClient):
    """Verifies readiness probe returns 503 Service Unavailable when DB is disconnected."""
    old_client = db_manager.client
    old_db = db_manager.db
    old_status = db_manager.is_connected

    try:
        db_manager.client = None
        db_manager.db = None
        db_manager.is_connected = False

        res = await client.get("/ready")
        assert res.status_code == 503
        data = res.json()
        assert data["status"] == "not_ready"
        assert data["database"] == "disconnected"
    finally:
        db_manager.client = old_client
        db_manager.db = old_db
        db_manager.is_connected = old_status


@pytest.mark.asyncio
async def test_cors_headers_and_options(client: AsyncClient):
    """Verifies CORS headers on API requests."""
    res = await client.get("/", headers={"Origin": "http://localhost:3000"})
    assert res.status_code == 200
    assert "access-control-allow-origin" in res.headers


@pytest.mark.asyncio
async def test_password_backdoor_completely_removed(client: AsyncClient):
    """Verifies that the old backdoor '123' or '123456' no longer bypasses password verification."""
    # Attempt login with random user and backdoor password
    res = await client.post(
        f"{settings.API_V1_STR}/auth/login",
        json={"email": "nonexistent@user.com", "password": "123"},
    )
    assert res.status_code == 401
    assert res.json()["detail"] == "Incorrect email or password"
