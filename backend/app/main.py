from contextlib import asynccontextmanager
import os
from fastapi import FastAPI, Request, status
from fastapi.responses import JSONResponse
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

import asyncio
import logging
import uuid

from app.core.config import settings
from app.db.mongodb import (
    connect_to_mongo,
    close_mongo_connection,
    get_database,
    check_mongo_health,
)
from app.db.init_db import init_default_data
from app.api.v1.api import api_router


logger = logging.getLogger("app")


async def _backup_loop():
    """Hourly check; the job itself decides which businesses are due (and uses a lease across instances)."""
    from app.services.backup_service import run_scheduled
    while True:
        try:
            await asyncio.sleep(3600)
            await run_scheduled(await get_database())
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            logger.error("Scheduled backup run failed: %s", type(exc).__name__)


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Production refuses to start with missing/insecure configuration.
    settings.validate_production_config()
    try:
        await connect_to_mongo()
        db = await get_database()
        await init_default_data(db, seed_demo=(settings.SEED_DEMO_DATA and not settings.is_test))
    except Exception as e:
        if settings.is_production:
            logger.critical("Application startup failed: %s", type(e).__name__)
            raise
        logger.warning("Development startup notice: %s", type(e).__name__)
    task = None
    if settings.BACKUP_INTERVAL_HOURS > 0 and not settings.is_test:
        task = asyncio.create_task(_backup_loop())
    yield
    if task:
        task.cancel()
    # Shutdown: Close connections
    await close_mongo_connection()


app = FastAPI(
    title=settings.PROJECT_NAME,
    version="1.0.0",
    description="Multi-tenant cloud SaaS backend powering Universal Billing & Business Management Platform",
    openapi_url=None if settings.is_production else f"{settings.API_V1_STR}/openapi.json",
    docs_url=None if settings.is_production else f"{settings.API_V1_STR}/docs",
    redoc_url=None if settings.is_production else f"{settings.API_V1_STR}/redoc",
    lifespan=lifespan,
)

# Cross-Origin Resource Sharing: exact origins only (no wildcard, no *.vercel.app pattern).
allowed_origins = settings.parsed_allowed_origins

app.add_middleware(
    CORSMiddleware,
    allow_origins=allowed_origins,
    allow_credentials=True,
    allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type", "Idempotency-Key", "X-Request-ID"],
)


@app.middleware("http")
async def security_headers(request: Request, call_next):
    response = await call_next(request)
    response.headers.setdefault("X-Content-Type-Options", "nosniff")
    response.headers.setdefault("X-Frame-Options", "DENY")
    response.headers.setdefault("Referrer-Policy", "no-referrer")
    response.headers.setdefault("Cache-Control", "no-store")
    if settings.is_production:
        response.headers.setdefault("Strict-Transport-Security", "max-age=31536000; includeSubDomains")
    return response


@app.exception_handler(Exception)
async def unhandled_exception_handler(request: Request, exc: Exception):
    """Generic error to the client; details go to the server log with a correlation id."""
    correlation_id = uuid.uuid4().hex[:12]
    logger.error(
        "Unhandled error [%s] %s %s: %s", correlation_id, request.method, request.url.path,
        type(exc).__name__, exc_info=exc,
    )
    # CORS headers on error responses are added by CORSMiddleware, which wraps this handler.
    return JSONResponse(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
        content={"detail": "An internal server error occurred.", "correlation_id": correlation_id},
    )


app.include_router(api_router, prefix=settings.API_V1_STR)

_static_dir = os.path.join(os.path.dirname(__file__), "static")
if os.path.exists(_static_dir):
    app.mount("/static", StaticFiles(directory=_static_dir), name="static")


@app.get("/", tags=["Root"])
async def root():
    """Root platform status and documentation gateway."""
    return {
        "status": "online",
        "service": settings.PROJECT_NAME,
        "version": "1.0.0",
        "docs_url": None if settings.is_production else f"{settings.API_V1_STR}/docs",
        "health_url": "/health",
        "ready_url": "/ready",
    }


@app.get("/health", tags=["Health"])
async def health_check():
    """Liveness probe reporting process status."""
    return {
        "status": "healthy",
        "service": settings.PROJECT_NAME,
        "environment": settings.ENV,
    }


@app.get("/ready", tags=["Health"])
async def readiness_check():
    """
    Readiness probe confirming:
    1. Database connectivity
    2. Connection latency
    3. Production persistence integrity (no in-memory fallback in production)
    """
    db_health = await check_mongo_health()

    if not db_health["connected"]:
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content={
                "status": "not_ready",
                "database": "disconnected",
                "error": "database unavailable",
                "environment": settings.ENV,
            },
        )

    if settings.is_production and db_health["is_fallback"]:
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content={
                "status": "not_ready",
                "database": "in_memory_fallback_unauthorized_in_production",
                "environment": settings.ENV,
            },
        )

    return JSONResponse(
        status_code=status.HTTP_200_OK,
        content={
            "status": "ready",
            "database": "connected",
            "latency_ms": db_health["latency_ms"],
            "environment": settings.ENV,
        },
    )
