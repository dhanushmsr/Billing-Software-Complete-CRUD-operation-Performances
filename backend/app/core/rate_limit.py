"""
Per-client-IP sliding-window rate limiting for unauthenticated/abusable endpoints.

State is in process memory: it is correct for a single instance (the current Render deployment) and
resets on restart. With multiple instances, move the counters to a shared store (e.g. Redis or a
Mongo TTL collection); the interface below stays the same.
"""
import time
from collections import defaultdict, deque
from typing import Callable, Deque, Dict, Tuple

from fastapi import HTTPException, Request, status

from app.core.config import settings

_hits: Dict[Tuple[str, str], Deque[float]] = defaultdict(deque)


def client_ip(request: Request) -> str:
    """
    Real client address. Behind a proxy the left-most X-Forwarded-For entry is attacker-controlled,
    so with TRUSTED_PROXY_HOPS=n we take the n-th entry from the RIGHT (the one our own proxy appended).
    With 0 hops X-Forwarded-For is ignored entirely.
    """
    hops = settings.TRUSTED_PROXY_HOPS
    if hops > 0:
        parts = [p.strip() for p in request.headers.get("x-forwarded-for", "").split(",") if p.strip()]
        if len(parts) >= hops:
            return parts[-hops]
    return request.client.host if request.client else "unknown"


def reset_rate_limits() -> None:
    _hits.clear()


def rate_limit(bucket: str, limit: int, window_seconds: int) -> Callable:
    async def dependency(request: Request) -> None:
        if not settings.RATE_LIMIT_ENABLED:
            return
        key = (bucket, client_ip(request))
        now = time.monotonic()
        q = _hits[key]
        while q and now - q[0] > window_seconds:
            q.popleft()
        if len(q) >= limit:
            retry = max(1, int(window_seconds - (now - q[0])))
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail="Too many requests. Please wait and try again.",
                headers={"Retry-After": str(retry)},
            )
        q.append(now)
        if len(_hits) > 50_000:  # bound memory under address-spraying
            for k in [k for k, v in _hits.items() if not v or now - v[-1] > window_seconds][:10_000]:
                _hits.pop(k, None)

    return dependency
