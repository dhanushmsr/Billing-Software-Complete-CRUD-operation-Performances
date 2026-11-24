from typing import List, Optional, Dict, Any
from datetime import datetime
import uuid
from pydantic import BaseModel, Field
from fastapi import APIRouter, Depends, HTTPException, status, Query
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_current_user, get_database, get_tenant_context

router = APIRouter()


class FilterPresetCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=100)
    module: str = Field(..., pattern="^(products|invoices|customers|stock)$")
    criteria: Dict[str, Any] = Field(..., description="Key-value pairs of filter parameters")
    is_shared: bool = Field(True, description="Whether visible to other users in tenant")


class FilterPresetResponse(BaseModel):
    preset_id: str
    tenant_id: str
    user_id: str
    name: str
    module: str
    criteria: Dict[str, Any]
    is_shared: bool
    created_at: datetime


@router.get("", response_model=List[FilterPresetResponse], summary="List saved filter presets")
async def list_filter_presets(
    module: Optional[str] = Query(None, pattern="^(products|invoices|customers|stock)$"),
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    query: Dict[str, Any] = {
        "tenant_id": tenant_id,
        "$or": [
            {"is_shared": True},
            {"user_id": current_user.get("user_id")},
        ],
    }
    if module:
        query["module"] = module

    presets = []
    cursor = db.filter_presets.find(query).sort("created_at", -1)
    async for doc in cursor:
        doc.pop("_id", None)
        presets.append(doc)
    return presets


@router.post("", response_model=FilterPresetResponse, status_code=status.HTTP_201_CREATED, summary="Save new filter preset")
async def create_filter_preset(
    payload: FilterPresetCreate,
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    now = datetime.utcnow()
    preset_id = f"flt_{uuid.uuid4().hex[:12]}"
    doc = {
        "preset_id": preset_id,
        "tenant_id": tenant_id,
        "user_id": current_user.get("user_id"),
        "name": payload.name,
        "module": payload.module,
        "criteria": payload.criteria,
        "is_shared": payload.is_shared,
        "created_at": now,
    }
    await db.filter_presets.insert_one(doc.copy())
    doc.pop("_id", None)
    return doc


@router.delete("/{preset_id}", summary="Delete saved filter preset")
async def delete_filter_preset(
    preset_id: str,
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    preset = await db.filter_presets.find_one({"preset_id": preset_id, "tenant_id": tenant_id})
    if not preset:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Filter preset not found")

    # Only creator or owner can delete
    if current_user.get("role") not in ["SUPER_ADMIN", "VENDOR_OWNER"] and preset.get("user_id") != current_user.get("user_id"):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Cannot delete preset created by another user")

    await db.filter_presets.delete_one({"preset_id": preset_id, "tenant_id": tenant_id})
    return {"message": "Filter preset deleted successfully", "preset_id": preset_id}
