import hmac
import hashlib
import uuid
from typing import Dict, Any, Optional
from datetime import datetime, timezone
from app.core.config import settings


class LicenseService:
    """
    Cryptographic Offline License Generation and Verification Engine.
    Enforces hardware machine binding so an activation key is strictly
    one-time usable for that specific customer's machine.
    """

    @staticmethod
    def normalize_machine_id(machine_fingerprint: str) -> str:
        """Strips whitespace, hyphens, and converts to uppercase."""
        return machine_fingerprint.replace("MCH-", "").replace("-", "").strip().upper()

    @staticmethod
    def generate_license_key(machine_fingerprint: str) -> str:
        """
        Computes cryptographically signed 16-character license key
        bound to the machine fingerprint using HMAC-SHA256.
        Format: SBILL-XXXX-YYYY-ZZZZ-WWWW
        """
        normalized_mch = LicenseService.normalize_machine_id(machine_fingerprint)
        secret_bytes = settings.LICENSE_MASTER_SECRET.encode("utf-8")
        payload_bytes = normalized_mch.encode("utf-8")

        digest = hmac.new(secret_bytes, payload_bytes, hashlib.sha256).hexdigest().upper()
        chunk = digest[:16]

        return f"SBILL-{chunk[0:4]}-{chunk[4:8]}-{chunk[8:12]}-{chunk[12:16]}"

    @staticmethod
    def verify_license_key(license_key: str, machine_fingerprint: str) -> bool:
        """
        Validates license key against machine fingerprint using constant-time comparison.
        """
        expected_key = LicenseService.generate_license_key(machine_fingerprint)
        clean_provided = license_key.strip().upper()
        return hmac.compare_digest(expected_key, clean_provided)


license_service = LicenseService()
