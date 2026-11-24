from typing import Any, Dict, List

from fastapi import APIRouter, Depends, HTTPException, Response, status
from motor.motor_asyncio import AsyncIOMotorDatabase
from pydantic import BaseModel, Field

from app.api.deps import get_tenant_context, require_vendor_owner
from app.core.rate_limit import rate_limit
from app.db.mongodb import get_database
from app.services import backup_service as bs
from app.services.audit import append as audit_append
import json

router = APIRouter()


class RestoreConfirm(BaseModel):
    confirm_token: str = Field(..., min_length=20, max_length=100)


def _public(m: Dict[str, Any]) -> Dict[str, Any]:
    return {k: v for k, v in m.items() if k not in ("_id", "envelope", "ciphertext_sha256")}


async def _audit(db, tenant_id, user, action, details="", outcome="success"):
    from datetime import datetime, timezone
    await audit_append(db, "audit_logs", {"tenant_id": tenant_id, "user_id": user["user_id"], "action": action, "resource": "backups",
                                          "outcome": outcome, "details": details, "created_at": datetime.now(timezone.utc)})


@router.post("", status_code=status.HTTP_201_CREATED, dependencies=[Depends(rate_limit("backup_create", 10, 3600))])
async def create_backup(tenant_id: str = Depends(get_tenant_context), db: AsyncIOMotorDatabase = Depends(get_database),
                        current_user: dict = Depends(require_vendor_owner)):
    """Takes an encrypted backup of this business's data and verifies it by reading it back."""
    if tenant_id == "platform":
        raise HTTPException(status_code=400, detail="Run backups from a business owner account.")
    try:
        meta = await bs.create_backup(db, tenant_id, current_user["user_id"])
        await bs.apply_retention(db, tenant_id)
    except bs.BackupError as e:
        raise HTTPException(status_code=413, detail=str(e))
    await _audit(db, tenant_id, current_user, "BACKUP_CREATED", f"{meta['backup_id']} status={meta['status']}")
    return meta


@router.get("")
async def list_backups(tenant_id: str = Depends(get_tenant_context), db: AsyncIOMotorDatabase = Depends(get_database),
                       _: dict = Depends(require_vendor_owner)) -> List[Dict[str, Any]]:
    return [_public(m) async for m in db.backups.find({"tenant_id": tenant_id}).sort("created_at", -1).limit(100)]


@router.post("/{backup_id}/verify")
async def verify(backup_id: str, tenant_id: str = Depends(get_tenant_context), db: AsyncIOMotorDatabase = Depends(get_database),
                 current_user: dict = Depends(require_vendor_owner)):
    try:
        res = await bs.verify_backup(db, tenant_id, backup_id)
    except bs.BackupError:
        raise HTTPException(status_code=404, detail="Backup not found")
    await _audit(db, tenant_id, current_user, "BACKUP_VERIFIED", f"{backup_id} ok={res['ok']}", "success" if res["ok"] else "denied")
    return res


@router.get("/{backup_id}/download")
async def download(backup_id: str, tenant_id: str = Depends(get_tenant_context), db: AsyncIOMotorDatabase = Depends(get_database),
                   current_user: dict = Depends(require_vendor_owner)):
    """
    The ENCRYPTED backup package (JSON envelope). It is useless without this platform's key ring, so an exported
    file can be stored anywhere; authorization is the normal bearer token (no URL tokens, nothing in the query string).
    """
    meta = await db.backups.find_one({"backup_id": backup_id, "tenant_id": tenant_id})
    if not meta:
        raise HTTPException(status_code=404, detail="Backup not found")
    try:
        env = await bs.load_envelope(db, tenant_id, meta)
    except bs.BackupError:
        raise HTTPException(status_code=409, detail="Backup failed its integrity check")
    await _audit(db, tenant_id, current_user, "BACKUP_DOWNLOADED", backup_id)
    body = json.dumps({"format": "ub-backup", "backup_id": backup_id, "tenant_id": tenant_id, "schema_version": meta["schema_version"], "envelope": env})
    return Response(content=body, media_type="application/octet-stream",
                    headers={"Content-Disposition": f'attachment; filename="{backup_id}.ubbackup"', "Cache-Control": "no-store"})


@router.post("/{backup_id}/restore-preview", dependencies=[Depends(rate_limit("backup_restore", 20, 3600))])
async def restore_preview(backup_id: str, tenant_id: str = Depends(get_tenant_context), db: AsyncIOMotorDatabase = Depends(get_database),
                          current_user: dict = Depends(require_vendor_owner)):
    try:
        return await bs.preview_restore(db, tenant_id, current_user["user_id"], backup_id)
    except bs.BackupError as e:
        raise HTTPException(status_code=400, detail=str(e))


@router.post("/{backup_id}/restore", dependencies=[Depends(rate_limit("backup_restore", 20, 3600))])
async def restore_backup(backup_id: str, payload: RestoreConfirm, tenant_id: str = Depends(get_tenant_context),
                         db: AsyncIOMotorDatabase = Depends(get_database), current_user: dict = Depends(require_vendor_owner)):
    try:
        res = await bs.restore(db, tenant_id, current_user["user_id"], backup_id, payload.confirm_token)
    except bs.BackupError as e:
        await _audit(db, tenant_id, current_user, "BACKUP_RESTORE_FAILED", f"{backup_id}: {str(e)[:100]}", "denied")
        raise HTTPException(status_code=409, detail=str(e))
    await _audit(db, tenant_id, current_user, "BACKUP_RESTORED", f"{backup_id} (safety copy {res['safety_backup_id']})")
    return res
