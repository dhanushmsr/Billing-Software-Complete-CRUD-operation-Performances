from typing import List, Optional, Dict, Any
from datetime import datetime
from pydantic import BaseModel, Field


class FeatureItem(BaseModel):
    feature_id: str = Field(..., min_length=2, max_length=80)
    name: str = Field(..., min_length=2, max_length=120)
    description: str = Field("", max_length=300)
    module: str = Field("core", max_length=50)
    is_enabled: bool = True
    default_plans: List[str] = []


class FeatureUpdate(BaseModel):
    name: Optional[str] = None
    description: Optional[str] = None
    module: Optional[str] = None
    is_enabled: Optional[bool] = None
    default_plans: Optional[List[str]] = None


class CustomerOverrideRequest(BaseModel):
    feature_id: str = Field(..., min_length=2, max_length=80)
    is_enabled: bool = True
    custom_limit: Optional[int] = None
    expires_at: Optional[datetime] = None
    reason: Optional[str] = "Super Admin Administrative Grant"


class CustomerOverrideResponse(BaseModel):
    override_id: str
    tenant_id: str
    feature_id: str
    is_enabled: bool
    custom_limit: Optional[int] = None
    expires_at: Optional[datetime] = None
    reason: str
    created_at: datetime
    updated_at: datetime
