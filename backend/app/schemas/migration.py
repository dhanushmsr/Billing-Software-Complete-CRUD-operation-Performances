from typing import List, Dict, Any
from pydantic import BaseModel, Field


class StandaloneMigrationPayload(BaseModel):
    version: str
    exported_at: str
    business_profile: Dict[str, Any]
    categories: List[Dict[str, Any]] = []
    products: List[Dict[str, Any]] = []
    invoices: List[Dict[str, Any]] = []
    checksum_sha256: str = Field(..., min_length=64, max_length=64)


class StandaloneMigrationResponse(BaseModel):
    success: bool
    tenant_id: str
    categories_imported: int
    products_imported: int
    invoices_imported: int
    message: str
