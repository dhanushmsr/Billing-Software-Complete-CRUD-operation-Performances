from datetime import date, datetime, timedelta, timezone
from typing import Optional
from fastapi import APIRouter, Depends, HTTPException, Query
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_tenant_context, require_permission
from app.db.mongodb import get_database
from app.services.authz import allowed_branch_ids

router = APIRouter()


@router.get("/summary")
async def get_sales_summary(
    start_date: Optional[date] = Query(None, description="YYYY-MM-DD"),
    end_date: Optional[date] = Query(None, description="YYYY-MM-DD (inclusive)"),
    branch_id: Optional[str] = Query(None, max_length=64),
    tenant_id: str = Depends(get_tenant_context),
    db: AsyncIOMotorDatabase = Depends(get_database),
    current_user: dict = Depends(require_permission("reports:view")),
):
    """
    Revenue, tax, discounts and invoice count for ISSUED invoices (returned/voided invoices are excluded).
    Branch-restricted staff only ever see their own branches, whatever filter they send.
    """
    if start_date and end_date and start_date > end_date:
        raise HTTPException(status_code=422, detail="start_date must not be after end_date")
    if start_date and end_date and (end_date - start_date).days > 366:
        raise HTTPException(status_code=422, detail="Date range is limited to 366 days")
    query: dict = {"tenant_id": tenant_id, "status": "ISSUED"}

    allowed = allowed_branch_ids(current_user)
    if allowed is not None:
        if branch_id and branch_id not in allowed:
            raise HTTPException(status_code=403, detail="You are not assigned to that branch.")
        query["branch_id"] = branch_id if branch_id else {"$in": allowed}
    elif branch_id:
        query["branch_id"] = branch_id

    if start_date or end_date:
        date_filter = {}
        if start_date:
            date_filter["$gte"] = datetime(start_date.year, start_date.month, start_date.day, tzinfo=timezone.utc)
        if end_date:
            nxt = end_date + timedelta(days=1)  # whole end day, no dropped last second
            date_filter["$lt"] = datetime(nxt.year, nxt.month, nxt.day, tzinfo=timezone.utc)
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
    current_user: dict = Depends(require_permission("reports:view")),
):
    """Total retail value and purchase cost of inventory. Stock is tenant-wide, so branch-restricted staff cannot see it."""
    if allowed_branch_ids(current_user) is not None:
        raise HTTPException(status_code=403, detail="Company-wide stock valuation is not available to branch-restricted accounts.")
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
