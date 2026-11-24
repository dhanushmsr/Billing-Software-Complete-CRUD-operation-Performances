"""
Breached-password screening via the Have I Been Pwned range API (k-anonymity).
Only the first 5 hex characters of the password's SHA-1 are sent; the password never leaves the server
and the full hash is compared locally. Fails OPEN (returns False) if the service is unreachable, so an
outage cannot block sign-ups or password changes.
"""
import hashlib
import logging

import httpx

from app.core.config import settings

logger = logging.getLogger("app.pwned")


async def is_breached(password: str) -> bool:
    if not settings.BREACHED_PASSWORD_CHECK:
        return False
    digest = hashlib.sha1(password.encode("utf-8"), usedforsecurity=False).hexdigest().upper()  # HIBP range API protocol requires SHA-1
    prefix, suffix = digest[:5], digest[5:]
    try:
        async with httpx.AsyncClient(timeout=2.5) as client:
            r = await client.get(
                f"https://api.pwnedpasswords.com/range/{prefix}",
                headers={"Add-Padding": "true", "User-Agent": "billing-platform-password-check"},
            )
        if r.status_code != 200:
            return False
        for line in r.text.splitlines():
            h, _, count = line.partition(":")
            if h.strip() == suffix and count.strip() not in ("", "0"):
                return True
        return False
    except Exception as exc:
        logger.warning("Breached-password check unavailable: %s", type(exc).__name__)
        return False
