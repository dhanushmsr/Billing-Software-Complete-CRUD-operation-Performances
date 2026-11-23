# Business Logic, Multi-Tenancy & Financial Engine Audit

**Branch**: `fix/full-regression-login-offline-activation`  
**Date**: November 23, 2026  
**Auditor**: Senior Systems Architect & Financial Engineering Team  

---

## 1. Architectural Scope & Tenets

The Universal Billing Platform enforces strict financial accuracy and enterprise multi-tenancy:
1. **Zero-Drift Minor-Unit Financial Arithmetic**:
   - Currency is stored and computed strictly as integer minor units (Paise for INR, Cents for USD).
   - Taxes are represented in basis points ($18.00\% = 1800\text{ bp}$).
   - Both tax-inclusive and tax-exclusive calculations use exact half-up integer division rounding:
     $$\text{base} = \left\lfloor \frac{\text{unit\_price} \times 10000 + (\text{denominator} // 2)}{\text{denominator}} \right\rfloor$$
2. **Hard Multi-Tenant Isolation**:
   - In SaaS cloud mode, every document in MongoDB carries an authoritative `tenant_id`.
   - All catalog, inventory, and sales queries filter strictly by the token's authenticated `tenant_id`.
   - Super Admin users have platform-wide oversight (`tenant_id = None`) and can access tenant switching.
3. **Idempotent Invoicing & Inventory Ledger**:
   - Creating an invoice accepts an optional `idempotency_key` (or checks existing `invoice_number`).
   - Every sale writes an atomic `StockMovement` ledger entry (`RESTOCK`, `SALE`, `DAMAGE`, `ADJUSTMENT`).

---

## 2. Invoicing & Stock Movement State Transition

```mermaid
stateDiagram-v2
    [*] --> Draft: Create Bill in POS
    Draft --> ItemAdded: Scan Barcode / Select SKU
    ItemAdded --> TaxCalculated: Apply Basis Points Tax
    TaxCalculated --> Finalized: Collect Cash / UPI / Card
    
    Finalized --> StockDeducted: Atomic Ledger Transaction
    StockDeducted --> ThermalPrinted: Generate ESC-POS / PDF
    ThermalPrinted --> [*]
```

---

## 3. Financial Calculation Matrix Verification

| Input Unit Price (Paise) | Tax Rate (bp) | Type | Calculated Base | Calculated Tax | Total |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **₹100.00** (10000) | 1800 (18%) | Inclusive | ₹84.75 (8475) | ₹15.25 (1525) | ₹100.00 (10000) |
| **₹100.00** (10000) | 1800 (18%) | Exclusive | ₹100.00 (10000) | ₹18.00 (1800) | ₹118.00 (11800) |
| **₹50.00** (5000) | 500 (5%) | Inclusive | ₹47.62 (4762) | ₹2.38 (238) | ₹50.00 (5000) |
| **₹199.99** (19999) | 1200 (12%) | Inclusive | ₹178.56 (17856) | ₹21.43 (2143) | ₹199.99 (19999) |

---

## 4. Multi-Tenant Query Validation

Every repository operation in `backend/app/api/v1/endpoints/billing.py` and `catalog.py` enforces tenant ownership:
```python
query = {"tenant_id": current_user["tenant_id"]}
if current_user["role"] == "SUPER_ADMIN" and target_tenant_id:
    query["tenant_id"] = target_tenant_id
```
Cross-tenant access without root Super Admin permissions produces `HTTP 403 Forbidden`.
