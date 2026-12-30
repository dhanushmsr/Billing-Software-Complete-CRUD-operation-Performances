import io
import re
from typing import List, Dict, Any, Tuple
from datetime import datetime
import openpyxl
from decimal import Decimal
from app.services import xlsx_safety as xs
from openpyxl.styles import Font, PatternFill, Alignment, Border, Side
from openpyxl.utils import get_column_letter


HEADER_MAPPING = {
    "sku": ["sku", "product code", "item code"],
    "name_en": ["product name", "item name", "name_en"],
    "barcode": ["barcode", "upc", "ean"],
    "unit": ["unit", "uom"],
    "unit_price": ["selling price", "unit price", "mrp"],
    "purchase_price": ["purchase price", "cost price"],
    "tax_rate": ["tax rate %", "tax %", "tax rate", "gst %"],
    "tax_inclusive": ["tax inclusive", "is tax inclusive"],
    "stock_quantity": ["stock quantity", "qty"],
    "min_stock_alert": ["min stock alert", "min stock", "alert quantity"],
    "category": ["category", "category name"],
    "image_url": ["image url", "image_url", "image", "photo url", "photo"],
}

REQUIRED_HEADERS = ["sku", "name_en", "unit_price"]


def sanitize_cell_value(val: Any) -> Any:
    """Sanitize string values against spreadsheet formula injection (CSV/Excel Injection)."""
    if isinstance(val, str):
        val_str = val.strip()
        if val_str and val_str[0] in ("=", "+", "-", "@", "\t", "\r", "\n", "\x00"):
            return "'" + val_str
        return val_str
    return val


def generate_product_template() -> bytes:
    wb = openpyxl.Workbook()

    # 1. Products Sheet
    ws = wb.active
    ws.title = "Products Template"

    headers = [
        "SKU *",
        "Product Name *",
        "Barcode",
        "Unit",
        "Selling Price *",
        "Purchase Price",
        "Tax Rate %",
        "Tax Inclusive (Yes/No)",
        "Stock Quantity",
        "Min Stock Alert",
        "Category",
        "Image URL",
    ]

    header_font = Font(name="Calibri", size=11, bold=True, color="FFFFFF")
    header_fill = PatternFill(start_color="1A365D", end_color="1A365D", fill_type="solid")
    center_align = Alignment(horizontal="center", vertical="center", wrap_text=True)
    thin_border = Border(
        left=Side(style="thin", color="CBD5E0"),
        right=Side(style="thin", color="CBD5E0"),
        top=Side(style="thin", color="CBD5E0"),
        bottom=Side(style="thin", color="CBD5E0"),
    )

    ws.row_dimensions[1].height = 28
    for col_idx, header in enumerate(headers, 1):
        cell = ws.cell(row=1, column=col_idx, value=header)
        cell.font = header_font
        cell.fill = header_fill
        cell.alignment = center_align
        cell.border = thin_border

    # Sample rows to guide the user
    sample_rows = [
        [
            "PRD-001",
            "Wireless Mouse M185",
            "8901234567890",
            "PCS",
            12.50,
            8.00,
            18.0,
            "Yes",
            50,
            10,
            "Electronics",
            "https://example.com/images/mouse.png",
        ],
        [
            "PRD-002",
            "USB-C Fast Charging Cable 1m",
            "8901234567891",
            "PCS",
            5.00,
            2.50,
            18.0,
            "Yes",
            120,
            20,
            "Accessories",
            "",
        ],
    ]

    sample_font = Font(name="Calibri", size=10, italic=True, color="4A5568")
    for row_idx, row_data in enumerate(sample_rows, 2):
        ws.row_dimensions[row_idx].height = 20
        for col_idx, val in enumerate(row_data, 1):
            cell = ws.cell(row=row_idx, column=col_idx, value=val)
            cell.font = sample_font
            cell.border = thin_border
            if isinstance(val, (int, float)):
                cell.alignment = Alignment(horizontal="right", vertical="center")
            else:
                cell.alignment = Alignment(horizontal="left", vertical="center")

    # Column widths
    for col_idx in range(1, len(headers) + 1):
        col_letter = get_column_letter(col_idx)
        ws.column_dimensions[col_letter].width = 22

    # 2. Instructions Sheet
    ws_info = wb.create_sheet(title="Instructions & Constraints")
    ws_info.column_dimensions["A"].width = 26
    ws_info.column_dimensions["B"].width = 75

    info_header_fill = PatternFill(start_color="2B6CB0", end_color="2B6CB0", fill_type="solid")
    info_headers = ["Field", "Rules & Instructions"]
    ws_info.row_dimensions[1].height = 24
    for col_idx, h in enumerate(info_headers, 1):
        c = ws_info.cell(row=1, column=col_idx, value=h)
        c.font = header_font
        c.fill = info_header_fill
        c.alignment = center_align

    instructions = [
        ("SKU * (Required)", "Unique alphanumeric identifier for each product (e.g. PRD-001, ITEM-A12). Cannot be blank."),
        ("Product Name * (Required)", "The official display name of the item. Maximum 200 characters."),
        ("Barcode", "EAN, UPC, or custom code for barcode scanner integration."),
        ("Unit", "Measurement unit, e.g. PCS, KG, LTR, BOX, SET, PACK. Defaults to PCS if empty."),
        ("Selling Price * (Required)", "Numeric selling price in standard decimal currency (e.g. 19.99). Must be >= 0."),
        ("Purchase Price", "Numeric acquisition/cost price in decimal currency (e.g. 12.50). Defaults to 0."),
        ("Tax Rate %", "Percentage tax (GST/VAT) e.g. 0, 5, 12, 18, 28. (18.0 means 18%). Defaults to 0."),
        ("Tax Inclusive", "Enter 'Yes' if the selling price includes tax, or 'No' if tax is added on top. Defaults to Yes."),
        ("Stock Quantity", "Current units in stock (integer >= 0). Defaults to 0."),
        ("Min Stock Alert", "Minimum threshold before generating an out-of-stock warning. Defaults to 10."),
        ("Category", "Product group or category name."),
        ("Duplicate Strategy", "Supported on import: 'skip' (ignore existing SKUs), 'update' (overwrite existing), 'reject' (abort batch)."),
        ("Formula Security", "Formulas starting with =,+,-,@ will be sanitized to prevent spreadsheet formula injection."),
    ]

    for row_idx, (field, rule) in enumerate(instructions, 2):
        ws_info.row_dimensions[row_idx].height = 22
        c1 = ws_info.cell(row=row_idx, column=1, value=field)
        c2 = ws_info.cell(row=row_idx, column=2, value=rule)
        c1.font = Font(name="Calibri", size=10, bold=True)
        c2.font = Font(name="Calibri", size=10)
        c1.border = thin_border
        c2.border = thin_border
        c1.alignment = Alignment(vertical="center")
        c2.alignment = Alignment(vertical="center", wrap_text=True)

    xs.sanitize_workbook(wb)
    stream = io.BytesIO()
    wb.save(stream)
    stream.seek(0)
    return stream.getvalue()


def parse_and_validate_products_excel(file_bytes: bytes) -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]]]:
    """
    Strictly parses an uploaded products .xlsx. Returns (valid_rows, errors).
    Raises ValueError (client-safe message) for structural problems: not a workbook, macro-enabled,
    ZIP bomb, too many rows/columns, missing required columns, unexpected or duplicate columns.
    Values are stored as typed (no formula-escaping on import); escaping happens only on export.
    """
    rows = xs.read_rows(file_bytes, "Products Template")
    if len(rows) < 2:
        return [], [{"row": 1, "field": "file", "error": "The worksheet is empty or missing data rows."}]

    # Exact (normalised) header matching: no substring guessing.
    alias_to_key = {alias: key for key, aliases in HEADER_MAPPING.items() for alias in aliases}
    col_map: Dict[str, int] = {}
    unexpected: List[str] = []
    for col_idx, cell in enumerate(rows[0]):
        h = xs.normalize_header(cell)
        if not h:
            continue
        key = alias_to_key.get(h)
        if key is None:
            unexpected.append(str(cell)[:40])
        elif key in col_map:
            raise ValueError(f"Column '{str(cell)[:40]}' appears more than once.")
        else:
            col_map[key] = col_idx
    missing = [r for r in REQUIRED_HEADERS if r not in col_map]
    if missing:
        raise ValueError(f"Missing required column(s): {', '.join(missing)}. Please download and use the official template.")
    if unexpected:
        raise ValueError("Unexpected column(s): " + ", ".join(unexpected[:5]) + ". Please use the official template columns only.")

    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []
    seen_skus, seen_barcodes = set(), set()

    def text(row_data, key, limit, default=""):
        idx = col_map.get(key)
        v = row_data[idx] if idx is not None and idx < len(row_data) else None
        if v is None:
            return default
        t = str(v).replace("\x00", "").strip()
        return t

    def raw(row_data, key):
        idx = col_map.get(key)
        return row_data[idx] if idx is not None and idx < len(row_data) else None

    for row_num, row_data in enumerate(rows[1:], start=2):
        if not any(c is not None and str(c).strip() != "" for c in row_data):
            continue
        row_errors: List[Dict[str, Any]] = []

        def err(field, msg):
            row_errors.append({"row": row_num, "field": field, "error": msg})

        # Formulas are never evaluated or imported: reject the row so nothing silently becomes blank.
        if any(isinstance(c, str) and c.lstrip().startswith("=") for c in row_data):
            err("formula", "Cells starting with '=' (formulas) are not allowed. Paste plain values.")
            errors.extend(row_errors)
            continue

        sku = text(row_data, "sku", 80)
        if not sku:
            err("sku", "SKU cannot be blank")
        elif len(sku) > 80:
            err("sku", "SKU is longer than 80 characters")
        elif sku.casefold() in seen_skus:
            err("sku", f"Duplicate SKU '{sku[:40]}' within this file")
        else:
            seen_skus.add(sku.casefold())

        name_en = text(row_data, "name_en", 200)
        if not name_en:
            err("name_en", "Product Name cannot be blank")
        elif len(name_en) > 200:
            err("name_en", "Product Name is longer than 200 characters")

        barcode = text(row_data, "barcode", 64)
        if len(barcode) > 64:
            err("barcode", "Barcode is longer than 64 characters")
        elif barcode:
            if barcode in seen_barcodes:
                err("barcode", f"Duplicate barcode '{barcode[:30]}' within this file")
            seen_barcodes.add(barcode)

        unit = (text(row_data, "unit", 20) or "PCS").upper()
        if len(unit) > 20:
            err("unit", "Unit is longer than 20 characters")

        def money(key, label, required):
            v = raw(row_data, key)
            if v is None or str(v).strip() == "":
                if required:
                    err(key, f"{label} is required")
                return 0
            try:
                return xs.to_minor_units(v)
            except ValueError as e:
                err(key, f"{label}: {e} (got '{str(v)[:20]}')")
                return 0

        unit_price_cents = money("unit_price", "Selling Price", True)
        purchase_price_cents = money("purchase_price", "Purchase Price", False)

        tax_basis_points = 0
        v = raw(row_data, "tax_rate")
        if v is not None and str(v).strip() != "":
            try:
                tax_basis_points = xs.to_minor_units(v, max_major=Decimal("100"))
            except ValueError as e:
                err("tax_rate", f"Tax rate %: {e} (must be 0-100)")

        tax_inclusive = True
        v = raw(row_data, "tax_inclusive")
        if v is not None and str(v).strip() != "":
            t = str(v).strip().lower()
            if t in ("yes", "y", "true", "1"):
                tax_inclusive = True
            elif t in ("no", "n", "false", "0"):
                tax_inclusive = False
            else:
                err("tax_inclusive", "Tax Inclusive must be Yes or No")

        stock_quantity = 0
        v = raw(row_data, "stock_quantity")
        if v is not None and str(v).strip() != "":
            try:
                stock_quantity = xs.to_whole_number(v)
            except ValueError as e:
                err("stock_quantity", f"Stock Quantity: {e}")

        min_stock_alert = 10
        v = raw(row_data, "min_stock_alert")
        if v is not None and str(v).strip() != "":
            try:
                min_stock_alert = xs.to_whole_number(v)
            except ValueError as e:
                err("min_stock_alert", f"Min Stock Alert: {e}")

        category_name = text(row_data, "category", 100)[:100]
        image_url = text(row_data, "image_url", 2000)[:2000]
        if image_url and not (image_url.lower().startswith("https://") or image_url.lower().startswith("http://")):
            err("image_url", "Image URL must start with https:// or http://")

        if row_errors:
            errors.extend(row_errors)
        else:
            valid_rows.append({
                "row_number": row_num, "sku": sku, "name_en": name_en, "barcode": barcode, "unit": unit,
                "unit_price_cents": unit_price_cents, "purchase_price_cents": purchase_price_cents,
                "tax_rate_basis_points": tax_basis_points, "tax_inclusive": tax_inclusive,
                "stock_quantity": stock_quantity, "min_stock_alert": min_stock_alert, "category_name": category_name,
                "image_url": image_url,
            })

    return valid_rows, errors


def export_products_to_excel(products: List[Dict[str, Any]]) -> bytes:
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "Products Catalog"

    headers = [
        "SKU",
        "Product Name",
        "Barcode",
        "Unit",
        "Selling Price",
        "Purchase Price",
        "Tax Rate %",
        "Tax Inclusive",
        "Stock Quantity",
        "Min Stock Alert",
        "Status",
        "Image URL",
    ]

    header_font = Font(name="Calibri", size=11, bold=True, color="FFFFFF")
    header_fill = PatternFill(start_color="1A365D", end_color="1A365D", fill_type="solid")
    center_align = Alignment(horizontal="center", vertical="center")
    thin_border = Border(
        left=Side(style="thin", color="CBD5E0"),
        right=Side(style="thin", color="CBD5E0"),
        top=Side(style="thin", color="CBD5E0"),
        bottom=Side(style="thin", color="CBD5E0"),
    )

    ws.row_dimensions[1].height = 26
    for col_idx, h in enumerate(headers, 1):
        cell = ws.cell(row=1, column=col_idx, value=h)
        cell.font = header_font
        cell.fill = header_fill
        cell.alignment = center_align
        cell.border = thin_border

    data_font = Font(name="Calibri", size=10)
    for row_idx, p in enumerate(products, 2):
        ws.row_dimensions[row_idx].height = 20
        row_values = [
            sanitize_cell_value(p.get("sku", "")),
            sanitize_cell_value(p.get("name_en", "")),
            sanitize_cell_value(p.get("barcode", "")),
            p.get("unit", "PCS"),
            p.get("unit_price_cents", 0) / 100.0,
            p.get("purchase_price_cents", 0) / 100.0,
            p.get("tax_rate_basis_points", 0) / 100.0,
            "Yes" if p.get("tax_inclusive", True) else "No",
            p.get("stock_quantity", 0),
            p.get("min_stock_alert", 10),
            "Active" if p.get("is_active", True) else "Inactive",
            sanitize_cell_value(p.get("image_url", "")),
        ]
        for col_idx, val in enumerate(row_values, 1):
            cell = ws.cell(row=row_idx, column=col_idx, value=val)
            cell.font = data_font
            cell.border = thin_border
            if isinstance(val, (int, float)):
                cell.alignment = Alignment(horizontal="right", vertical="center")
            else:
                cell.alignment = Alignment(horizontal="left", vertical="center")

    for col_idx in range(1, len(headers) + 1):
        col_letter = get_column_letter(col_idx)
        ws.column_dimensions[col_letter].width = 18

    xs.sanitize_workbook(wb)
    stream = io.BytesIO()
    wb.save(stream)
    stream.seek(0)
    return stream.getvalue()


def export_invoices_to_excel(invoices: List[Dict[str, Any]]) -> bytes:
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "Invoices Ledger"

    headers = [
        "Invoice #",
        "Date",
        "Customer Name",
        "Phone",
        "Payment Method",
        "Payment Status",
        "Subtotal",
        "Tax Amount",
        "Discount",
        "Grand Total",
        "Paid Amount",
        "Status",
    ]

    header_font = Font(name="Calibri", size=11, bold=True, color="FFFFFF")
    header_fill = PatternFill(start_color="1A365D", end_color="1A365D", fill_type="solid")
    center_align = Alignment(horizontal="center", vertical="center")
    thin_border = Border(
        left=Side(style="thin", color="CBD5E0"),
        right=Side(style="thin", color="CBD5E0"),
        top=Side(style="thin", color="CBD5E0"),
        bottom=Side(style="thin", color="CBD5E0"),
    )

    ws.row_dimensions[1].height = 26
    for col_idx, h in enumerate(headers, 1):
        cell = ws.cell(row=1, column=col_idx, value=h)
        cell.font = header_font
        cell.fill = header_fill
        cell.alignment = center_align
        cell.border = thin_border

    data_font = Font(name="Calibri", size=10)
    for row_idx, inv in enumerate(invoices, 2):
        ws.row_dimensions[row_idx].height = 20
        created = inv.get("created_at")
        date_str = created.strftime("%Y-%m-%d %H:%M") if isinstance(created, datetime) else str(created or "")

        row_values = [
            sanitize_cell_value(inv.get("invoice_number", "")),
            date_str,
            sanitize_cell_value(inv.get("customer_name", "")),
            sanitize_cell_value(inv.get("customer_phone", "")),
            inv.get("payment_method", "CASH"),
            inv.get("payment_status", "PAID"),
            inv.get("subtotal_cents", 0) / 100.0,
            inv.get("tax_cents", 0) / 100.0,
            inv.get("discount_cents", 0) / 100.0,
            inv.get("total_cents", 0) / 100.0,
            inv.get("paid_cents", 0) / 100.0,
            inv.get("status", "ISSUED"),
        ]
        for col_idx, val in enumerate(row_values, 1):
            cell = ws.cell(row=row_idx, column=col_idx, value=val)
            cell.font = data_font
            cell.border = thin_border
            if isinstance(val, (int, float)):
                cell.alignment = Alignment(horizontal="right", vertical="center")
            else:
                cell.alignment = Alignment(horizontal="left", vertical="center")

    for col_idx in range(1, len(headers) + 1):
        col_letter = get_column_letter(col_idx)
        ws.column_dimensions[col_letter].width = 20

    xs.sanitize_workbook(wb)
    stream = io.BytesIO()
    wb.save(stream)
    stream.seek(0)
    return stream.getvalue()
