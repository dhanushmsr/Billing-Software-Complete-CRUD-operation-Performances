from typing import Optional, Any
import certifi
from motor.motor_asyncio import AsyncIOMotorClient, AsyncIOMotorDatabase
from pymongo import ASCENDING, IndexModel
from app.core.config import settings


class MongoDBManager:
    client: Optional[Any] = None
    db: Optional[Any] = None
    is_fallback: bool = False


db_manager = MongoDBManager()


async def get_database() -> AsyncIOMotorDatabase:
    """Returns the connected MongoDB database, auto-connecting if needed."""
    if db_manager.db is None:
        await connect_to_mongo()
    return db_manager.db


async def connect_to_mongo(uri: Optional[str] = None, db_name: Optional[str] = None):
    """Initializes MongoDB connection with CA certs, falling back to in-memory if cluster unreachable."""
    connection_uri = uri or settings.MONGODB_URL
    database_name = db_name or settings.MONGODB_DB_NAME

    try:
        client = AsyncIOMotorClient(
            connection_uri,
            tlsCAFile=certifi.where(),
            serverSelectionTimeoutMS=3000,
            connectTimeoutMS=3000,
        )
        # Test cluster reachable
        await client.admin.command("ping")
        db_manager.client = client
        db_manager.db = client[database_name]
        db_manager.is_fallback = False
        await create_indexes(db_manager.db)
        print(f"Connected to MongoDB Atlas cluster ({database_name}) successfully.")
    except Exception as e:
        print(f"Atlas unavailable ({e}). Initializing in-memory database fallback.")
        try:
            from mongomock_motor import AsyncMongoMockClient
            from app.db.init_db import init_default_data
            mock_client = AsyncMongoMockClient()
            db_manager.client = mock_client
            db_manager.db = mock_client[database_name]
            db_manager.is_fallback = True
            await create_indexes(db_manager.db)
            await init_default_data(db_manager.db)
            print("In-memory fallback database ready with seeded demo and super admin data.")
        except Exception as fallback_err:
            print(f"Fallback init error: {fallback_err}")


async def close_mongo_connection():
    """Gracefully closes MongoDB connection."""
    if db_manager.client:
        db_manager.client.close()
        db_manager.client = None
        db_manager.db = None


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
        # For mock databases during testing, index creation warnings are non-fatal
        pass
