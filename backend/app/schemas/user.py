from typing import Optional, List, Dict
from datetime import datetime
from pydantic import BaseModel, EmailStr, Field


VALID_ROLES = [
    "VENDOR_OWNER",
    "MANAGER",
    "CASHIER",
    "ACCOUNTANT",
    "INVENTORY_STAFF",
    "CUSTOM",
]

ALL_SYSTEM_PERMISSIONS = [
    # Billing
    {"id": "billing:create", "name": "Create Invoices", "category": "Billing"},
    {"id": "billing:read", "name": "View Invoices", "category": "Billing"},
    {"id": "billing:edit_draft", "name": "Edit Draft Invoices", "category": "Billing"},
    {"id": "billing:edit_finalized", "name": "Edit Finalized Invoices", "category": "Billing"},
    {"id": "billing:void", "name": "Void / Cancel Invoices", "category": "Billing"},
    {"id": "billing:discount", "name": "Apply Custom Discounts", "category": "Billing"},
    {"id": "billing:return", "name": "Process Customer Returns", "category": "Billing"},
    # Catalog
    {"id": "catalog:read", "name": "View Catalog Products", "category": "Catalog"},
    {"id": "catalog:create", "name": "Add New Products", "category": "Catalog"},
    {"id": "catalog:edit", "name": "Edit Product Details", "category": "Catalog"},
    {"id": "catalog:delete", "name": "Delete Products", "category": "Catalog"},
    {"id": "catalog:change_price", "name": "Modify Selling Prices", "category": "Catalog"},
    # Inventory
    {"id": "inventory:view", "name": "View Stock Levels", "category": "Inventory"},
    {"id": "inventory:view_cost", "name": "View Purchase / Cost Prices", "category": "Inventory"},
    {"id": "inventory:adjust", "name": "Perform Manual Stock Adjustments", "category": "Inventory"},
    {"id": "inventory:import", "name": "Bulk Excel Product Import", "category": "Inventory"},
    {"id": "inventory:export", "name": "Excel Stock & Catalog Export", "category": "Inventory"},
    # Partners & Purchases
    {"id": "customers:manage", "name": "Manage Customers", "category": "Partners"},
    {"id": "suppliers:manage", "name": "Manage Suppliers", "category": "Partners"},
    {"id": "purchases:create", "name": "Record Inward Purchases", "category": "Partners"},
    # Reports & Administration
    {"id": "reports:view", "name": "View Sales & Tax Reports", "category": "Reports"},
    {"id": "reports:export", "name": "Export Financial Reports", "category": "Reports"},
    {"id": "expenses:manage", "name": "Record Business Expenses", "category": "Finance"},
    {"id": "settings:manage", "name": "Modify Business Settings", "category": "Administration"},
    {"id": "staff:manage", "name": "Manage Staff Accounts", "category": "Administration"},
    {"id": "branches:access", "name": "Access All Branch Stores", "category": "Administration"},
]


class UserCreate(BaseModel):
    email: EmailStr
    full_name: str = Field(..., min_length=2, max_length=100)
    password: str = Field(..., min_length=6)
    role: str = Field("MANAGER", description="MANAGER, CASHIER, ACCOUNTANT, INVENTORY_STAFF, or CUSTOM")
    branch_ids: List[str] = []
    permissions: List[str] = []
    permission_overrides: Optional[Dict[str, bool]] = None
    custom_role_id: Optional[str] = None


class UserUpdate(BaseModel):
    full_name: Optional[str] = None
    role: Optional[str] = None
    branch_ids: Optional[List[str]] = None
    permissions: Optional[List[str]] = None
    permission_overrides: Optional[Dict[str, bool]] = None
    custom_role_id: Optional[str] = None
    is_active: Optional[bool] = None
    password: Optional[str] = None


class UserResponse(BaseModel):
    user_id: str
    tenant_id: Optional[str] = None
    email: str
    full_name: str
    role: str
    branch_ids: List[str] = []
    permissions: List[str] = []
    permission_overrides: Dict[str, bool] = {}
    custom_role_id: Optional[str] = None
    is_active: bool
    created_at: datetime


class CustomRoleCreate(BaseModel):
    name: str = Field(..., min_length=2, max_length=60)
    description: Optional[str] = ""
    permissions: List[str] = []


class CustomRoleResponse(BaseModel):
    role_id: str
    tenant_id: str
    name: str
    description: str = ""
    permissions: List[str] = []
    created_at: datetime
