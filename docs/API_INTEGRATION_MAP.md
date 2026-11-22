# API Integration Map & Contract Specification

**Backend Base URL**: `/api/v1`  
**Authentication Scheme**: Bearer JWT (`Authorization: Bearer <token>`)

---

## Endpoint Contract & Frontend Mapping

| Screen / Feature | Method | Endpoint | Request Body | Response Model | Auth Required | Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Platform Root** | `GET` | `/` | None | Status dictionary | Public | Working |
| **Liveness Probe** | `GET` | `/health` | None | `{"status": "healthy"}` | Public | Working |
| **Readiness Probe** | `GET` | `/ready` | None | Readiness status + DB ping | Public | **To Implement** |
| **Auth: Login** | `POST` | `/api/v1/auth/login` | `LoginRequest` (email, password) | `TokenResponse` (token, user, claims) | Public | Working (Backdoor to remove) |
| **Auth: Register Vendor**| `POST` | `/api/v1/auth/register-vendor` | `RegisterVendorRequest` | `TokenResponse` | Public | Working |
| **Auth: Logout** | `POST` | `/api/v1/auth/logout` | None | `{"message": "Logged out"}` | Authenticated | Working |
| **Auth: Me** | `GET` | `/api/v1/auth/me` | None | `UserResponse` | Authenticated | Working |
| **Super Admin: Vendors** | `GET` | `/api/v1/super-admin/vendors` | Query params | `List[TenantResponse]` | SUPER_ADMIN | Working |
| **Super Admin: Status** | `PUT` | `/api/v1/super-admin/vendors/{id}/status` | Query: `new_status` | Status message | SUPER_ADMIN | Working |
| **Super Admin: Plans** | `GET` | `/api/v1/super-admin/plans` | None | `List[PlanResponse]` | SUPER_ADMIN | Working |
| **Super Admin: Plan Create**| `POST` | `/api/v1/super-admin/plans` | `PlanCreate` | `PlanResponse` | SUPER_ADMIN | Working |
| **Super Admin: License**| `POST` | `/api/v1/super-admin/generate-license` | `LicenseGenerateRequest` | `LicenseResponse` | SUPER_ADMIN | Working |
| **Tenant: Profile** | `GET` | `/api/v1/tenants/profile` | None | `TenantResponse` | VENDOR_OWNER / MANAGER | Backend Ready, Frontend to Wire |
| **Tenant: Update** | `PUT` | `/api/v1/tenants/profile` | `TenantUpdate` | `TenantResponse` | VENDOR_OWNER | Backend Ready, Frontend to Wire |
| **Users: List** | `GET` | `/api/v1/users/` | None | `List[UserResponse]` | VENDOR_OWNER | Backend Ready, UI to Build |
| **Users: Create** | `POST` | `/api/v1/users/` | `UserCreate` (role, branches, perms) | `UserResponse` | VENDOR_OWNER | Backend Ready, UI to Build |
| **Catalog: Categories**| `GET` | `/api/v1/catalog/categories`| None | `List[CategoryResponse]` | catalog:read | Backend Ready, Frontend to Wire |
| **Catalog: Create Cat** | `POST` | `/api/v1/catalog/categories`| `CategoryCreate` | `CategoryResponse` | catalog:write | Backend Ready, Frontend to Wire |
| **Catalog: Products** | `GET` | `/api/v1/catalog/products` | Query: search, category, lowStock | `List[ProductResponse]` | catalog:read | Backend Ready, Frontend to Wire |
| **Catalog: Create Prod**| `POST` | `/api/v1/catalog/products` | `ProductCreate` | `ProductResponse` | catalog:write | Backend Ready, Frontend to Wire |
| **Catalog: Update Prod**| `PUT` | `/api/v1/catalog/products/{id}`| `ProductUpdate` | `ProductResponse` | catalog:write | Backend Ready, Frontend to Wire |
| **Catalog: Delete Prod**| `DELETE`| `/api/v1/catalog/products/{id}`| None | `{"message": "deleted"}` | catalog:delete | Backend Ready, Frontend to Wire |
| **Billing: Create Inv** | `POST` | `/api/v1/billing/invoices` | `InvoiceCreate` + Idempotency-Key | `InvoiceResponse` | billing:create | Backend Ready, Frontend to Wire |
| **Billing: List Invs** | `GET` | `/api/v1/billing/invoices` | Query: search, status, skip, limit| `List[InvoiceResponse]` | billing:read | Backend Ready, Frontend to Wire |
| **Billing: Return Inv** | `POST` | `/api/v1/billing/invoices/{id}/return` | `ReturnInvoiceRequest` | `InvoiceResponse` | billing:return | Backend Ready, Frontend to Wire |
| **Reports: Summary** | `GET` | `/api/v1/reports/summary` | Query: start_date, end_date | Sales summary metrics | reports:view | Backend Ready, Frontend to Wire |
| **Reports: Valuation** | `GET` | `/api/v1/reports/stock-valuation` | None | Stock valuation metrics | reports:view | Backend Ready, Frontend to Wire |
| **Payments: Razorpay** | `POST` | `/api/v1/payments/razorpay/create-order` | `RazorpayOrderCreate` | `RazorpayOrderResponse` | billing:create | Backend Ready |
| **Payments: Verify** | `POST` | `/api/v1/payments/razorpay/verify-payment` | `RazorpayPaymentVerify`| Transaction response | billing:create | Backend Ready |
| **Payments: Webhook** | `POST` | `/api/v1/payments/razorpay/webhook` | Raw Body + Signature Header | `{"status": "processed"}`| Public (HMAC Verified)| Backend Ready |
| **Migration: Import** | `POST` | `/api/v1/migration/import-standalone` | Standalone backup payload | Migration counts | VENDOR_OWNER | Backend Ready, Frontend to Wire |
