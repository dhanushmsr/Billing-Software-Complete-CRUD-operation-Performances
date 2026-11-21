from typing import Optional, List, Dict, Any
from datetime import datetime
from pydantic import BaseModel, Field


class BranchModel(BaseModel):
    branch_id: str
    name: str
    address: Optional[str] = ""
    phone: Optional[str] = ""
    is_main: bool = False


class TenantUpdate(BaseModel):
    business_name: Optional[str] = None
    legal_name: Optional[str] = None
    address: Optional[str] = None
    phone: Optional[str] = None
    tax_id: Optional[str] = None
    industry_type: Optional[str] = None
    currency_code: Optional[str] = None
    currency_symbol: Optional[str] = None
    invoice_template: Optional[Dict[str, Any]] = None


class TenantResponse(BaseModel):
    tenant_id: str
    business_name: str
    legal_name: Optional[str] = ""
    email: str
    phone: Optional[str] = ""
    address: Optional[str] = ""
    tax_id: Optional[str] = ""
    industry_type: str = "general"
    currency_code: str = "INR"
    currency_symbol: str = "₹"
    status: str = "ACTIVE"
    branches: List[BranchModel] = []
    plan_id: str
    created_at: datetime
