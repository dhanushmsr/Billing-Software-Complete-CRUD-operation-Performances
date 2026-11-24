"""
Tamper-evident audit log.

Every event is appended to a per-scope hash chain (scope = tenant id, or "platform"):
    hash = SHA-256( canonical_json(event without hash fields) )   and the event embeds prev_hash.
Editing or deleting a record in the middle breaks every later hash and is found by `verify_chain`.
Gaps in the sequence are found too. Writers never update or delete; a unique index on (scope, seq)
makes concurrent appends collide and retry rather than fork the chain.

LIMITS (stated plainly): an attacker with full database write access can recompute the whole chain,
and can delete records from the END of the chain without leaving a visible break. Detecting that
needs the head (`seq`, `hash`) to be copied somewhere the attacker cannot write (see `head`, the
Super Admin checkpoint endpoint, and the recommendation to use a MongoDB role without update/delete
rights on the audit collections). This is tamper-EVIDENCE, not immutability.
"""
import hashlib
import json
import re
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, Optional

from pymongo.errors import DuplicateKeyError

_FORBIDDEN_KEY = re.compile(r"(pass(word)?|secret|token|authorization|api[_-]?key|private)", re.I)
_HASH_FIELDS = ("hash",)
MAX_RETRIES = 12


def _clean(value: Any) -> Any:
    """Drops secret-looking keys and normalises values so the hash is stable across a database round trip."""
    if isinstance(value, dict):
        return {k: _clean(v) for k, v in value.items() if not _FORBIDDEN_KEY.search(str(k))}
    if isinstance(value, (list, tuple)):
        return [_clean(v) for v in value]
    if isinstance(value, datetime):
        return _norm_dt(value)
    return value


def _norm_dt(dt: datetime) -> datetime:
    if dt.tzinfo is not None:
        dt = dt.astimezone(timezone.utc).replace(tzinfo=None)
    return dt.replace(microsecond=(dt.microsecond // 1000) * 1000)  # MongoDB stores milliseconds


def _canonical(doc: Dict[str, Any]) -> bytes:
    body = {k: v for k, v in doc.items() if k not in _HASH_FIELDS and k != "_id"}
    return json.dumps(body, sort_keys=True, separators=(",", ":"), default=lambda o: o.isoformat() if isinstance(o, datetime) else str(o)).encode("utf-8")


def compute_hash(doc: Dict[str, Any]) -> str:
    return hashlib.sha256(_canonical(doc)).hexdigest()


async def append(db, collection: str, event: Dict[str, Any]) -> Dict[str, Any]:
    """Appends an event to its scope's chain. Returns the stored document."""
    coll = db[collection]
    scope = str(event.get("tenant_id") or "platform")
    doc = _clean(dict(event))
    doc.setdefault("log_id", f"aud-{uuid.uuid4().hex[:12]}")
    doc["created_at"] = _norm_dt(doc.get("created_at") or datetime.now(timezone.utc))
    doc["scope"] = scope

    for _ in range(MAX_RETRIES):
        last = await coll.find({"scope": scope, "seq": {"$exists": True}}).sort("seq", -1).limit(1).to_list(1)
        doc["seq"] = (last[0]["seq"] + 1) if last else 1
        doc["prev_hash"] = last[0]["hash"] if last else "0" * 64
        doc["hash"] = compute_hash(doc)
        try:
            await coll.insert_one(dict(doc))
            return doc
        except DuplicateKeyError:
            continue  # another writer took this sequence number; recompute on top of it
    raise RuntimeError("audit chain contention: could not append")


async def verify_chain(db, collection: str, scope: str, expected_head: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    """Walks the whole chain. `expected_head` ({'seq','hash'}) from an external checkpoint also detects tail truncation."""
    checked, prev, expected_seq = 0, None, None
    legacy = await db[collection].count_documents({"scope": {"$exists": False}, "tenant_id": None if scope == "platform" else scope})
    problems = []
    last_seq, last_hash = 0, "0" * 64
    async for ev in db[collection].find({"scope": scope, "seq": {"$exists": True}}).sort("seq", 1):
        checked += 1
        if expected_seq is None:
            expected_seq, prev = ev["seq"], "0" * 64
            if ev["seq"] != 1:
                problems.append({"seq": ev["seq"], "problem": "chain does not start at 1 (records removed from the start)"})
        if ev["seq"] != expected_seq:
            problems.append({"seq": expected_seq, "problem": "missing record(s)"})
            expected_seq = ev["seq"]
        if ev.get("prev_hash") != prev:
            problems.append({"seq": ev["seq"], "problem": "previous-hash link broken"})
        if compute_hash(ev) != ev.get("hash"):
            problems.append({"seq": ev["seq"], "problem": "record content was modified"})
        prev, expected_seq = ev.get("hash"), ev["seq"] + 1
        last_seq, last_hash = ev["seq"], ev.get("hash")
    if expected_head is not None and (last_seq < expected_head.get("seq", 0) or (last_seq == expected_head.get("seq") and last_hash != expected_head.get("hash"))):
        problems.append({"seq": expected_head.get("seq"), "problem": "head differs from the external checkpoint (tail removed or rewritten)"})
    return {
        "scope": scope, "collection": collection, "ok": not problems, "checked": checked,
        "head": {"seq": last_seq, "hash": last_hash}, "problems": problems[:50],
        "unchained_legacy_records": legacy,
    }


async def head(db, collection: str, scope: str) -> Dict[str, Any]:
    last = await db[collection].find({"scope": scope, "seq": {"$exists": True}}).sort("seq", -1).limit(1).to_list(1)
    return {"scope": scope, "seq": last[0]["seq"] if last else 0, "hash": last[0]["hash"] if last else "0" * 64}
