from typing import List, Optional, Dict, Any
from datetime import datetime
from pydantic import BaseModel, Field


class InvoiceItemInput(BaseModel):
    product_id: str
    product_name: str
    product_name_secondary: Optional[str] = ""
    quantity: int = Field(..., ge=1)
    unit_price_cents: int = Field(..., ge=0)
    tax_rate_basis_points: int = Field(0, ge=0)
    tax_inclusive: bool = True
    discount_cents: int = Field(0, ge=0)
    item_metadata: Optional[Dict[str, Any]] = None


class InvoiceCreate(BaseModel):
    idempotency_key: Optional[str] = Field(None, max_length=100, description="Client idempotency token to prevent duplicate billing")
    customer_id: Optional[str] = Field(None, pattern=r"^[A-Za-z0-9._:\-]{1,64}$", description="Saved customer; their details are copied onto the invoice")
    branch_id: Optional[str] = ""
    customer_name: Optional[str] = "Walk-in Customer"
    customer_phone: Optional[str] = ""
    customer_address: Optional[str] = ""
    customer_tax_id: Optional[str] = ""
    payment_method: str = Field("CASH", description="CASH, UPI, CARD, BANK_TRANSFER, CREDIT")
    payment_status: str = Field("PAID", description="PAID, PENDING, FAILED")
    cash_discount_cents: int = Field(0, ge=0)
    paid_cents: int = Field(0, ge=0)
    items: List[InvoiceItemInput] = Field(..., min_length=1)
    notes: Optional[str] = ""


class InvoiceItemResponse(BaseModel):
    product_id: str
    product_name: str
    product_name_secondary: Optional[str] = ""
    quantity: int
    unit_price_cents: int
    tax_rate_basis_points: int
    tax_cents: int
    discount_cents: int
    line_total_cents: int
    item_metadata: Dict[str, Any] = {}


class InvoiceResponse(BaseModel):
    invoice_id: str
    tenant_id: str
    branch_id: Optional[str] = ""
    invoice_number: str
    customer_name: str
    customer_phone: Optional[str] = ""
    customer_address: Optional[str] = ""
    customer_tax_id: Optional[str] = ""
    payment_method: str
    payment_status: str
    subtotal_cents: int
    tax_cents: int
    discount_cents: int
    total_cents: int
    paid_cents: int
    change_cents: int
    status: str  # ISSUED, RETURNED, CANCELLED
    items: List[InvoiceItemResponse]
    created_by_user_id: str
    created_at: datetime
    customer_id: Optional[str] = None
    balance_cents: int = 0
    refund_due_cents: int = 0


class ReturnInvoiceRequest(BaseModel):
    reason: str = Field(..., min_length=3, max_length=200)


class PaymentCreate(BaseModel):
    amount_cents: int = Field(..., gt=0, le=10**12)
    method: str = Field("CASH", pattern="^(CASH|UPI|CARD|BANK_TRANSFER)$")
    reference: Optional[str] = Field("", max_length=100)
    idempotency_key: Optional[str] = Field(None, max_length=100)


class RefundCreate(BaseModel):
    amount_cents: int = Field(..., gt=0, le=10**12)
    method: str = Field("CASH", pattern="^(CASH|UPI|CARD|BANK_TRANSFER)$")
    reason: str = Field(..., min_length=3, max_length=200)
    idempotency_key: Optional[str] = Field(None, max_length=100)
