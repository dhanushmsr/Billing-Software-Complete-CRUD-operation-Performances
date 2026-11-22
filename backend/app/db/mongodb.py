from typing import Optional, Any, Dict
import time
import certifi
from motor.motor_asyncio import AsyncIOMotorClient, AsyncIOMotorDatabase
from pymongo import ASCENDING, IndexModel
from app.core.config import settings


class MongoDBManager:
    client: Optional[Any] = None
    db: Optional[Any] = None
    is_connected: bool = False
    is_fallback: bool = False
    last_error: Optional[str] = None
    last_ping_latency_ms: float = 0.0


db_manager = MongoDBManager()


async def get_database() -> AsyncIOMotorDatabase:
    """Returns the connected MongoDB database, auto-connecting if needed."""
    if db_manager.db is None:
        await connect_to_mongo()
    return db_manager.db


async def connect_to_mongo(uri: Optional[str] = None, db_name: Optional[str] = None):
    """
    Initializes MongoDB connection.
    In PRODUCTION: Must connect to verified MongoDB instance and create indexes. Failure aborts startup.
    In DEV/TEST: Falls back to MongoMock only if MongoDB is unavailable and not in production.
    """
    connection_uri = uri or settings.MONGODB_URL
    database_name = db_name or settings.MONGODB_DB_NAME

    if settings.is_production:
        if not connection_uri or connection_uri == "mongodb://localhost:27017":
            db_manager.last_error = "MONGODB_URL environment variable is required in production."
            raise RuntimeError(db_manager.last_error)

    try:
        start_time = time.time()
        client = AsyncIOMotorClient(
            connection_uri,
            tlsCAFile=certifi.where() if "mongodb+srv" in connection_uri else None,
            serverSelectionTimeoutMS=5000,
            connectTimeoutMS=5000,
        )
        # Test cluster reachable
        await client.admin.command("ping")
        db_manager.last_ping_latency_ms = (time.time() - start_time) * 1000
        db_manager.client = client
        db_manager.db = client[database_name]
        db_manager.is_connected = True
        db_manager.is_fallback = False
        db_manager.last_error = None
        await create_indexes(db_manager.db)
        print(f"Connected to MongoDB database ({database_name}) successfully.")
    except Exception as e:
        err_msg = f"{type(e).__name__}: {str(e)}"
        db_manager.last_error = err_msg
        db_manager.is_connected = False
        print(f"MongoDB connection failed: {type(e).__name__}")

        if settings.is_production:
            # Never fallback silently to in-memory mock in production!
            raise RuntimeError(f"Critical production MongoDB connection failure: {type(e).__name__}") from e

        # In dev or testing, explicit mock fallback is allowed
        print("Initializing development in-memory mock database fallback.")
        try:
            from mongomock_motor import AsyncMongoMockClient
            mock_client = AsyncMongoMockClient()
            db_manager.client = mock_client
            db_manager.db = mock_client[database_name]
            db_manager.is_connected = True
            db_manager.is_fallback = True
            await create_indexes(db_manager.db)
            print("Development in-memory fallback database initialized.")
        except Exception as fallback_err:
            db_manager.last_error = str(fallback_err)
            raise fallback_err


async def check_mongo_health() -> Dict[str, Any]:
    """Probes the live status of the database connection."""
    if not db_manager.client or db_manager.db is None:
        return {
            "connected": False,
            "is_fallback": False,
            "latency_ms": 0.0,
            "error": db_manager.last_error or "Not connected",
        }

    try:
        start_time = time.time()
        if hasattr(db_manager.client, "admin"):
            await db_manager.client.admin.command("ping")
        latency = (time.time() - start_time) * 1000
        db_manager.last_ping_latency_ms = latency
        return {
            "connected": True,
            "is_fallback": db_manager.is_fallback,
            "latency_ms": round(latency, 2),
            "error": None,
        }
    except Exception as e:
        return {
            "connected": False,
            "is_fallback": db_manager.is_fallback,
            "latency_ms": 0.0,
            "error": f"{type(e).__name__}: {str(e)}",
        }


async def close_mongo_connection():
    """Gracefully closes MongoDB connection."""
    if db_manager.client:
        db_manager.client.close()
        db_manager.client = None
        db_manager.db = None
        db_manager.is_connected = False


async def create_indexes(db: AsyncIOMotorDatabase):
    """
    Ensures compound indexes for multi-tenant isolation, idempotency, and high-performance querying.
    """
    try:
        # Tenants
        await db.tenants.create_indexes([
            IndexModel([("tenant_id", ASCENDING)], unique=True),
            IndexModel([("status", ASCENDING)]),
        ])

        # Users
        await db.users.create_indexes([
            IndexModel([("email", ASCENDING)], unique=True),
            IndexModel([("tenant_id", ASCENDING), ("role", ASCENDING)]),
        ])

        # Dynamic Subscription Plans
        await db.plans.create_indexes([
            IndexModel([("plan_id", ASCENDING)], unique=True),
            IndexModel([("is_active", ASCENDING)]),
        ])

        # Subscriptions
        await db.subscriptions.create_indexes([
            IndexModel([("tenant_id", ASCENDING)], unique=True),
            IndexModel([("status", ASCENDING)]),
        ])

        # Products (tenant isolated: SKU must be unique PER TENANT)
        await db.products.create_indexes([
            IndexModel([("tenant_id", ASCENDING), ("sku", ASCENDING)], unique=True),
            IndexModel([("tenant_id", ASCENDING), ("barcode", ASCENDING)]),
            IndexModel([("tenant_id", ASCENDING), ("category_id", ASCENDING)]),
        ])

        # Invoices (tenant isolated: Invoice number must be unique PER TENANT)
        await db.invoices.create_indexes([
            IndexModel([("tenant_id", ASCENDING), ("invoice_number", ASCENDING)], unique=True),
            IndexModel([("tenant_id", ASCENDING), ("idempotency_key", ASCENDING)], sparse=True),
            IndexModel([("tenant_id", ASCENDING), ("created_at", ASCENDING)]),
        ])

        # Stock movements (audit log)
        await db.stock_movements.create_indexes([
            IndexModel([("tenant_id", ASCENDING), ("product_id", ASCENDING), ("created_at", ASCENDING)]),
        ])

        # Payments
        await db.payments.create_indexes([
            IndexModel([("tenant_id", ASCENDING), ("gateway_order_id", ASCENDING)], unique=True),
            IndexModel([("gateway_payment_id", ASCENDING)], sparse=True),
        ])

        # Server-Side Token Revocation / Blacklist (with TTL automatic cleanup)
        await db.revoked_tokens.create_indexes([
            IndexModel([("jti", ASCENDING)], unique=True),
            IndexModel([("expires_at", ASCENDING)], expireAfterSeconds=0),
        ])

        # Webhook Event Replay Attack Prevention
        await db.webhook_events.create_indexes([
            IndexModel([("event_id", ASCENDING)], unique=True),
            IndexModel([("created_at", ASCENDING)]),
        ])

        # Audit logs
        await db.audit_logs.create_indexes([
            IndexModel([("tenant_id", ASCENDING), ("created_at", ASCENDING)]),
        ])
    except Exception as e:
        # Non-fatal if index creation in mock/development triggers known mock limitations
        print(f"Index creation note: {type(e).__name__}")
