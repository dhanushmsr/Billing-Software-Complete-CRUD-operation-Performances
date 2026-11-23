from contextlib import asynccontextmanager
import traceback
from fastapi import FastAPI, Request, status
from fastapi.responses import JSONResponse
from fastapi.middleware.cors import CORSMiddleware

from app.core.config import settings
from app.db.mongodb import (
    connect_to_mongo,
    close_mongo_connection,
    get_database,
    check_mongo_health,
)
from app.db.init_db import init_default_data
from app.api.v1.api import api_router


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Startup: Connect to MongoDB and seed default plans & super admin
    try:
        await connect_to_mongo()
        db = await get_database()
        await init_default_data(db, seed_demo=(not settings.is_production and settings.ENV != "test"))
    except Exception as e:
        if settings.is_production:
            print(f"CRITICAL: Application startup failed: {type(e).__name__}: {str(e)}")
            raise e
        else:
            print(f"Development startup notice: {e}")
    yield
    # Shutdown: Close connections
    await close_mongo_connection()


app = FastAPI(
    title=settings.PROJECT_NAME,
    version="1.0.0",
    description="Multi-tenant cloud SaaS backend powering Universal Billing & Business Management Platform",
    openapi_url=f"{settings.API_V1_STR}/openapi.json",
    docs_url=f"{settings.API_V1_STR}/docs",
    redoc_url=f"{settings.API_V1_STR}/redoc",
    lifespan=lifespan,
)

# Cross-Origin Resource Sharing (CORS)
allowed_origins = settings.parsed_allowed_origins
allow_credentials = False if "*" in allowed_origins else True

app.add_middleware(
    CORSMiddleware,
    allow_origins=allowed_origins,
    allow_origin_regex=r"^https:\/\/.*\.vercel\.app$",
    allow_credentials=allow_credentials,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.exception_handler(Exception)
async def unhandled_exception_handler(request: Request, exc: Exception):
    """Guarantees CORS headers even on internal exceptions without leaking stack details to users in production."""
    tb = traceback.format_exc()
    print(f"ERROR on {request.method} {request.url.path}: {exc}\n{tb}")

    client_message = "An internal server error occurred." if settings.is_production else f"Internal server error: {str(exc)}"

    origin = request.headers.get("origin", "")
    is_vercel = origin.startswith("https://") and origin.endswith(".vercel.app")
    response_origin = origin if (origin in allowed_origins or "*" in allowed_origins or is_vercel) else (allowed_origins[0] if allowed_origins else "*")

    return JSONResponse(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
        content={"detail": client_message},
        headers={
            "Access-Control-Allow-Origin": response_origin,
            "Access-Control-Allow-Credentials": "true" if response_origin != "*" and allow_credentials else "false",
            "Access-Control-Allow-Methods": "*",
            "Access-Control-Allow-Headers": "*",
        },
    )


app.include_router(api_router, prefix=settings.API_V1_STR)


@app.get("/", tags=["Root"])
async def root():
    """Root platform status and documentation gateway."""
    return {
        "status": "online",
        "service": settings.PROJECT_NAME,
        "environment": settings.ENV,
        "version": "1.0.0",
        "docs_url": f"{settings.API_V1_STR}/docs",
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
                "error": db_health.get("error"),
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
