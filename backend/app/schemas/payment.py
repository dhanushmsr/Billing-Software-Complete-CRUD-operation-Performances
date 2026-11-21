from typing import Optional, Dict, Any
from datetime import datetime
from pydantic import BaseModel, Field


class RazorpayOrderCreate(BaseModel):
    invoice_id: str
    amount_cents: int = Field(..., gt=0, description="Amount in integer paise/cents")
    currency: str = Field("INR", max_length=3)
    notes: Optional[Dict[str, str]] = None


class RazorpayOrderResponse(BaseModel):
    order_id: str
    invoice_id: str
    amount_cents: int
    currency: str
    key_id: str


class RazorpayPaymentVerify(BaseModel):
    order_id: str
    payment_id: str
    signature: str


class PaymentTransactionResponse(BaseModel):
    payment_id: str
    tenant_id: str
    invoice_id: str
    gateway_order_id: str
    gateway_payment_id: Optional[str] = None
    amount_cents: int
    currency: str
    provider: str
    status: str  # CREATED, AUTHORIZED, CAPTURED, FAILED, REFUNDED
    created_at: datetime
