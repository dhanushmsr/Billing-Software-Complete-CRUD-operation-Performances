import json
import re
from typing import Any, Dict, List, Optional

from pydantic import BaseModel, Field, field_validator

_ID = re.compile(r"^[A-Za-z0-9._:\-]{1,64}$")
MAX_JSON_ATTR_BYTES = 4000


def _safe_id(v: Any) -> Any:
    # Rejects dicts/lists/operators ({"$ne": null}) and anything but a short plain identifier.
    if not isinstance(v, str) or not _ID.match(v):
        raise ValueError("must be a short plain identifier (letters, digits, . _ : -)")
    return v


def _safe_attrs(v: Any) -> Dict[str, Any]:
    if v in (None, ""):
        return {}
    if isinstance(v, str):
        try:
            v = json.loads(v)
        except ValueError:
            raise ValueError("invalid JSON")
    if not isinstance(v, dict):
        raise ValueError("must be an object")
    if len(json.dumps(v)) > MAX_JSON_ATTR_BYTES:
        raise ValueError("too large")

    def walk(o, depth=0):
        if depth > 4:
            raise ValueError("nested too deeply")
        if isinstance(o, dict):
            for k, val in o.items():
                if not isinstance(k, str) or k.startswith("$") or "." in k:
                    raise ValueError("keys may not start with '$' or contain '.'")
                walk(val, depth + 1)
        elif isinstance(o, list):
            for x in o[:200]:
                walk(x, depth + 1)

    walk(v)
    return v


class StandaloneMigrationPayload(BaseModel):
    version: str = Field(..., max_length=20)
    exported_at: str = Field(..., max_length=40)
    business_profile: Dict[str, Any]
    categories: List[Dict[str, Any]] = Field(default=[], max_length=2000)
    products: List[Dict[str, Any]] = Field(default=[], max_length=20000)
    invoices: List[Dict[str, Any]] = Field(default=[], max_length=50000)
    checksum_sha256: str = Field(..., min_length=64, max_length=64)


class MigCategory(BaseModel):
    id: Optional[str] = None
    name: str = Field("General", min_length=1, max_length=120)
    description: str = Field("", max_length=500)

    _id = field_validator("id")(lambda v: v if v is None else _safe_id(v))


class MigProduct(BaseModel):
    id: Optional[str] = None
    category_id: Optional[str] = ""
    sku: Optional[str] = Field(None, max_length=80)
    barcode: Optional[str] = Field("", max_length=64)
    name_en: str = Field("Product", min_length=1, max_length=200)
    name_secondary: Optional[str] = Field("", max_length=200)
    unit: str = Field("PCS", max_length=20)
    unit_price_cents: int = Field(0, ge=0, le=10**11)
    purchase_price_cents: int = Field(0, ge=0, le=10**11)
    tax_rate_basis_points: int = Field(0, ge=0, le=10000)
    tax_inclusive: bool = True
    stock_quantity: int = Field(0, ge=0, le=10**9)
    min_stock_alert: int = Field(10, ge=0, le=10**9)
    is_active: bool = True
    industry_attributes: Dict[str, Any] = {}
    industry_attributes_json: Optional[str] = None

    _id = field_validator("id")(lambda v: v if v is None else _safe_id(v))

    @field_validator("category_id")
    @classmethod
    def _cat(cls, v):
        return v if v in (None, "") else _safe_id(v)

    @field_validator("industry_attributes", mode="before")
    @classmethod
    def _attrs(cls, v):
        return _safe_attrs(v)


class MigItem(BaseModel):
    product_id: Optional[str] = ""
    product_name: str = Field("", max_length=200)
    product_name_secondary: Optional[str] = Field("", max_length=200)
    quantity: int = Field(1, ge=0, le=10**7)
    unit_price_cents: int = Field(0, ge=0, le=10**11)
    tax_rate_basis_points: int = Field(0, ge=0, le=10000)
    tax_cents: int = Field(0, ge=0, le=10**11)
    discount_cents: int = Field(0, ge=0, le=10**11)
    line_total_cents: int = Field(0, ge=0, le=10**12)
    item_metadata: Dict[str, Any] = {}

    @field_validator("product_id")
    @classmethod
    def _pid(cls, v):
        return v if v in (None, "") else _safe_id(v)

    @field_validator("item_metadata", mode="before")
    @classmethod
    def _meta(cls, v):
        return _safe_attrs(v)


class MigInvoice(BaseModel):
    id: Optional[str] = None
    invoice_number: str = Field(..., min_length=1, max_length=40)
    customer_name: str = Field("Walk-in Customer", max_length=200)
    customer_phone: Optional[str] = Field("", max_length=30)
    customer_address: Optional[str] = Field("", max_length=500)
    customer_tax_id: Optional[str] = Field("", max_length=30)
    payment_method: str = Field("CASH", max_length=20)
    payment_status: str = Field("PAID", pattern="^(PAID|PENDING|FAILED|REFUNDED|VOIDED)$")
    subtotal_cents: int = Field(0, ge=0, le=10**12)
    tax_cents: int = Field(0, ge=0, le=10**12)
    discount_cents: int = Field(0, ge=0, le=10**12)
    total_cents: int = Field(0, ge=0, le=10**12)
    paid_cents: int = Field(0, ge=0, le=10**12)
    change_cents: int = Field(0, ge=0, le=10**12)
    status: str = Field("ISSUED", pattern="^(ISSUED|RETURNED|VOIDED)$")
    items: List[MigItem] = Field(default=[], max_length=500)

    _id = field_validator("id")(lambda v: v if v is None else _safe_id(v))


class StandaloneMigrationResponse(BaseModel):
    success: bool
    tenant_id: str
    categories_imported: int
    products_imported: int
    invoices_imported: int
    message: str
    dry_run: bool = False
    skipped: int = 0
    conflicts: List[Dict[str, Any]] = []
    migration_id: Optional[str] = None
