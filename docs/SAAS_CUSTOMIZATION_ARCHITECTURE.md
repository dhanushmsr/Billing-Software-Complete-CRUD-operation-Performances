# SaaS Customization, Inventory, Billing Designer & Security Architecture

## 1. System Overview & Three Levels of Control

This document defines the architectural specification for the comprehensive customization, inventory, billing designer, permission, subscription control, and enterprise security upgrade for the **Universal Billing & Business Management Platform**.

```
+------------------------------------------------------------------------------------------------+
|                                    THREE LEVELS OF CONTROL                                     |
+------------------------------------------------------------------------------------------------+
|  LEVEL 1: SUPER ADMIN (Platform Control Plane)                                                 |
|  - Centralized Feature Registry (catalog of all modular capabilities)                          |
|  - Custom Subscription Plans (Basic, Pro, Pro Max, Custom Enterprise)                          |
|  - Plan-level feature toggles & quotas (managers, branches, products, invoices, devices)       |
|  - Customer-specific overrides (grant extra features, custom limits, temporary trials)         |
|  - Platform MRR, security events, subscription activity audit                                  |
+------------------------------------------------------------------------------------------------+
|  LEVEL 2: BUSINESS OWNER / VENDOR ADMIN (Tenant Management Center)                             |
|  - Business profile & multi-branch management                                                  |
|  - Configurable Inventory Tracking (ON / OFF / PER-PRODUCT)                                    |
|  - Visual Invoice Designer (drag-and-drop/component schema, A4, Thermal 58/80mm, QR, Barcode) |
|  - Excel Import & Export Center (.xlsx only, strict template validation, duplicate strategies) |
|  - Staff Management & Individual Manager/Employee Permission assignment                        |
|  - Security & Device session policy                                                            |
+------------------------------------------------------------------------------------------------+
|  LEVEL 3: MANAGER & EMPLOYEE (Operational Execution)                                           |
|  - Attribute-Based & Role-Based Access Control (ABAC/RBAC)                                     |
|  - Granular operation permissions (create bills, edit finalized bills within window, etc.)     |
|  - Immutable financial audit logging for any bill modification                                 |
+------------------------------------------------------------------------------------------------+
```

---

## 2. Central Feature Registry & Entitlement Hierarchy

### 2.1 Standard Feature Identifiers
Every feature in the system is assigned an immutable feature ID:
- `billing.core`: Core POS and standard invoicing.
- `billing.edit_finalized`: Ability to modify finalized invoices within configured grace window.
- `billing.custom_discount`: Ability to apply cash or percentage discounts beyond thresholds.
- `inventory.core`: Product catalog and category management.
- `inventory.stock_tracking`: Automated stock decrement, low-stock alerts, out-of-stock transitions.
- `inventory.excel_import`: Dedicated `.xlsx` bulk product import with schema validation.
- `inventory.excel_export`: Dedicated `.xlsx` export for products, stock, and ledgers.
- `invoice.custom_designer`: Visual invoice layout designer and custom template creation.
- `invoice.qr_code`: Dynamic UPI / verification QR code generation on receipts.
- `invoice.barcode`: Barcode generation and SKU scanning integration.
- `reports.advanced`: Comprehensive financial analytics, tax breakdown, and profit/loss reports.
- `employees.custom_permissions`: Granular per-employee permission customization.
- `branches.multiple`: Multi-branch workspace support.
- `security.device_management`: Multi-device registration, session binding, and limit enforcement.

### 2.2 Entitlement Resolution Hierarchy
When any protected API endpoint or UI component is accessed:
1. **Platform Safety:** Super Admin active status check.
2. **Subscription Entitlement:** Checks tenant's active plan `features` list.
3. **Tenant Override:** Checks `db.customer_feature_overrides` for tenant-specific additions/revocations.
4. **Tenant Configuration:** Checks if tenant owner has enabled the module in business settings.
5. **User RBAC/ABAC:** Checks authenticated user's permissions and individual overrides.

---

## 3. Inventory Engine & Configurable Stock Tracking

### 3.1 Tracking Modes
The tenant settings record `inventory_settings.tracking_mode` with values:
- `ENABLED`:
  - Every finalized invoice decrements stock quantity atomically.
  - Generates immutable `SALE` stock movement record.
  - Automatically transitions product status to `OUT_OF_STOCK` when quantity reaches zero.
  - Enforces `allow_negative_stock` policy (rejects checkout if stock is insufficient and negative stock is disabled).
- `DISABLED`:
  - Strictly zero stock deductions occur on invoice finalization.
  - Zero stock movement records are created.
  - Out-of-stock warnings are silenced; billing proceeds uninterrupted regardless of quantity.
  - Products remain sellable as non-tracked items.
- `SELECTIVE`:
  - Only products with `track_inventory == True` participate in stock deductions.

### 3.2 Stock Transaction Safety
- Uses atomic MongoDB updates with condition checks: `{"product_id": id, "stock_quantity": {"$gte": qty}}` when negative stock is disallowed.
- Idempotency key per invoice prevents duplicate stock deductions on network retries.

---

## 4. Dedicated Excel Import/Export Center

### 4.1 Strict `.xlsx` Policy
- Rejects `.csv`, `.tsv`, `.pdf`, `.json`. Validates Excel magic bytes (`PK\x03\x04` openpyxl/zip format).
- Defends against Excel formula injection (strips or escapes leading `=`, `+`, `-`, `@`).

### 4.2 Dynamic Template Generation
- Server dynamically generates `UniversalBilling_Product_Template.xlsx` based on the exact active schema.
- Required headers: `Product Name`, `SKU`, `Selling Price`, `Purchase Price`, `Tax Rate (%)`, `Tax Inclusive (YES/NO)`, `Unit`, `Initial Stock`, `Min Stock Alert`, `Category`, `Barcode`.

### 4.3 Duplicate Resolution Strategies
- `SKIP`: Ignores rows where SKU or Barcode already exists.
- `UPDATE`: Updates existing product attributes and increments/sets stock.
- `REJECT`: Fails the batch if any duplicate SKU/Barcode is detected.

---

## 5. Visual Invoice Designer & Rendering Architecture

### 5.1 Controlled Component Schema
- Components: `business_header`, `logo`, `invoice_meta`, `customer_info`, `line_items_table`, `totals_summary`, `qr_code_block`, `barcode_block`, `footer_notes`.
- Layout options: Page size (`A4`, `A5`, `THERMAL_58MM`, `THERMAL_80MM`), alignments, font scale, accent colors.
- Safe renderer: Pure Flutter widget tree / PDF canvas builder without dynamic HTML/JS execution.

---

## 6. Granular Employee Permissions & Invoice Audit Logs

### 6.1 Individual Permission Overrides
Each user record in `db.users` contains:
- `role`: Base role (`SUPER_ADMIN`, `VENDOR_OWNER`, `MANAGER`, `CASHIER`, `ACCOUNTANT`, `INVENTORY_STAFF`).
- `permissions`: List of specific operational capabilities.
- `permission_overrides`: Dictionary of `{permission_key: bool}` allowing the owner to grant or deny permissions independently of the base role.

### 6.2 Invoice Modification Audit Trail
When an invoice is updated or returned:
- An immutable entry is written to `db.invoice_audit_logs`:
  `{invoice_id, tenant_id, user_id, action, previous_state, new_state, reason, timestamp}`.

---

## 7. Anti-Sharing Device Security & Tenant Isolation

- Device Registration API: `/api/v1/devices/register` records device fingerprint, OS, client version, and last active timestamp.
- Strict limit enforcement against plan `max_devices` (default Basic: 2, Pro: 5, Pro Max: 25).
- Tenant Isolation: All database queries mandate `{"tenant_id": tenant_id}` at the repository layer.
