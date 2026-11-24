"""
Administrative commands. Run from the backend directory with production env vars set:

  python -m app.cli bootstrap-super-admin     one-time Super Admin creation
  python -m app.cli reset-password EMAIL      set a new temporary password (forces change at login)
  python -m app.cli generate-license-keypair  create an Ed25519 keypair for offline licensing
  python -m app.cli reset-mfa EMAIL           remove MFA + end sessions (lost authenticator AND recovery codes)
  python -m app.cli generate-data-key         create a 32-byte key for DATA_KEYRING
  python -m app.cli generate-blind-key        create the DATA_BLIND_INDEX_KEY (separate secret)
  python -m app.cli encrypt-existing          encrypt customer PII on invoices created before field encryption

Passwords are read from a hidden prompt (or BOOTSTRAP_SUPER_ADMIN_PASSWORD / ADMIN_NEW_PASSWORD
for automation) and are never printed or logged.
"""
import argparse
import asyncio
import getpass
import os
import sys
from app.services.audit import append as _audit_append
from datetime import datetime, timezone

from app.core.config import settings
from app.core.security import hash_password, validate_password_strength


def _read_password(env_name: str, prompt: str) -> str:
    pw = os.environ.get(env_name) or getpass.getpass(prompt)
    return pw


async def _bootstrap(email: str, password: str) -> int:
    from app.db.mongodb import connect_to_mongo, get_database, close_mongo_connection
    from app.db.init_db import bootstrap_super_admin, BootstrapError

    await connect_to_mongo()
    try:
        db = await get_database()
        user_id = await bootstrap_super_admin(db, email, password)
        print(f"Super Admin created ({user_id}). A password change is required at first login.")
        return 0
    except BootstrapError as exc:
        print(f"Refused: {exc}", file=sys.stderr)
        return 2
    finally:
        await close_mongo_connection()


async def _reset(email: str, password: str) -> int:
    from app.db.mongodb import connect_to_mongo, get_database, close_mongo_connection

    problems = validate_password_strength(password)
    if problems:
        print("Refused: password " + "; ".join(problems), file=sys.stderr)
        return 2
    await connect_to_mongo()
    try:
        db = await get_database()
        now = datetime.now(timezone.utc)
        res = await db.users.update_one(
            {"email": email.strip().lower()},
            {"$set": {
                "hashed_password": hash_password(password),
                "must_change_password": True,
                "credentials_quarantined": False,
                "failed_login_count": 0,
                "locked_until": None,
                "last_logout_all_at": now,
                "updated_at": now,
            }},
        )
        if res.matched_count == 0:
            print("No such user.", file=sys.stderr)
            return 2
        await _audit_append(db, "audit_logs", {
            "log_id": f"aud-cli-{int(now.timestamp())}",
            "tenant_id": None, "user_id": None, "action": "PASSWORD_RESET_BY_ADMIN_CLI",
            "resource": "auth", "outcome": "success",
            "details": "Password reset through the server CLI; change required at next login.",
            "created_at": now,
        })
        print("Password reset. The user must change it at next login.")
        return 0
    finally:
        await close_mongo_connection()


async def _reset_mfa(email: str) -> int:
    from app.db.mongodb import connect_to_mongo, get_database, close_mongo_connection
    from app.services.session_service import revoke_user_sessions

    await connect_to_mongo()
    try:
        db = await get_database()
        user = await db.users.find_one({"email": email.strip().lower()})
        if not user:
            print("No such user.", file=sys.stderr)
            return 2
        now = datetime.now(timezone.utc)
        await db.users.update_one(
            {"user_id": user["user_id"]},
            {"$set": {"mfa_enabled": False, "updated_at": now},
             "$unset": {"mfa_secret": "", "mfa_pending_secret": "", "mfa_recovery_hashes": "", "mfa_last_step": ""}},
        )
        await revoke_user_sessions(db, user["user_id"], "MFA_RESET_BY_ADMIN_CLI")
        await _audit_append(db, "audit_logs", {
            "log_id": f"aud-cli-mfa-{int(now.timestamp())}", "tenant_id": user.get("tenant_id"),
            "user_id": user["user_id"], "action": "MFA_RESET_BY_ADMIN_CLI", "resource": "auth",
            "outcome": "success", "details": "MFA removed through the server CLI; sessions revoked.", "created_at": now,
        })
        print("MFA removed and all sessions revoked. Super Admin accounts must re-enroll at next login.")
        return 0
    finally:
        await close_mongo_connection()


async def _encrypt_existing() -> int:
    from app.db.mongodb import connect_to_mongo, get_database, close_mongo_connection
    from app.core import field_crypto as fc

    await connect_to_mongo()
    try:
        db = await get_database()
        done = 0
        async for inv in db.invoices.find({"$or": [{"customer_phone": {"$type": "string", "$ne": ""}},
                                                    {"customer_address": {"$type": "string", "$ne": ""}},
                                                    {"customer_tax_id": {"$type": "string", "$ne": ""}}]}):
            upd = {k: fc.enc("invoices", inv["invoice_id"], k, inv.get(k)) for k in ("customer_phone", "customer_address", "customer_tax_id") if isinstance(inv.get(k), str)}
            upd["customer_phone_idx"] = fc.blind_index("phone", inv.get("customer_phone") if isinstance(inv.get("customer_phone"), str) else "")
            await db.invoices.update_one({"_id": inv["_id"]}, {"$set": upd})
            done += 1
        print(f"Encrypted customer data on {done} invoice(s).")
        return 0
    finally:
        await close_mongo_connection()


def main() -> int:
    parser = argparse.ArgumentParser(prog="app.cli")
    sub = parser.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("bootstrap-super-admin")
    b.add_argument("--email", default=settings.BOOTSTRAP_SUPER_ADMIN_EMAIL)
    r = sub.add_parser("reset-password")
    r.add_argument("email")
    sub.add_parser("generate-license-keypair")
    sub.add_parser("generate-data-key")
    sub.add_parser("generate-blind-key")
    sub.add_parser("encrypt-existing")
    m = sub.add_parser("reset-mfa")
    m.add_argument("email")
    args = parser.parse_args()

    if args.cmd == "bootstrap-super-admin":
        if not args.email:
            print("Provide --email or BOOTSTRAP_SUPER_ADMIN_EMAIL.", file=sys.stderr)
            return 2
        pw = _read_password("BOOTSTRAP_SUPER_ADMIN_PASSWORD", "Initial Super Admin password: ")
        return asyncio.run(_bootstrap(args.email, pw))
    if args.cmd == "reset-password":
        pw = _read_password("ADMIN_NEW_PASSWORD", "New temporary password: ")
        return asyncio.run(_reset(args.email, pw))
    if args.cmd == "reset-mfa":
        return asyncio.run(_reset_mfa(args.email))
    if args.cmd == "generate-blind-key":
        from app.core.field_crypto import generate_blind_key
        print("Set as DATA_BLIND_INDEX_KEY in your secret manager (never reuse the data keys):")
        print(generate_blind_key())
        return 0
    if args.cmd == "encrypt-existing":
        return asyncio.run(_encrypt_existing())
    if args.cmd == "generate-data-key":
        from app.core.crypto import generate_kek
        print("Add to the DATA_KEYRING JSON in your secret manager, e.g. {\"kek-1\": \"<this value>\"}:")
        print(generate_kek())
        return 0
    if args.cmd == "generate-license-keypair":
        from app.services.license_service import generate_keypair
        kp = generate_keypair()
        print("PUBLIC key (safe to embed in the client build):")
        print(kp["public_key"])
        print("\nPRIVATE key (store ONLY in the server secret manager as LICENSE_SIGNING_PRIVATE_KEY):")
        print(kp["private_key"])
        return 0
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
