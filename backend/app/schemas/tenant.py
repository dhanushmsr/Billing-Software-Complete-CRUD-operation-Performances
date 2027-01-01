from typing import Optional, List, Dict, Any
from datetime import datetime
import json
import re
from typing import Literal
from pydantic import BaseModel, ConfigDict, Field, field_validator


class BranchModel(BaseModel):
    branch_id: str
    name: str
    address: Optional[str] = ""
    phone: Optional[str] = ""
    is_main: bool = False


def _no_operators(obj, depth=0):
    if depth > 4:
        raise ValueError("nested too deeply")
    if isinstance(obj, dict):
        for k, v in obj.items():
            if not isinstance(k, str) or k.startswith("$") or "." in k:
                raise ValueError("keys may not start with '$' or contain '.'")
            _no_operators(v, depth + 1)
    elif isinstance(obj, list):
        for v in obj[:200]:
            _no_operators(v, depth + 1)


class TenantUpdate(BaseModel):
    business_name: Optional[str] = Field(None, min_length=1, max_length=120)
    legal_name: Optional[str] = Field(None, max_length=160)
    logo_url: Optional[str] = Field(None, max_length=500)
    address: Optional[str] = Field(None, max_length=500)
    phone: Optional[str] = Field(None, max_length=30)
    email: Optional[str] = Field(None, max_length=254, pattern=r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
    website: Optional[str] = Field(None, max_length=200)
    tax_id: Optional[str] = Field(None, max_length=30)
    industry_type: Optional[str] = Field(None, max_length=40, pattern=r"^[a-z0-9_\-]+$")
    currency_code: Optional[str] = Field(None, pattern=r"^[A-Z]{3}$")
    currency_symbol: Optional[str] = Field(None, max_length=5)
    date_format: Optional[str] = Field(None, max_length=20)
    timezone: Optional[str] = Field(None, max_length=60, pattern=r"^[A-Za-z_]+(/[A-Za-z_\-+0-9]+){0,2}$")
    language: Optional[str] = Field(None, max_length=10, pattern=r"^[a-z]{2,3}(-[A-Za-z]{2,4})?$")
    invoice_template: Optional[Dict[str, Any]] = None

    @field_validator("logo_url", "website")
    @classmethod
    def _https_only(cls, v):
        if v and not v.lower().startswith("https://"):
            raise ValueError("must be an https:// URL")
        return v

    @field_validator("invoice_template")
    @classmethod
    def _tpl(cls, v):
        if v is not None:
            if len(json.dumps(v)) > 8000:
                raise ValueError("too large")
            _no_operators(v)
        return v


class InventorySettings(BaseModel):
    model_config = ConfigDict(extra="ignore")
    tracking_mode: Optional[Literal["ENABLED", "DISABLED", "SELECTIVE"]] = None
    allow_negative_stock: Optional[bool] = None
    low_stock_threshold: Optional[int] = Field(None, ge=0, le=10**9)
    auto_out_of_stock: Optional[bool] = None
    low_stock_alerts: Optional[bool] = None
    purchase_based_updates: Optional[bool] = None
    return_based_restoration: Optional[bool] = None

    @field_validator("tracking_mode", mode="before")
    @classmethod
    def _up(cls, v):
        return v.upper() if isinstance(v, str) else v


class BillingSettings(BaseModel):
    model_config = ConfigDict(extra="ignore")
    invoice_prefix: Optional[str] = Field(None, pattern=r"^[A-Z0-9\-]{1,10}$")
    invoice_sequence_start: Optional[int] = Field(None, ge=1, le=10**9)
    tax_inclusive_default: Optional[bool] = None
    allow_cash_discount: Optional[bool] = None
    max_cash_discount_percent: Optional[int] = Field(None, ge=0, le=100)
    payment_methods: Optional[List[Literal["CASH", "UPI", "CARD", "BANK_TRANSFER", "CREDIT"]]] = Field(None, max_length=10)
    grace_period_minutes: Optional[int] = Field(None, ge=0, le=10080)
    require_approval_to_edit_finalized: Optional[bool] = None
    allow_cancellation_void: Optional[bool] = None
    return_policy_days: Optional[int] = Field(None, ge=0, le=3650)
    default_payment_terms: Optional[str] = Field(None, max_length=300)


class InvoiceSettings(BaseModel):
    model_config = ConfigDict(extra="ignore")
    active_template_id: Optional[str] = Field(None, max_length=64, pattern=r"^[A-Za-z0-9_\-]+$")
    show_qr: Optional[bool] = None
    show_barcode: Optional[bool] = None
    paper_size: Optional[Literal["A4", "A5", "THERMAL_58MM", "THERMAL_80MM", "CUSTOM"]] = None
    terms_and_conditions: Optional[str] = Field(None, max_length=1000)


class SecuritySettings(BaseModel):
    model_config = ConfigDict(extra="ignore")
    max_active_devices: Optional[int] = Field(None, ge=1, le=1000)
    session_timeout_minutes: Optional[int] = Field(None, ge=5, le=10080)


class SettingsUpdate(BaseModel):
    """Only these sections and keys can be stored. Unknown keys are dropped, never written."""
    model_config = ConfigDict(extra="ignore")
    inventory_settings: Optional[InventorySettings] = None
    billing_settings: Optional[BillingSettings] = None
    invoice_settings: Optional[InvoiceSettings] = None
    security_settings: Optional[SecuritySettings] = None


class TenantResponse(BaseModel):
    tenant_id: str
    business_name: str
    legal_name: Optional[str] = ""
    logo_url: Optional[str] = ""
    email: str
    phone: Optional[str] = ""
    website: Optional[str] = ""
    address: Optional[str] = ""
    tax_id: Optional[str] = ""
    industry_type: str = "general"
    currency_code: str = "INR"
    currency_symbol: str = "₹"
    date_format: str = "DD/MM/YYYY"
    timezone: str = "Asia/Kolkata"
    language: str = "en"
    status: str = "ACTIVE"
    rejection_reason: Optional[str] = ""
    branches: List[BranchModel] = []
    plan_id: str
    created_at: datetime


class SuperAdminVendorCreate(BaseModel):
    business_name: str = Field(..., min_length=1, max_length=120)
    legal_name: Optional[str] = Field(None, max_length=160)
    owner_name: str = Field(..., min_length=1, max_length=100)
    email: str = Field(..., max_length=254, pattern=r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
    password: Optional[str] = Field(None, min_length=8, max_length=128)
    phone: Optional[str] = Field("", max_length=30)
    address: Optional[str] = Field("", max_length=500)
    tax_id: Optional[str] = Field("", max_length=30)
    industry_type: str = Field("general", max_length=40, pattern=r"^[a-z0-9_\-]+$")
    plan_id: str = Field("basic", min_length=1, max_length=64)
    status: Literal["ACTIVE", "INACTIVE", "SUSPENDED", "TRIAL", "PENDING_APPROVAL", "REJECTED"] = "ACTIVE"
    require_change_on_login: bool = False


class SuperAdminVendorUpdate(TenantUpdate):
    plan_id: Optional[str] = Field(None, min_length=1, max_length=64)
    status: Optional[Literal["ACTIVE", "INACTIVE", "SUSPENDED", "TRIAL", "PENDING_APPROVAL", "REJECTED"]] = None


class VendorRejectRequest(BaseModel):
    reason: Optional[str] = Field("", max_length=500)


class SuperAdminPasswordResetRequest(BaseModel):
    user_id: Optional[str] = None
    new_password: Optional[str] = Field(None, min_length=8, max_length=128)
    require_change_on_login: bool = False


class SuperAdminVendorUserUpdate(BaseModel):
    full_name: Optional[str] = Field(None, min_length=2, max_length=100)
    email: Optional[str] = Field(None, max_length=254, pattern=r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
    is_active: Optional[bool] = None

