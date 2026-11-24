"""
Encrypted, verified, restorable per-tenant backups.

A backup is a gzip of the tenant's business data (JSON, BSON-typed) encrypted with AES-256-GCM through the envelope
scheme in core/crypto.py (AAD binds it to its tenant and backup id), stored in chunks, with a SHA-256 of the stored
ciphertext. After every backup it is read back, decrypted and its record counts compared: only then is it VERIFIED.
Restore previews first, needs a one-time confirmation token, takes an automatic PRE_RESTORE backup, and rolls
back to it if the restore fails part-way. Users, sessions, credentials and the platform audit chain are never in a backup.
"""
import gzip
import hashlib
import json
import secrets
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

from bson import json_util

from app.core import crypto
from app.core.config import settings

SCHEMA_VERSION = 1
CHUNK_CHARS = 1_000_000
MAX_BACKUP_BYTES = 150 * 1024 * 1024

# Tenant-scoped collections covered (all filtered by tenant_id). Order matters for restore readability only.
COLLECTIONS = [
    "categories", "products", "customers", "invoices", "invoice_payments", "stock_movements", "invoice_audit_logs",
    "tenant_settings", "invoice_templates", "filter_presets", "payments", "import_jobs",
]
# Never restored (kept as history even though exported): hash-chained audit trails must not be rewritten.
NEVER_RESTORED = {"invoice_audit_logs"}


class BackupError(Exception):
    pass


def _aad(tenant_id: str, backup_id: str) -> str:
    return f"backup:{tenant_id}:{backup_id}"


async def _collect(db, tenant_id: str) -> Dict[str, List[Dict[str, Any]]]:
    data: Dict[str, List[Dict[str, Any]]] = {}
    size = 0
    for name in COLLECTIONS:
        rows = []
        async for d in db[name].find({"tenant_id": tenant_id}):
            d.pop("_id", None)
            rows.append(d)
            size += 300
        data[name] = rows
    # invoice counters keep numbering gap-free across a restore
    counters = []
    async for c in db.counters.find({"_id": {"$regex": f"^inv:{tenant_id}:"}}):
        counters.append(c)
    data["counters"] = counters
    return data


def _serialize(data: Dict[str, Any], tenant_id: str, backup_id: str) -> Dict[str, Any]:
    payload = json_util.dumps({"schema_version": SCHEMA_VERSION, "tenant_id": tenant_id, "data": data}).encode("utf-8")
    raw = gzip.compress(payload, 6)
    if len(raw) > MAX_BACKUP_BYTES:
        raise BackupError("Backup too large for in-database storage; export with filters or contact support.")
    return crypto.encrypt(raw, _aad(tenant_id, backup_id))


def decrypt_backup(envelope: Dict[str, Any], tenant_id: str, backup_id: str) -> Dict[str, Any]:
    try:
        raw = crypto.decrypt(envelope, _aad(tenant_id, backup_id))
        doc = json_util.loads(gzip.decompress(raw).decode("utf-8"))
    except Exception as exc:
        raise BackupError("Backup could not be decrypted or is corrupted.") from exc
    if doc.get("tenant_id") != tenant_id or doc.get("schema_version") != SCHEMA_VERSION:
        raise BackupError("Backup does not belong to this business or uses an unsupported format.")
    return doc["data"]


async def _store(db, tenant_id: str, backup_id: str, envelope: Dict[str, Any]) -> str:
    ct = envelope["ct"]
    h = hashlib.sha256()
    parts = [ct[i:i + CHUNK_CHARS] for i in range(0, len(ct), CHUNK_CHARS)] or [""]
    for i, part in enumerate(parts):
        h.update(part.encode("ascii"))
        await db.backup_chunks.insert_one({"backup_id": backup_id, "tenant_id": tenant_id, "idx": i, "data": part})
    return h.hexdigest()


async def load_envelope(db, tenant_id: str, meta: Dict[str, Any]) -> Dict[str, Any]:
    parts = [c["data"] async for c in db.backup_chunks.find({"backup_id": meta["backup_id"], "tenant_id": tenant_id}).sort("idx", 1)]
    ct = "".join(parts)
    if hashlib.sha256(b"".join(p.encode("ascii") for p in parts)).hexdigest() != meta["ciphertext_sha256"]:
        raise BackupError("Stored backup failed its integrity check.")
    return {**meta["envelope"], "ct": ct}


async def create_backup(db, tenant_id: str, user_id: str, kind: str = "MANUAL") -> Dict[str, Any]:
    now = datetime.now(timezone.utc)
    backup_id = f"bak-{uuid.uuid4().hex[:12]}"
    data = await _collect(db, tenant_id)
    counts = {k: len(v) for k, v in data.items()}
    envelope = _serialize(data, tenant_id, backup_id)
    digest = await _store(db, tenant_id, backup_id, envelope)
    meta = {
        "backup_id": backup_id, "tenant_id": tenant_id, "kind": kind, "created_at": now, "created_by": user_id,
        "schema_version": SCHEMA_VERSION, "counts": counts, "size_chars": len(envelope["ct"]), "ciphertext_sha256": digest,
        "kek_id": envelope["kid"], "envelope": {k: v for k, v in envelope.items() if k != "ct"}, "status": "PENDING",
    }
    await db.backups.insert_one(dict(meta))
    verified = await verify_backup(db, tenant_id, backup_id)
    meta["status"] = "VERIFIED" if verified["ok"] else "FAILED"
    return {k: v for k, v in meta.items() if k not in ("envelope", "_id")}


async def verify_backup(db, tenant_id: str, backup_id: str) -> Dict[str, Any]:
    """Reads the stored backup back, checks the hash, decrypts it and compares record counts. Records the result."""
    meta = await db.backups.find_one({"backup_id": backup_id, "tenant_id": tenant_id})
    if not meta:
        raise BackupError("Backup not found")
    ok, problem = True, None
    try:
        env = await load_envelope(db, tenant_id, meta)
        data = decrypt_backup(env, tenant_id, backup_id)
        actual = {k: len(v) for k, v in data.items()}
        if actual != meta["counts"]:
            ok, problem = False, "record counts differ from the recorded counts"
    except BackupError as e:
        ok, problem = False, str(e)
    await db.backups.update_one({"backup_id": backup_id, "tenant_id": tenant_id},
                                {"$set": {"status": "VERIFIED" if ok else "FAILED", "verified_at": datetime.now(timezone.utc), "verify_problem": problem}})
    return {"backup_id": backup_id, "ok": ok, "problem": problem}


async def apply_retention(db, tenant_id: str) -> int:
    """Keeps the newest BACKUP_RETENTION_COUNT automatic/manual backups; PRE_RESTORE safety copies are kept for 30 days."""
    removed = 0
    keep = settings.BACKUP_RETENTION_COUNT
    normal = [m async for m in db.backups.find({"tenant_id": tenant_id, "kind": {"$in": ["MANUAL", "SCHEDULED"]}}).sort("created_at", -1)]
    old = normal[keep:]
    cutoff = datetime.now(timezone.utc) - timedelta(days=30)
    async for m in db.backups.find({"tenant_id": tenant_id, "kind": "PRE_RESTORE"}):
        ca = m["created_at"] if m["created_at"].tzinfo else m["created_at"].replace(tzinfo=timezone.utc)
        if ca < cutoff:
            old.append(m)
    for m in old:
        await db.backup_chunks.delete_many({"backup_id": m["backup_id"], "tenant_id": tenant_id})
        await db.backups.delete_one({"backup_id": m["backup_id"], "tenant_id": tenant_id})
        removed += 1
    return removed


async def preview_restore(db, tenant_id: str, user_id: str, backup_id: str) -> Dict[str, Any]:
    meta = await db.backups.find_one({"backup_id": backup_id, "tenant_id": tenant_id})
    if not meta:
        raise BackupError("Backup not found")
    if meta.get("status") != "VERIFIED":
        raise BackupError("Only a verified backup can be restored. Run verification first.")
    data = decrypt_backup(await load_envelope(db, tenant_id, meta), tenant_id, backup_id)
    current = {}
    for name in COLLECTIONS:
        current[name] = await db[name].count_documents({"tenant_id": tenant_id})
    token = secrets.token_urlsafe(24)
    await db.restore_tokens.insert_one({
        "token_hash": hashlib.sha256(token.encode()).hexdigest(), "tenant_id": tenant_id, "backup_id": backup_id,
        "user_id": user_id, "used": False, "created_at": datetime.now(timezone.utc),
        "expires_at": datetime.now(timezone.utc) + timedelta(minutes=10),
    })
    return {"backup_id": backup_id, "created_at": meta["created_at"], "backup_counts": {k: len(v) for k, v in data.items()},
            "current_counts": current, "will_replace": [c for c in COLLECTIONS if c not in NEVER_RESTORED],
            "confirm_token": token, "expires_in_seconds": 600,
            "warning": "Restoring REPLACES the current data in the listed collections. A safety backup of the current data is taken first."}


async def _replace_all(db, tenant_id: str, data: Dict[str, Any]) -> None:
    for name in COLLECTIONS:
        if name in NEVER_RESTORED:
            continue
        rows = data.get(name, [])
        for r in rows:
            if r.get("tenant_id") != tenant_id:  # a foreign tenant's row can never be injected through a backup
                raise BackupError("Backup contains records of another business.")
        await db[name].delete_many({"tenant_id": tenant_id})
        for i in range(0, len(rows), 500):
            await db[name].insert_many([dict(r) for r in rows[i:i + 500]])
    for c in data.get("counters", []):
        if not str(c.get("_id", "")).startswith(f"inv:{tenant_id}:"):
            raise BackupError("Backup contains a foreign counter.")
        await db.counters.replace_one({"_id": c["_id"]}, c, upsert=True)


async def restore(db, tenant_id: str, user_id: str, backup_id: str, confirm_token: str) -> Dict[str, Any]:
    now = datetime.now(timezone.utc)
    rec = await db.restore_tokens.find_one_and_update(
        {"token_hash": hashlib.sha256(confirm_token.encode()).hexdigest(), "tenant_id": tenant_id, "backup_id": backup_id,
         "user_id": user_id, "used": False}, {"$set": {"used": True}})
    exp = rec and (rec["expires_at"] if rec["expires_at"].tzinfo else rec["expires_at"].replace(tzinfo=timezone.utc))
    if not rec or exp < now:
        raise BackupError("Invalid or expired confirmation. Preview the restore again.")
    meta = await db.backups.find_one({"backup_id": backup_id, "tenant_id": tenant_id})
    if not meta or meta.get("status") != "VERIFIED":
        raise BackupError("Only a verified backup can be restored.")
    data = decrypt_backup(await load_envelope(db, tenant_id, meta), tenant_id, backup_id)

    safety = await create_backup(db, tenant_id, user_id, kind="PRE_RESTORE")
    if safety["status"] != "VERIFIED":
        raise BackupError("Could not take a verified safety backup first; nothing was changed.")
    try:
        await _replace_all(db, tenant_id, data)
    except Exception as exc:
        # recovery: put the pre-restore state back
        safe_meta = await db.backups.find_one({"backup_id": safety["backup_id"], "tenant_id": tenant_id})
        back = decrypt_backup(await load_envelope(db, tenant_id, safe_meta), tenant_id, safety["backup_id"])
        await _replace_all(db, tenant_id, back)
        raise BackupError("The restore failed and your previous data was put back unchanged.") from exc
    return {"restored_backup_id": backup_id, "safety_backup_id": safety["backup_id"],
            "restored_counts": {k: len(v) for k, v in data.items()}}


async def run_scheduled(db) -> int:
    """Creates a backup for every active tenant whose last scheduled backup is older than the interval."""
    if settings.BACKUP_INTERVAL_HOURS <= 0:
        return 0
    now = datetime.now(timezone.utc)
    # lease so several app instances do not all run the job
    lease = await db.system_state.find_one_and_update(
        {"key": "backup_scheduler", "$or": [{"locked_until": {"$lt": now}}, {"locked_until": None}]},
        {"$set": {"locked_until": now + timedelta(minutes=30)}})
    if lease is None:
        try:
            await db.system_state.insert_one({"key": "backup_scheduler", "locked_until": now + timedelta(minutes=30)})
        except Exception:
            return 0
    made = 0
    due = now - timedelta(hours=settings.BACKUP_INTERVAL_HOURS)
    async for t in db.tenants.find({"status": "ACTIVE"}, {"tenant_id": 1}):
        last = await db.backups.find({"tenant_id": t["tenant_id"], "kind": "SCHEDULED"}).sort("created_at", -1).limit(1).to_list(1)
        if last:
            la = last[0]["created_at"] if last[0]["created_at"].tzinfo else last[0]["created_at"].replace(tzinfo=timezone.utc)
            if la > due:
                continue
        try:
            await create_backup(db, t["tenant_id"], "system", kind="SCHEDULED")
            await apply_retention(db, t["tenant_id"])
            made += 1
        except Exception:
            continue
    return made
