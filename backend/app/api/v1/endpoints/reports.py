from typing import Optional
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, Query
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_tenant_context, require_permission
from app.db.mongodb import get_database

router = APIRouter()


@router.get("/summary")
async def get_sales_summary(
    start_date: Optional[str] = Query(None, description="YYYY-MM-DD"),
    end_date: Optional[str] = Query(None, description="YYYY-MM-DD"),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("reports:view")),
):
    """Aggregates revenue, tax collections, discounts, and active invoice counts."""
    query = {"tenant_id": tenant_id, "status": "ISSUED"}

    if start_date or end_date:
        date_filter = {}
        if start_date:
            date_filter["$gte"] = datetime.strptime(start_date, "%Y-%m-%d").replace(tzinfo=timezone.utc)
        if end_date:
            date_filter["$lte"] = datetime.strptime(f"{end_date} 23:59:59", "%Y-%m-%d %H:%M:%S").replace(tzinfo=timezone.utc)
        query["created_at"] = date_filter

    pipeline = [
        {"$match": query},
        {
            "$group": {
                "_id": None,
                "total_sales_cents": {"$sum": "$total_cents"},
                "subtotal_cents": {"$sum": "$subtotal_cents"},
                "tax_cents": {"$sum": "$tax_cents"},
                "discount_cents": {"$sum": "$discount_cents"},
                "invoice_count": {"$sum": 1},
            }
        },
    ]

    result = await db.invoices.aggregate(pipeline).to_list(1)
    if not result:
        return {
            "total_sales_cents": 0,
            "subtotal_cents": 0,
            "tax_cents": 0,
            "discount_cents": 0,
            "invoice_count": 0,
            "cgst_cents": 0,
            "sgst_cents": 0,
        }

    data = result[0]
    total_tax = data.get("tax_cents", 0)
    return {
        "total_sales_cents": data.get("total_sales_cents", 0),
        "subtotal_cents": data.get("subtotal_cents", 0),
        "tax_cents": total_tax,
        "discount_cents": data.get("discount_cents", 0),
        "invoice_count": data.get("invoice_count", 0),
        "cgst_cents": total_tax // 2,
        "sgst_cents": total_tax - (total_tax // 2),
    }


@router.get("/stock-valuation")
async def get_stock_valuation(
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    _: dict = Depends(require_permission("reports:view")),
):
    """Calculates total retail value and purchase cost of inventory."""
    pipeline = [
        {"$match": {"tenant_id": tenant_id, "is_active": True}},
        {
            "$project": {
                "retail_value": {"$multiply": ["$stock_quantity", "$unit_price_cents"]},
                "cost_value": {"$multiply": ["$stock_quantity", "$purchase_price_cents"]},
                "stock_quantity": 1,
            }
        },
        {
            "$group": {
                "_id": None,
                "total_retail_cents": {"$sum": "$retail_value"},
                "total_cost_cents": {"$sum": "$cost_value"},
                "total_units": {"$sum": "$stock_quantity"},
                "sku_count": {"$sum": 1},
            }
        },
    ]

    result = await db.products.aggregate(pipeline).to_list(1)
    if not result:
        return {"total_retail_cents": 0, "total_cost_cents": 0, "total_units": 0, "sku_count": 0}

    return result[0]
