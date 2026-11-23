from typing import List, Optional, Dict, Any
from datetime import datetime
from pydantic import BaseModel, Field


class InvoiceComponent(BaseModel):
    id: str = Field(..., description="Unique component identifier, e.g. business_header, qr_code")
    name: str = Field(..., description="Human readable label")
    enabled: bool = True
    order: int = Field(0, description="Display order sequence")
    settings: Dict[str, Any] = Field(default_factory=dict, description="Component-specific configuration")


class InvoiceStyling(BaseModel):
    font_family: str = "Roboto"
    primary_color: str = "#1A365D"
    text_color: str = "#2D3748"
    font_size_scale: float = Field(1.0, ge=0.5, le=2.0)
    margin_top_mm: int = Field(5, ge=0, le=50)
    margin_bottom_mm: int = Field(5, ge=0, le=50)
    margin_left_mm: int = Field(5, ge=0, le=50)
    margin_right_mm: int = Field(5, ge=0, le=50)


class InvoiceTemplateCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=100)
    paper_size: str = Field("THERMAL_80MM", description="A4, A5, THERMAL_58MM, THERMAL_80MM")
    is_default: bool = False
    components: List[InvoiceComponent] = Field(default_factory=list)
    styling: InvoiceStyling = Field(default_factory=InvoiceStyling)
    custom_css: Optional[str] = ""


class InvoiceTemplateUpdate(BaseModel):
    name: Optional[str] = None
    paper_size: Optional[str] = None
    is_default: Optional[bool] = None
    components: Optional[List[InvoiceComponent]] = None
    styling: Optional[InvoiceStyling] = None
    custom_css: Optional[str] = None


class InvoiceTemplateResponse(BaseModel):
    template_id: str
    tenant_id: str
    name: str
    paper_size: str
    is_default: bool
    components: List[InvoiceComponent]
    styling: InvoiceStyling
    custom_css: Optional[str] = ""
    created_at: datetime
    updated_at: datetime
