from typing import List, Optional, Dict, Any
from datetime import datetime
import uuid
from fastapi import APIRouter, Depends, HTTPException, status
from motor.motor_asyncio import AsyncIOMotorDatabase

from app.api.deps import (
    get_current_user,
    get_database,
    get_tenant_context,
    require_permission,
    require_feature,
)
from app.schemas.invoice_template import (
    InvoiceTemplateCreate,
    InvoiceTemplateUpdate,
    InvoiceTemplateResponse,
    InvoiceComponent,
    InvoiceStyling,
)

router = APIRouter()


def get_default_components() -> List[Dict[str, Any]]:
    return [
        {
            "id": "business_header",
            "name": "Business Header",
            "enabled": True,
            "order": 1,
            "settings": {
                "show_name": True,
                "show_branch": True,
                "show_phone": True,
                "show_address": True,
                "show_tax_id": True,
                "alignment": "center",
            },
        },
        {
            "id": "logo",
            "name": "Brand Logo",
            "enabled": False,
            "order": 2,
            "settings": {
                "logo_url": "",
                "alignment": "center",
                "height_px": 50,
            },
        },
        {
            "id": "invoice_meta",
            "name": "Invoice Metadata",
            "enabled": True,
            "order": 3,
            "settings": {
                "show_invoice_number": True,
                "show_date": True,
                "show_cashier": True,
                "show_due_date": False,
            },
        },
        {
            "id": "customer_info",
            "name": "Customer Details",
            "enabled": True,
            "order": 4,
            "settings": {
                "show_name": True,
                "show_phone": True,
                "show_address": False,
                "show_tax_id": False,
            },
        },
        {
            "id": "items_table",
            "name": "Items Table",
            "enabled": True,
            "order": 5,
            "settings": {
                "columns": {
                    "index": True,
                    "sku": False,
                    "name": True,
                    "quantity": True,
                    "unit_price": True,
                    "discount": False,
                    "tax": True,
                    "total": True,
                },
            },
        },
        {
            "id": "totals_summary",
            "name": "Totals & Summary",
            "enabled": True,
            "order": 6,
            "settings": {
                "show_subtotal": True,
                "show_tax_breakup": True,
                "show_discount": True,
                "show_grand_total": True,
                "show_paid_change": True,
            },
        },
        {
            "id": "qr_code",
            "name": "Payment / Verification QR",
            "enabled": True,
            "order": 7,
            "settings": {
                "qr_type": "UPI_DYNAMIC",  # UPI_DYNAMIC, VERIFICATION_URL, CUSTOM
                "upi_vpa": "",
                "upi_payee_name": "",
                "caption": "Scan to Pay via UPI",
                "size_px": 120,
            },
        },
        {
            "id": "barcode",
            "name": "Invoice Barcode",
            "enabled": True,
            "order": 8,
            "settings": {
                "barcode_type": "CODE128",
                "height_px": 35,
            },
        },
        {
            "id": "footer",
            "name": "Terms & Footer",
            "enabled": True,
            "order": 9,
            "settings": {
                "terms_text": "Thank you for shopping with us! Please retain this receipt for warranty and returns.",
                "return_policy": "Goods once sold can be exchanged within 7 days.",
                "show_powered_by": False,
            },
        },
    ]


@router.get(
    "",
    response_model=List[InvoiceTemplateResponse],
    summary="List all invoice templates for tenant",
    dependencies=[Depends(require_permission("billing:read"))],
)
async def list_templates(
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    templates = []
    cursor = db.invoice_templates.find({"tenant_id": tenant_id}).sort("created_at", 1)
    async for doc in cursor:
        doc.pop("_id", None)
        templates.append(doc)

    # If no templates exist, auto-seed default thermal template
    if not templates:
        now = datetime.utcnow()
        default_template = {
            "template_id": f"tmpl_{uuid.uuid4().hex[:12]}",
            "tenant_id": tenant_id,
            "name": "Default Thermal (80mm)",
            "paper_size": "THERMAL_80MM",
            "is_default": True,
            "components": get_default_components(),
            "styling": InvoiceStyling().model_dump(),
            "custom_css": "",
            "created_at": now,
            "updated_at": now,
        }
        await db.invoice_templates.insert_one(default_template.copy())
        default_template.pop("_id", None)
        templates.append(default_template)

    return templates


@router.post(
    "",
    response_model=InvoiceTemplateResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create a custom invoice template",
    dependencies=[
        Depends(require_feature("invoice.custom_designer")),
        Depends(require_permission("administration:update")),
    ],
)
async def create_template(
    payload: InvoiceTemplateCreate,
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    now = datetime.utcnow()
    template_id = f"tmpl_{uuid.uuid4().hex[:12]}"

    # If this is set as default, unset other defaults
    if payload.is_default:
        await db.invoice_templates.update_many(
            {"tenant_id": tenant_id},
            {"$set": {"is_default": False}},
        )

    components = [c.model_dump() for c in payload.components] if payload.components else get_default_components()

    doc = {
        "template_id": template_id,
        "tenant_id": tenant_id,
        "name": payload.name,
        "paper_size": payload.paper_size,
        "custom_width_mm": payload.custom_width_mm,
        "custom_height_mm": payload.custom_height_mm,
        "is_default": payload.is_default,
        "components": components,
        "styling": payload.styling.model_dump(),
        "custom_css": "",
        "created_at": now,
        "updated_at": now,
    }

    await db.invoice_templates.insert_one(doc.copy())
    doc.pop("_id", None)
    return doc


@router.get(
    "/default",
    response_model=InvoiceTemplateResponse,
    summary="Get active default invoice template for tenant",
    dependencies=[Depends(require_permission("billing:read"))],
)
async def get_default_template(
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    doc = await db.invoice_templates.find_one({"tenant_id": tenant_id, "is_default": True})
    if not doc:
        doc = await db.invoice_templates.find_one({"tenant_id": tenant_id})
    if not doc:
        # Create default
        now = datetime.utcnow()
        doc = {
            "template_id": f"tmpl_{uuid.uuid4().hex[:12]}",
            "tenant_id": tenant_id,
            "name": "Default Thermal (80mm)",
            "paper_size": "THERMAL_80MM",
            "is_default": True,
            "components": get_default_components(),
            "styling": InvoiceStyling().model_dump(),
            "custom_css": "",
            "created_at": now,
            "updated_at": now,
        }
        await db.invoice_templates.insert_one(doc.copy())

    doc.pop("_id", None)
    return doc


@router.put(
    "/{template_id}",
    response_model=InvoiceTemplateResponse,
    summary="Update invoice template layout, styling, and components",
    dependencies=[
        Depends(require_feature("invoice.custom_designer")),
        Depends(require_permission("administration:update")),
    ],
)
async def update_template(
    template_id: str,
    payload: InvoiceTemplateUpdate,
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    existing = await db.invoice_templates.find_one({"template_id": template_id, "tenant_id": tenant_id})
    if not existing:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice template not found")

    update_dict: Dict[str, Any] = {"updated_at": datetime.utcnow()}
    if payload.name is not None:
        update_dict["name"] = payload.name
    if payload.paper_size is not None:
        update_dict["paper_size"] = payload.paper_size
    if payload.is_default is not None:
        update_dict["is_default"] = payload.is_default
        if payload.is_default:
            await db.invoice_templates.update_many(
                {"tenant_id": tenant_id, "template_id": {"$ne": template_id}},
                {"$set": {"is_default": False}},
            )
    if payload.components is not None:
        update_dict["components"] = [c.model_dump() for c in payload.components]
    if payload.styling is not None:
        update_dict["styling"] = payload.styling.model_dump()
    if payload.custom_width_mm is not None:
        update_dict["custom_width_mm"] = payload.custom_width_mm
    if payload.custom_height_mm is not None:
        update_dict["custom_height_mm"] = payload.custom_height_mm
    update_dict["custom_css"] = ""  # raw CSS is never stored (also clears values saved by older versions)

    await db.invoice_templates.update_one({"template_id": template_id, "tenant_id": tenant_id}, {"$set": update_dict})
    updated = await db.invoice_templates.find_one({"template_id": template_id, "tenant_id": tenant_id})
    updated.pop("_id", None)
    return updated


@router.delete(
    "/{template_id}",
    summary="Delete a custom invoice template",
    dependencies=[
        Depends(require_feature("invoice.custom_designer")),
        Depends(require_permission("administration:update")),
    ],
)
async def delete_template(
    template_id: str,
    tenant_id: str = Depends(get_tenant_context),
    current_user: Dict[str, Any] = Depends(get_current_user),
    db: AsyncIOMotorDatabase = Depends(get_database),
):
    existing = await db.invoice_templates.find_one({"template_id": template_id, "tenant_id": tenant_id})
    if not existing:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice template not found")

    count = await db.invoice_templates.count_documents({"tenant_id": tenant_id})
    if count <= 1:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Cannot delete the sole remaining invoice template. At least one template must remain.",
        )

    await db.invoice_templates.delete_one({"template_id": template_id, "tenant_id": tenant_id})

    # If deleted template was default, designate another as default
    if existing.get("is_default"):
        first_other = await db.invoice_templates.find_one({"tenant_id": tenant_id})
        if first_other:
            await db.invoice_templates.update_one(
                {"template_id": first_other["template_id"], "tenant_id": tenant_id},
                {"$set": {"is_default": True}},
            )

    return {"message": "Invoice template deleted successfully", "template_id": template_id}
