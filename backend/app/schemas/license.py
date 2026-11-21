from typing import Optional
from datetime import datetime
from pydantic import BaseModel, Field


class LicenseGenerateRequest(BaseModel):
    client_name: str = Field(..., min_length=2, max_length=120)
    client_phone: Optional[str] = ""
    machine_fingerprint: str = Field(..., min_length=6, max_length=64, description="Target machine fingerprint (e.g. MCH-XXXX-YYYY)")
    license_type: str = Field("STANDALONE_LIFETIME", description="STANDALONE_LIFETIME or STANDALONE_1YEAR")
    notes: Optional[str] = ""


class LicenseResponse(BaseModel):
    license_id: str
    license_key: str
    client_name: str
    client_phone: Optional[str] = ""
    machine_fingerprint: str
    license_type: str
    status: str  # ISSUED, ACTIVATED, REVOKED
    notes: Optional[str] = ""
    created_at: datetime
    activated_at: Optional[datetime] = None
