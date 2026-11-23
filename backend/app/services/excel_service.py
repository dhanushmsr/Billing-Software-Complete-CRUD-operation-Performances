import io
import re
from typing import List, Dict, Any, Tuple
from datetime import datetime
import openpyxl
from openpyxl.styles import Font, PatternFill, Alignment, Border, Side
from openpyxl.utils import get_column_letter


HEADER_MAPPING = {
    "sku": ["sku", "product code", "item code"],
    "name_en": ["product name", "name", "item name", "name_en"],
    "barcode": ["barcode", "upc", "ean"],
    "unit": ["unit", "uom"],
    "unit_price": ["selling price", "price", "unit price", "mrp"],
    "purchase_price": ["purchase price", "cost price", "cost"],
    "tax_rate": ["tax rate %", "tax %", "tax rate", "gst %"],
    "tax_inclusive": ["tax inclusive", "is tax inclusive", "inclusive"],
    "stock_quantity": ["stock quantity", "stock", "quantity", "qty"],
    "min_stock_alert": ["min stock alert", "min stock", "alert quantity"],
    "category": ["category", "category name"],
}

REQUIRED_HEADERS = ["sku", "name_en", "unit_price"]


def sanitize_cell_value(val: Any) -> Any:
    """Sanitize string values against spreadsheet formula injection (CSV/Excel Injection)."""
    if isinstance(val, str):
        val_str = val.strip()
        if val_str and val_str[0] in ("=", "+", "-", "@", "\t", "\r"):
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

    stream = io.BytesIO()
    wb.save(stream)
    stream.seek(0)
    return stream.getvalue()


def parse_and_validate_products_excel(file_bytes: bytes) -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]]]:
    """
    Parses and validates an uploaded products .xlsx file.
    Returns:
        (valid_rows, errors)
    """
    # 1. Magic byte check for ZIP/XLSX: starts with b"PK\x03\x04"
    if not file_bytes.startswith(b"PK\x03\x04"):
        raise ValueError("Invalid file format. Only standard Microsoft Excel (.xlsx) workbooks are accepted.")

    try:
        wb = openpyxl.load_workbook(io.BytesIO(file_bytes), data_only=True)
    except Exception as e:
        raise ValueError(f"Could not open Excel workbook: {str(e)}")

    ws = wb.active
    rows = list(ws.iter_rows(values_only=True))
    if not rows or len(rows) < 2:
        return [], [{"row": 1, "field": "file", "error": "The worksheet is empty or missing data rows."}]

    header_row = [str(cell).strip().lower() if cell is not None else "" for cell in rows[0]]

    # Map column indexes
    col_map = {}
    for standard_key, aliases in HEADER_MAPPING.items():
        for col_idx, header_text in enumerate(header_row):
            clean_header = re.sub(r"[\*\(\)]", "", header_text).strip()
            if any(alias in clean_header for alias in aliases):
                col_map[standard_key] = col_idx
                break

    # Verify required headers exist
    for req in REQUIRED_HEADERS:
        if req not in col_map:
            raise ValueError(f"Missing required column in Excel header: '{req}'. Please download and use the official template.")

    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []
    seen_skus_in_file = set()

    for row_num, row_data in enumerate(rows[1:], start=2):
        # Skip completely empty rows
        if not any(row_data):
            continue

        row_errors = []

        def get_val(key: str, default: Any = None) -> Any:
            idx = col_map.get(key)
            if idx is not None and idx < len(row_data):
                val = row_data[idx]
                return val if val is not None else default
            return default

        # 1. SKU validation
        raw_sku = get_val("sku")
        sku = str(sanitize_cell_value(raw_sku)).strip() if raw_sku is not None else ""
        if not sku:
            row_errors.append({"row": row_num, "field": "sku", "error": "SKU cannot be blank"})
        elif sku in seen_skus_in_file:
            row_errors.append({"row": row_num, "field": "sku", "error": f"Duplicate SKU '{sku}' found within this import file"})
        else:
            seen_skus_in_file.add(sku)

        # 2. Product name validation
        raw_name = get_val("name_en")
        name_en = str(sanitize_cell_value(raw_name)).strip() if raw_name is not None else ""
        if not name_en:
            row_errors.append({"row": row_num, "field": "name_en", "error": "Product Name cannot be blank"})

        # 3. Barcode
        raw_barcode = get_val("barcode")
        barcode = str(sanitize_cell_value(raw_barcode)).strip() if raw_barcode is not None else ""

        # 4. Unit
        raw_unit = get_val("unit", "PCS")
        unit = str(sanitize_cell_value(raw_unit)).strip().upper() if raw_unit else "PCS"

        # 5. Selling price (unit_price) -> convert to integer cents
        raw_price = get_val("unit_price")
        unit_price_cents = 0
        try:
            if raw_price is None or str(raw_price).strip() == "":
                row_errors.append({"row": row_num, "field": "unit_price", "error": "Selling Price is required"})
            else:
                price_float = float(raw_price)
                if price_float < 0:
                    row_errors.append({"row": row_num, "field": "unit_price", "error": "Selling Price cannot be negative"})
                else:
                    unit_price_cents = round(price_float * 100)
        except (ValueError, TypeError):
            row_errors.append({"row": row_num, "field": "unit_price", "error": f"Invalid selling price value '{raw_price}'"})

        # 6. Purchase price (cost) -> convert to integer cents
        raw_purchase = get_val("purchase_price", 0)
        purchase_price_cents = 0
        try:
            if raw_purchase is not None and str(raw_purchase).strip() != "":
                p_float = float(raw_purchase)
                if p_float < 0:
                    row_errors.append({"row": row_num, "field": "purchase_price", "error": "Purchase Price cannot be negative"})
                else:
                    purchase_price_cents = round(p_float * 100)
        except (ValueError, TypeError):
            row_errors.append({"row": row_num, "field": "purchase_price", "error": f"Invalid purchase price value '{raw_purchase}'"})

        # 7. Tax rate % -> convert to basis points (e.g. 18.0 -> 1800)
        raw_tax = get_val("tax_rate", 0)
        tax_basis_points = 0
        try:
            if raw_tax is not None and str(raw_tax).strip() != "":
                tax_float = float(raw_tax)
                if tax_float < 0 or tax_float > 100:
                    row_errors.append({"row": row_num, "field": "tax_rate", "error": "Tax rate % must be between 0 and 100"})
                else:
                    tax_basis_points = round(tax_float * 100)
        except (ValueError, TypeError):
            row_errors.append({"row": row_num, "field": "tax_rate", "error": f"Invalid tax rate value '{raw_tax}'"})

        # 8. Tax inclusive
        raw_inc = str(get_val("tax_inclusive", "Yes")).strip().lower()
        tax_inclusive = raw_inc in ("yes", "true", "1", "y")

        # 9. Stock Quantity
        raw_stock = get_val("stock_quantity", 0)
        stock_quantity = 0
        try:
            if raw_stock is not None and str(raw_stock).strip() != "":
                stock_quantity = int(float(raw_stock))
                if stock_quantity < 0:
                    row_errors.append({"row": row_num, "field": "stock_quantity", "error": "Stock quantity cannot be negative"})
        except (ValueError, TypeError):
            row_errors.append({"row": row_num, "field": "stock_quantity", "error": f"Invalid stock quantity '{raw_stock}'"})

        # 10. Min stock alert
        raw_alert = get_val("min_stock_alert", 10)
        min_stock_alert = 10
        try:
            if raw_alert is not None and str(raw_alert).strip() != "":
                min_stock_alert = int(float(raw_alert))
                if min_stock_alert < 0:
                    min_stock_alert = 0
        except (ValueError, TypeError):
            pass

        # 11. Category
        raw_cat = get_val("category", "")
        category_name = str(sanitize_cell_value(raw_cat)).strip() if raw_cat else ""

        if row_errors:
            errors.extend(row_errors)
        else:
            valid_rows.append({
                "row_number": row_num,
                "sku": sku,
                "name_en": name_en,
                "barcode": barcode,
                "unit": unit,
                "unit_price_cents": unit_price_cents,
                "purchase_price_cents": purchase_price_cents,
                "tax_rate_basis_points": tax_basis_points,
                "tax_inclusive": tax_inclusive,
                "stock_quantity": stock_quantity,
                "min_stock_alert": min_stock_alert,
                "category_name": category_name,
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

    stream = io.BytesIO()
    wb.save(stream)
    stream.seek(0)
    return stream.getvalue()
