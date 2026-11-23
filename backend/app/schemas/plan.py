from typing import List, Optional
from datetime import datetime
from pydantic import BaseModel, Field


class PlanCreate(BaseModel):
    plan_id: str = Field(..., min_length=2, max_length=50)
    name: str = Field(..., min_length=2, max_length=100)
    description: Optional[str] = ""
    price_cents: int = Field(..., ge=0, description="Price in integer cents")
    billing_cycle: str = Field("monthly", description="monthly or annual")
    max_managers: int = Field(..., ge=1, description="Max manager accounts allowed under vendor")
    max_branches: int = Field(1, ge=1)
    max_products: int = Field(1000, ge=0, description="0 indicates unlimited")
    max_devices: int = Field(5, ge=1)
    max_invoices_per_month: int = Field(0, ge=0, description="0 indicates unlimited")
    storage_mb: int = Field(1000, ge=100)
    features: List[str] = []
    is_active: bool = True


class PlanUpdate(BaseModel):
    name: Optional[str] = None
    description: Optional[str] = None
    price_cents: Optional[int] = None
    billing_cycle: Optional[str] = None
    max_managers: Optional[int] = None
    max_branches: Optional[int] = None
    max_products: Optional[int] = None
    max_devices: Optional[int] = None
    max_invoices_per_month: Optional[int] = None
    storage_mb: Optional[int] = None
    features: Optional[List[str]] = None
    is_active: Optional[bool] = None


class PlanResponse(BaseModel):
    plan_id: str
    name: str
    description: Optional[str] = ""
    price_cents: int
    billing_cycle: str
    max_managers: int
    max_branches: int
    max_products: int = 1000
    max_devices: int = 5
    max_invoices_per_month: int = 0
    storage_mb: int = 1000
    features: List[str] = []
    is_active: bool
    created_at: datetime
