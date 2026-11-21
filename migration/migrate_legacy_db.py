#!/usr/bin/env python3
"""
Legacy SQLite Migration Utility for Universal Billing Platform.
Non-destructively inspects and migrates existing SmartBill Pro SQLite databases
(company, product, sale, system_setting) into the new normalized format.
"""

import os
import sys
import json
import sqlite3
import uuid
from datetime import datetime

def float_to_cents(val):
    if val is None:
        return 0
    try:
        return int(round(float(val) * 100))
    except (ValueError, TypeError):
        return 0

def float_to_basis_points(val):
    if val is None:
        return 0
    try:
        return int(round(float(val) * 100))
    except (ValueError, TypeError):
        return 0

def migrate_legacy_db(source_db_path: str, output_json_path: str = None, output_db_path: str = None):
    if not os.path.exists(source_db_path):
        print(f"[-] Source database not found at {source_db_path}")
        return False

    print(f"[+] Reading legacy database: {source_db_path}")
    conn = sqlite3.connect(source_db_path)
    conn.row_factory = sqlite3.Row
    cursor = conn.cursor()

    # 1. Inspect tables
    cursor.execute("SELECT name FROM sqlite_master WHERE type='table';")
    tables = [row['name'] for row in cursor.fetchall()]
    print(f"[+] Detected tables: {tables}")

    data_export = {
        "export_version": "1.0.0",
        "exported_at": datetime.now().isoformat(),
        "source": "SmartBill_Legacy_Migration",
        "business_profile": None,
        "categories": [],
        "products": [],
        "invoices": [],
        "invoice_items": [],
        "stock_movements": []
    }

    # 2. Extract Business Profile (from Company)
    if 'company' in tables:
        cursor.execute("SELECT * FROM company LIMIT 1;")
        comp = cursor.fetchone()
        if comp:
            data_export["business_profile"] = {
                "id": str(uuid.uuid4()),
                "name": comp['name'] or "My Business",
                "legal_name": comp['name'] or "My Business",
                "address": comp['address'] or "",
                "phone": "",
                "email": "",
                "tax_id": "",
                "currency_code": "INR",
                "currency_symbol": "₹",
                "logo_path": comp['logo'] or "default.png",
                "invoice_footer": "Thank you for your business!",
                "created_at": datetime.now().isoformat(),
                "updated_at": datetime.now().isoformat()
            }
            print(f"[+] Migrated Company: {comp['name']}")

    # Default category for legacy products
    default_cat_id = str(uuid.uuid4())
    data_export["categories"].append({
        "id": default_cat_id,
        "name": "General",
        "description": "Default category migrated from legacy database",
        "created_at": datetime.now().isoformat()
    })

    # 3. Extract Products
    product_id_map = {}
    if 'product' in tables:
        cursor.execute("SELECT * FROM product;")
        legacy_products = cursor.fetchall()
        for p in legacy_products:
            new_id = str(uuid.uuid4())
            legacy_id = p['id']
            product_id_map[legacy_id] = new_id

            unit_price_cents = float_to_cents(p['price'])
            tax_rate_bp = float_to_basis_points(p['gst'])
            stock_qty = int(p['stock'] or 0)

            prod_dict = {
                "id": new_id,
                "category_id": default_cat_id,
                "sku": f"SKU-{legacy_id:04d}",
                "barcode": "",
                "name_en": p['name_en'] or f"Product {legacy_id}",
                "name_secondary": p['name_ta'] or "",
                "unit": "PCS",
                "unit_price_cents": unit_price_cents,
                "purchase_price_cents": 0,
                "tax_rate_basis_points": tax_rate_bp,
                "tax_inclusive": 1,
                "stock_quantity": stock_qty,
                "min_stock_alert": 10,
                "is_active": 1,
                "industry_attributes_json": "{}",
                "created_at": datetime.now().isoformat(),
                "updated_at": datetime.now().isoformat()
            }
            data_export["products"].append(prod_dict)

            # Record initial stock movement
            data_export["stock_movements"].append({
                "id": str(uuid.uuid4()),
                "product_id": new_id,
                "movement_type": "INITIAL",
                "quantity_change": stock_qty,
                "quantity_after": stock_qty,
                "reference_id": "LEGACY_IMPORT",
                "notes": f"Imported from legacy product ID {legacy_id}",
                "created_at": datetime.now().isoformat()
            })
        print(f"[+] Migrated {len(legacy_products)} Products.")

    # 4. Extract Sales as Invoices
    if 'sale' in tables:
        cursor.execute("SELECT * FROM sale ORDER BY id ASC;")
        legacy_sales = cursor.fetchall()
        for s in legacy_sales:
            inv_id = str(uuid.uuid4())
            legacy_sale_id = s['id']
            inv_number = f"INV-LEGACY-{legacy_sale_id:05d}"
            sale_date = s['timestamp'] or datetime.now().isoformat()
            total_cents = float_to_cents(s['total_amount'])
            discount_cents = float_to_cents(s['discount_amount'])

            items = []
            try:
                items = json.loads(s['items_json'] or "[]")
            except Exception:
                items = []

            inv_subtotal_cents = 0
            inv_tax_cents = 0

            for it in items:
                it_id = str(uuid.uuid4())
                leg_p_id = it.get('id')
                mapped_prod_id = product_id_map.get(leg_p_id)
                qty = int(it.get('qty', 1))
                price_cents = float_to_cents(it.get('price', 0))
                gst_pc = it.get('gst_pc', 0)
                rate_bp = float_to_basis_points(gst_pc)

                line_base_cents = price_cents * qty
                line_tax_cents = int(round(line_base_cents * rate_bp / 10000.0))
                line_total_cents = line_base_cents + line_tax_cents

                inv_subtotal_cents += line_base_cents
                inv_tax_cents += line_tax_cents

                data_export["invoice_items"].append({
                    "id": it_id,
                    "invoice_id": inv_id,
                    "product_id": mapped_prod_id,
                    "product_name": it.get('name', 'Item'),
                    "product_name_secondary": "",
                    "quantity": qty,
                    "unit_price_cents": price_cents,
                    "tax_rate_basis_points": rate_bp,
                    "tax_cents": line_tax_cents,
                    "discount_cents": 0,
                    "line_total_cents": line_total_cents,
                    "item_metadata_json": "{}"
                })

            invoice_record = {
                "id": inv_id,
                "invoice_number": inv_number,
                "invoice_date": str(sale_date),
                "due_date": None,
                "customer_name": s['customer_name'] or "Walking Customer",
                "customer_phone": s['customer_phone'] or "",
                "customer_address": "",
                "customer_tax_id": "",
                "subtotal_cents": inv_subtotal_cents if inv_subtotal_cents > 0 else total_cents,
                "discount_cents": discount_cents,
                "tax_cents": inv_tax_cents,
                "total_cents": total_cents,
                "paid_cents": total_cents,
                "change_cents": 0,
                "payment_method": "CASH",
                "payment_status": "PAID",
                "status": "COMPLETED",
                "notes": f"Migrated from legacy sale ID {legacy_sale_id}",
                "created_at": str(sale_date),
                "updated_at": str(sale_date)
            }
            data_export["invoices"].append(invoice_record)
        print(f"[+] Migrated {len(legacy_sales)} Sales into Invoices.")

    conn.close()

    if output_json_path:
        with open(output_json_path, 'w', encoding='utf-8') as f:
            json.dump(data_export, f, indent=2, ensure_ascii=False)
        print(f"[✓] Migration JSON backup written to: {output_json_path}")

    return data_export

if __name__ == "__main__":
    src = sys.argv[1] if len(sys.argv) > 1 else "database.db"
    out = sys.argv[2] if len(sys.argv) > 2 else "legacy_migration_export.json"
    migrate_legacy_db(src, out)
