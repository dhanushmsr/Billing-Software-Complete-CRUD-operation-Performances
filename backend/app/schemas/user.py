from typing import Optional, List
from datetime import datetime
from pydantic import BaseModel, EmailStr, Field


class UserCreate(BaseModel):
    email: EmailStr
    full_name: str = Field(..., min_length=2, max_length=100)
    password: str = Field(..., min_length=8)
    role: str = Field("MANAGER", description="MANAGER or CASHIER")
    branch_ids: List[str] = []
    permissions: List[str] = []


class UserUpdate(BaseModel):
    full_name: Optional[str] = None
    role: Optional[str] = None
    branch_ids: Optional[List[str]] = None
    permissions: Optional[List[str]] = None
    is_active: Optional[bool] = None
    password: Optional[str] = None


class UserResponse(BaseModel):
    user_id: str
    tenant_id: Optional[str] = None
    email: str
    full_name: str
    role: str
    branch_ids: List[str] = []
    permissions: List[str] = []
    is_active: bool
    created_at: datetime
