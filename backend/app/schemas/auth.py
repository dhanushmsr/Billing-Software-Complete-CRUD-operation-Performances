from typing import Optional, List
from pydantic import BaseModel, EmailStr, Field


class LoginRequest(BaseModel):
    email: str = Field(..., description="Email address or username", min_length=1)
    password: str = Field(..., min_length=1)


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    user_id: str
    email: str
    full_name: str
    role: str
    tenant_id: Optional[str] = None
    permissions: List[str] = []


class RegisterVendorRequest(BaseModel):
    business_name: str = Field(..., min_length=2, max_length=120)
    legal_name: Optional[str] = ""
    email: EmailStr
    password: str = Field(..., min_length=8)
    owner_name: str = Field(..., min_length=2, max_length=100)
    phone: Optional[str] = ""
    tax_id: Optional[str] = ""  # GSTIN / VAT
    industry_type: Optional[str] = "general"
    plan_id: Optional[str] = "basic"


class OfflineDownloadRequest(BaseModel):
    business_name: str = Field(..., min_length=2, max_length=120)
    email: str = Field(..., min_length=3)
    phone: str = Field(..., min_length=7, max_length=20)
