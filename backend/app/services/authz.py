"""Central authorization helpers shared by endpoints (permission + branch decisions)."""
from typing import Any, Dict, Optional

OWNER_ROLES = ("SUPER_ADMIN", "VENDOR_OWNER", "VENDOR_ADMIN", "OWNER")


def user_has_permission(user: Dict[str, Any], permission: str) -> bool:
    """
    Same rules as `deps.require_permission`, as a pure function:
    owners always pass; an explicit per-user override wins; otherwise the user's permission list
    (with '*' and 'module:*' wildcards) decides.
    """
    if user.get("role") in OWNER_ROLES:
        return True
    overrides = user.get("permission_overrides") or {}
    if permission in overrides and overrides[permission] in (True, False):
        return overrides[permission] is True
    perms = user.get("permissions") or []
    prefix = permission.split(":")[0] + ":*" if ":" in permission else ""
    return "*" in perms or permission in perms or bool(prefix and prefix in perms)


def allowed_branch_ids(user: Dict[str, Any]) -> Optional[list]:
    """
    None  -> unrestricted (owners, or staff with no branch assignment).
    list  -> the only branches this user may touch.
    Staff with an empty assignment are treated as unrestricted for backward compatibility with
    accounts created before branch assignment existed; assign branches to restrict them.
    """
    if user.get("role") in OWNER_ROLES:
        return None
    branches = user.get("branch_ids") or []
    return list(branches) if branches else None


def branch_allowed(user: Dict[str, Any], branch_id: Optional[str]) -> bool:
    allowed = allowed_branch_ids(user)
    if allowed is None:
        return True
    return bool(branch_id) and branch_id in allowed
