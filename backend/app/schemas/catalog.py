from typing import Optional, Dict, Any, List, Literal
from datetime import datetime
from pydantic import BaseModel, Field


class CategoryCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=100)
    description: Optional[str] = ""


class CategoryResponse(BaseModel):
    category_id: str
    tenant_id: str
    name: str
    description: Optional[str] = ""
    created_at: datetime


class ProductCreate(BaseModel):
    category_id: Optional[str] = ""
    sku: str = Field(..., min_length=1, max_length=80)
    barcode: Optional[str] = ""
    name_en: str = Field(..., min_length=1, max_length=200)
    name_secondary: Optional[str] = ""
    unit: str = Field("PCS", max_length=20)
    unit_price_cents: int = Field(..., ge=0, le=10**11, description="Price in integer cents")
    purchase_price_cents: int = Field(0, ge=0)
    tax_rate_basis_points: int = Field(0, ge=0, description="1800 represents 18.00%")
    tax_inclusive: bool = True
    stock_quantity: int = Field(0, ge=0, le=1_000_000_000, description="Initial stock")
    min_stock_alert: int = Field(10, ge=0)
    image_url: Optional[str] = Field("", max_length=700_000)
    industry_attributes: Optional[Dict[str, Any]] = None


class ProductUpdate(BaseModel):
    category_id: Optional[str] = None
    barcode: Optional[str] = None
    name_en: Optional[str] = None
    name_secondary: Optional[str] = None
    unit: Optional[str] = None
    unit_price_cents: Optional[int] = Field(None, ge=0, le=10**11)
    purchase_price_cents: Optional[int] = Field(None, ge=0, le=10**11)
    tax_rate_basis_points: Optional[int] = Field(None, ge=0, le=10000)
    tax_inclusive: Optional[bool] = None
    min_stock_alert: Optional[int] = Field(None, ge=0, le=10**9)
    is_active: Optional[bool] = None
    image_url: Optional[str] = Field(None, max_length=700_000)
    industry_attributes: Optional[Dict[str, Any]] = None


class ProductResponse(BaseModel):
    product_id: str
    tenant_id: str
    category_id: Optional[str] = ""
    sku: str
    barcode: Optional[str] = ""
    name_en: str
    name_secondary: Optional[str] = ""
    unit: str
    unit_price_cents: int
    purchase_price_cents: int
    tax_rate_basis_points: int
    tax_inclusive: bool
    stock_quantity: int
    min_stock_alert: int
    is_active: bool
    image_url: Optional[str] = ""
    industry_attributes: Dict[str, Any] = {}
    created_at: datetime
    updated_at: datetime


class ProductBulkRequest(BaseModel):
    products: List[ProductCreate] = Field(..., min_length=1, max_length=500)
    duplicate_strategy: Literal["skip", "update", "reject"] = "skip"
    dry_run: bool = False
