from fastapi import APIRouter
from app.api.v1.endpoints import (
    customers,
    backups,
    auth,
    super_admin,
    tenants,
    users,
    catalog,
    billing,
    reports,
    payments,
    migration,
    excel,
    invoice_templates,
    filters,
    devices,
)

api_router = APIRouter()


@api_router.get("/")
async def api_root():
    return {
        "message": "Universal Billing SaaS REST API v1",
        "docs": "/api/v1/docs",
        "openapi": "/api/v1/openapi.json",
        "status": "online",
    }

api_router.include_router(auth.router, prefix="/auth", tags=["Authentication"])
api_router.include_router(super_admin.router, prefix="/super-admin", tags=["Super Admin Platform Control Plane"])
api_router.include_router(tenants.router, prefix="/tenants", tags=["Vendor Business Workspaces"])
api_router.include_router(users.router, prefix="/users", tags=["Manager & Cashier RBAC Management"])
api_router.include_router(catalog.router, prefix="/catalog", tags=["Catalog & Inventory Management"])
api_router.include_router(billing.router, prefix="/billing", tags=["Billing & Point of Sale Ledger"])
api_router.include_router(reports.router, prefix="/reports", tags=["Analytics & Financial Reports"])
api_router.include_router(payments.router, prefix="/payments", tags=["Payment Provider Gateway & Webhooks"])
api_router.include_router(migration.router, prefix="/migration", tags=["Offline-to-SaaS Migration Assistant"])
api_router.include_router(excel.router, prefix="/excel", tags=["Excel Import & Export Center"])
api_router.include_router(invoice_templates.router, prefix="/invoice-templates", tags=["Visual Invoice Designer & Layouts"])
api_router.include_router(filters.router, prefix="/filters", tags=["Advanced Filter Presets"])
api_router.include_router(devices.router, prefix="/devices", tags=["Enterprise Device Security & Anti-Sharing"])

api_router.include_router(customers.router, prefix="/customers", tags=["Customers & Balances"])
api_router.include_router(backups.router, prefix="/backups", tags=["Encrypted Backups & Restore"])
