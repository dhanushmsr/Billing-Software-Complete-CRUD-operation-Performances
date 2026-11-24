import re
from datetime import datetime
from typing import Any, Dict, List, Literal, Optional

from pydantic import BaseModel, Field, field_validator, model_validator

# The only building blocks a template may use. Anything else is rejected, so a template can never
# carry arbitrary HTML, scripts or stylesheets: the renderer draws these known components itself.
COMPONENT_IDS = {
    "business_header", "logo", "invoice_title", "invoice_meta", "customer_info", "items_table", "subtotal",
    "tax_summary", "discount", "totals_summary", "payment_details", "paid_amount", "balance", "qr_code",
    "barcode", "terms", "footer", "signature",
}
_CUSTOM_TEXT = re.compile(r"^custom_text(_\d{1,3})?$")
_KEY = re.compile(r"^[a-z][a-z0-9_]{0,39}$")
_HEX = re.compile(r"^#[0-9A-Fa-f]{6}$")
_UPI = re.compile(r"^[A-Za-z0-9._\-]{2,64}@[A-Za-z]{2,32}$")
_BAD_TEXT = re.compile(r"(<|>|javascript:|data:text/html|\bon[a-z]+\s*=|expression\s*\(|url\s*\()", re.I)
_URL_KEYS = ("url", "link", "logo_url", "image")
FONTS = ("Roboto", "Helvetica", "Times", "Courier", "NotoSans", "OpenSans")
COLUMN_KEYS = {"index", "sku", "name", "barcode", "quantity", "unit", "unit_price", "discount", "tax", "total"}


def _clean_value(key: str, v: Any, depth: int = 0):
    if depth > 2:
        raise ValueError("settings nested too deeply")
    if isinstance(v, bool) or v is None:
        return v
    if isinstance(v, (int, float)):
        if abs(v) > 100000:
            raise ValueError(f"'{key}' is out of range")
        return v
    if isinstance(v, str):
        if len(v) > 500:
            raise ValueError(f"'{key}' is too long")
        if any(key.endswith(k) for k in _URL_KEYS):
            if v and not v.lower().startswith("https://"):
                raise ValueError(f"'{key}' must be an https:// URL")
        if key == "upi_vpa" and v and not _UPI.match(v):
            raise ValueError("upi_vpa is not a valid UPI address")
        if _BAD_TEXT.search(v):
            raise ValueError(f"'{key}' contains disallowed markup")
        return v
    if isinstance(v, list):
        if len(v) > 20:
            raise ValueError(f"'{key}' has too many entries")
        return [_clean_value(key, x, depth + 1) for x in v]
    if isinstance(v, dict):
        if key == "columns" and not set(v) <= COLUMN_KEYS:
            raise ValueError("unknown table column")
        out = {}
        for k, x in v.items():
            if not isinstance(k, str) or not _KEY.match(k):
                raise ValueError("invalid setting name")
            out[k] = _clean_value(k, x, depth + 1)
        return out
    raise ValueError(f"unsupported value for '{key}'")


class InvoiceComponent(BaseModel):
    id: str = Field(..., max_length=40, description="Component identifier from the supported set")
    name: str = Field(..., min_length=1, max_length=60, description="Human readable label")
    enabled: bool = True
    order: int = Field(0, ge=0, le=100, description="Display order sequence")
    settings: Dict[str, Any] = Field(default_factory=dict, description="Validated component-specific configuration")

    @field_validator("id")
    @classmethod
    def _id(cls, v):
        if v not in COMPONENT_IDS and not _CUSTOM_TEXT.match(v):
            raise ValueError(f"unknown component '{v[:30]}'")
        return v

    @field_validator("name")
    @classmethod
    def _name(cls, v):
        if _BAD_TEXT.search(v):
            raise ValueError("name contains disallowed markup")
        return v

    @field_validator("settings")
    @classmethod
    def _settings(cls, v):
        if len(v) > 40:
            raise ValueError("too many settings")
        return _clean_value("settings", v)  # type: ignore[return-value]


class InvoiceStyling(BaseModel):
    font_family: Literal["Roboto", "Helvetica", "Times", "Courier", "NotoSans", "OpenSans"] = "Roboto"
    primary_color: str = "#1A365D"
    text_color: str = "#2D3748"
    font_size_scale: float = Field(1.0, ge=0.5, le=2.0)
    margin_top_mm: int = Field(5, ge=0, le=50)
    margin_bottom_mm: int = Field(5, ge=0, le=50)
    margin_left_mm: int = Field(5, ge=0, le=50)
    margin_right_mm: int = Field(5, ge=0, le=50)

    @field_validator("primary_color", "text_color")
    @classmethod
    def _color(cls, v):
        if not _HEX.match(v):
            raise ValueError("colors must be #RRGGBB")
        return v


def _check_components(components: List[InvoiceComponent]) -> List[InvoiceComponent]:
    if len(components) > 40:
        raise ValueError("too many components")
    ids = [c.id for c in components]
    if len(set(ids)) != len(ids):
        raise ValueError("each component may appear once (use custom_text_1, custom_text_2 for several texts)")
    return components


PaperSize = Literal["A4", "A5", "THERMAL_58MM", "THERMAL_80MM", "CUSTOM"]


class InvoiceTemplateCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=100)
    paper_size: PaperSize = "THERMAL_80MM"
    custom_width_mm: Optional[int] = Field(None, ge=40, le=500)
    custom_height_mm: Optional[int] = Field(None, ge=40, le=2000)
    is_default: bool = False
    components: List[InvoiceComponent] = Field(default_factory=list)
    styling: InvoiceStyling = Field(default_factory=InvoiceStyling)
    # Raw CSS is not supported (it cannot be sandboxed). The field is kept only so older clients that send
    # an empty string keep working; any non-empty value is rejected.
    custom_css: Optional[str] = ""

    @field_validator("name")
    @classmethod
    def _n(cls, v):
        if _BAD_TEXT.search(v):
            raise ValueError("name contains disallowed markup")
        return v

    @field_validator("custom_css")
    @classmethod
    def _no_css(cls, v):
        if v and v.strip():
            raise ValueError("custom CSS is not supported; use the styling options")
        return ""

    @field_validator("components")
    @classmethod
    def _c(cls, v):
        return _check_components(v)

    @model_validator(mode="after")
    def _custom_size(self):
        if self.paper_size == "CUSTOM" and not (self.custom_width_mm and self.custom_height_mm):
            raise ValueError("CUSTOM paper needs custom_width_mm and custom_height_mm")
        return self


class InvoiceTemplateUpdate(BaseModel):
    name: Optional[str] = Field(None, min_length=1, max_length=100)
    paper_size: Optional[PaperSize] = None
    custom_width_mm: Optional[int] = Field(None, ge=40, le=500)
    custom_height_mm: Optional[int] = Field(None, ge=40, le=2000)
    is_default: Optional[bool] = None
    components: Optional[List[InvoiceComponent]] = None
    styling: Optional[InvoiceStyling] = None
    custom_css: Optional[str] = None

    @field_validator("name")
    @classmethod
    def _n(cls, v):
        if v is not None and _BAD_TEXT.search(v):
            raise ValueError("name contains disallowed markup")
        return v

    @field_validator("custom_css")
    @classmethod
    def _no_css(cls, v):
        if v and v.strip():
            raise ValueError("custom CSS is not supported; use the styling options")
        return None

    @field_validator("components")
    @classmethod
    def _c(cls, v):
        return None if v is None else _check_components(v)


class InvoiceTemplateResponse(BaseModel):
    template_id: str
    tenant_id: str
    name: str
    paper_size: str
    custom_width_mm: Optional[int] = None
    custom_height_mm: Optional[int] = None
    is_default: bool
    components: List[InvoiceComponent]
    styling: InvoiceStyling
    custom_css: Optional[str] = ""
    created_at: datetime
    updated_at: datetime
