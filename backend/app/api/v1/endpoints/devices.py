from typing import List, Optional, Dict, Any
from datetime import datetime
import uuid
from pydantic import BaseModel, Field
from fastapi import APIRouter, Depends, HTTPException, status, Request
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import get_current_user, get_database, get_tenant_context, require_permission

router = APIRouter()


class DeviceRegisterRequest(BaseModel):
    device_fingerprint: str = Field(..., min_length=8, max_length=128)
    device_name: str = Field(..., min_length=2, max_length=100)
    os_type: str = Field("WINDOWS", description="WINDOWS, WEB, MACOS, LINUX, ANDROID, IOS")
    client_version: Optional[str] = "2.4.0"


class DeviceResponse(BaseModel):
    device_id: str
    tenant_id: str
    device_fingerprint: str
    device_name: str
    os_type: str
    client_version: str
    ip_address: Optional[str] = ""
    is_active: bool
    registered_by_user_id: str
    last_seen_at: datetime
    created_at: datetime


@router.post("/register", response_model=DeviceResponse, summary="Register or verify client device against subscription plan limit")
async def register_device(
    payload: DeviceRegisterRequest,
    request: Request,
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    now = datetime.utcnow()
    ip_address = request.client.host if request.client else ""

    # Check if this fingerprint is already registered for this tenant
    existing = await db.devices.find_one({
        "tenant_id": tenant_id,
        "device_fingerprint": payload.device_fingerprint,
    })

    if existing:
        if not existing.get("is_active", True):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="This device has been revoked by your business administrator. Contact your administrator to restore access.",
            )
        # Update heartbeat and IP
        await db.devices.update_one(
            {"device_id": existing["device_id"], "tenant_id": tenant_id},
            {"$set": {"last_seen_at": now, "ip_address": ip_address, "client_version": payload.client_version or "2.4.0"}},
        )
        updated = await db.devices.find_one({"device_id": existing["device_id"], "tenant_id": tenant_id})
        updated.pop("_id", None)
        return updated

    # Check tenant plan max_devices limit
    tenant_doc = await db.tenants.find_one({"tenant_id": tenant_id}) or {}
    plan_id = tenant_doc.get("plan_id") or tenant_doc.get("subscription_plan_id") or "basic"
    plan = await db.plans.find_one({"plan_id": plan_id}) or {}
    max_devices = plan.get("max_devices", 2)

    active_device_count = await db.devices.count_documents({"tenant_id": tenant_id, "is_active": True})
    if active_device_count >= max_devices:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Subscription device limit reached: Your current plan permits a maximum of {max_devices} active devices. Please revoke an old terminal or upgrade your plan.",
        )

    device_id = f"dev_{uuid.uuid4().hex[:12]}"
    doc = {
        "device_id": device_id,
        "tenant_id": tenant_id,
        "device_fingerprint": payload.device_fingerprint,
        "device_name": payload.device_name,
        "os_type": payload.os_type.upper(),
        "client_version": payload.client_version or "2.4.0",
        "ip_address": ip_address,
        "is_active": True,
        "registered_by_user_id": current_user.get("user_id"),
        "last_seen_at": now,
        "created_at": now,
    }

    await db.devices.insert_one(doc.copy())
    doc.pop("_id", None)
    return doc


@router.get("", response_model=List[DeviceResponse], summary="List registered devices for tenant")
async def list_devices(
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    devices = []
    cursor = db.devices.find({"tenant_id": tenant_id}).sort("last_seen_at", -1)
    async for d in cursor:
        d.pop("_id", None)
        devices.append(d)
    return devices


@router.delete(
    "/{device_id}",
    summary="Revoke access for a registered device",
    dependencies=[Depends(require_permission("administration:update"))],
)
async def revoke_device(
    device_id: str,
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    device = await db.devices.find_one({"device_id": device_id, "tenant_id": tenant_id})
    if not device:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Device not found")

    await db.devices.update_one(
        {"device_id": device_id, "tenant_id": tenant_id},
        {"$set": {"is_active": False, "revoked_at": datetime.utcnow()}},
    )
    return {"message": "Device access revoked successfully", "device_id": device_id}


@router.post("/{device_id}/heartbeat", summary="Device session heartbeat")
async def device_heartbeat(
    device_id: str,
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    device = await db.devices.find_one({"device_id": device_id, "tenant_id": tenant_id})
    if not device or not device.get("is_active", True):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Device revoked or invalid session")

    await db.devices.update_one(
        {"device_id": device_id, "tenant_id": tenant_id},
        {"$set": {"last_seen_at": datetime.utcnow()}},
    )
    return {"status": "ok"}
