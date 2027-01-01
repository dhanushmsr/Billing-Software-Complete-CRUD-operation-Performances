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
    must_change_password: bool = False
    mfa_enrollment_required: bool = False
    refresh_token: Optional[str] = None
    session_id: Optional[str] = None
    expires_in: int = 0


class MfaChallengeResponse(BaseModel):
    mfa_required: bool = True
    mfa_token: str


class RefreshRequest(BaseModel):
    refresh_token: str = Field(..., min_length=20, max_length=200)


class MfaLoginRequest(BaseModel):
    mfa_token: str
    code: Optional[str] = Field(None, max_length=12)
    recovery_code: Optional[str] = Field(None, max_length=20)


class MfaPasswordRequest(BaseModel):
    password: str = Field(..., min_length=1, max_length=256)


class MfaCodeRequest(BaseModel):
    code: str = Field(..., min_length=6, max_length=12)


class MfaDisableRequest(BaseModel):
    password: str = Field(..., min_length=1, max_length=256)
    code: str = Field(..., min_length=6, max_length=12)


class ForgotPasswordRequest(BaseModel):
    email: str = Field(..., min_length=3, max_length=254)


class ResetPasswordRequest(BaseModel):
    token: str = Field(..., min_length=20, max_length=200)
    new_password: str = Field(..., min_length=1, max_length=256)


class ChangePasswordRequest(BaseModel):
    current_password: str = Field(..., min_length=1, max_length=256)
    new_password: str = Field(..., min_length=1, max_length=256)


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


class PendingRegistrationResponse(BaseModel):
    status: str = "PENDING_APPROVAL"
    requires_approval: bool = True
    message: str
    tenant_id: str
    user_id: str
    email: str
    business_name: str
    plan_id: str = "basic"


class OfflineDownloadRequest(BaseModel):
    business_name: str = Field(..., min_length=2, max_length=120)
    email: str = Field(..., min_length=3)
    phone: str = Field(..., min_length=7, max_length=20)
