import asyncio
from app.core.config import settings
from app.db.mongodb import connect_to_mongo, close_mongo_connection, get_database
from app.db.init_db import init_default_data


async def main():
    print(f"Connecting to MongoDB: {settings.MONGODB_URL[:25]}... (DB: {settings.MONGODB_DB_NAME})")
    await connect_to_mongo()
    db = await get_database()
    print("Seeding default data (Super Admin, Pro Max vendor, plans, products, invoices)...")
    await init_default_data(db)
    await db.users.update_one(
        {"username": "dhanush"},
        {"$set": {"email": "dhanush@universalbilling.io"}}
    )

    # Verification queries
    super_admin = await db.users.find_one({"$or": [{"username": "dhanush"}, {"email": "dhanush@universalbilling.io"}]})
    print(f"Super Admin verified: username='{super_admin.get('username')}', email='{super_admin.get('email')}', role='{super_admin.get('role')}'")

    tenant = await db.tenants.find_one({"tenant_id": "tnt-promax-demo"})
    print(f"Vendor verified: '{tenant.get('business_name')}', plan='{tenant.get('plan_id')}', status='{tenant.get('status')}'")

    prod_count = await db.products.count_documents({"tenant_id": "tnt-promax-demo"})
    inv_count = await db.invoices.count_documents({"tenant_id": "tnt-promax-demo"})
    print(f"Seeded Products count: {prod_count}, Seeded Invoices count: {inv_count}")

    await close_mongo_connection()
    print("Database seeding completed successfully.")


if __name__ == "__main__":
    asyncio.run(main())
