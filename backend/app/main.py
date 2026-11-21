from contextlib import asynccontextmanager
import traceback
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from fastapi.middleware.cors import CORSMiddleware

from app.core.config import settings
from app.db.mongodb import connect_to_mongo, close_mongo_connection, get_database
from app.db.init_db import init_default_data
from app.api.v1.api import api_router


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Startup: Connect to MongoDB and seed default plans & super admin
    try:
        await connect_to_mongo()
        db = await get_database()
        await init_default_data(db)
    except Exception as e:
        # In testing without live MongoDB, lifespan catches gracefully
        pass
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

# Cross-Origin Resource Sharing
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.exception_handler(Exception)
async def unhandled_exception_handler(request: Request, exc: Exception):
    """Guarantees CORS headers even on internal exceptions to prevent browser fetch blocks."""
    tb = traceback.format_exc()
    print(f"ERROR on {request.method} {request.url.path}: {exc}\n{tb}")
    origin = request.headers.get("origin", "*")
    return JSONResponse(
        status_code=500,
        content={"detail": f"Internal server error: {str(exc)}"},
        headers={
            "Access-Control-Allow-Origin": origin,
            "Access-Control-Allow-Credentials": "true",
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
        "docs_url": f"{settings.API_V1_STR}/docs",
        "health_url": "/health",
        "version": "1.0.0",
    }


@app.get("/health", tags=["Health"])
async def health_check():
    """Platform health check."""
    return {
        "status": "healthy",
        "service": settings.PROJECT_NAME,
        "environment": settings.ENV,
    }
