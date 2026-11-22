# API Integration Map & Contract Specification

**Backend Base URL**: `/api/v1`  
**Authentication Scheme**: Bearer JWT (`Authorization: Bearer <token>`)

---

## Endpoint Contract & Frontend Mapping

| Screen / Feature | Method | Endpoint | Request Body | Response Model | Auth Required | Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Platform Root** | `GET` | `/` | None | Platform status & doc URLs | Public | **Verified** |
| **Liveness Probe** | `GET` | `/health` | None | `{"status": "healthy"}` | Public | **Verified** |
| **Readiness Probe** | `GET` | `/ready` | None | DB ping + connection status | Public | **Verified (200/503)** |
| **Auth: Login** | `POST` | `/api/v1/auth/login` | `LoginRequest` (email/username, password) | `TokenResponse` (token, user, claims) | Public | **Verified** |
| **Auth: Register Vendor**| `POST` | `/api/v1/auth/register-vendor` | `RegisterVendorRequest` | `TokenResponse` | Public | **Verified** |
| **Auth: Logout** | `POST` | `/api/v1/auth/logout` | None | `{"message": "Logged out"}` | Authenticated | **Verified** |
| **Auth: Me** | `GET` | `/api/v1/auth/me` | None | `UserResponse` | Authenticated | **Verified** |
| **Super Admin: Vendors** | `GET` | `/api/v1/super-admin/vendors` | Query params | `List[TenantResponse]` | SUPER_ADMIN | **Verified** |
| **Super Admin: Status** | `PUT` | `/api/v1/super-admin/vendors/{id}/status` | Query: `new_status` | Status message | SUPER_ADMIN | **Verified** |
| **Super Admin: Plans** | `GET` | `/api/v1/super-admin/plans` | None | `List[PlanResponse]` | SUPER_ADMIN | **Verified** |
| **Super Admin: Plan Create**| `POST` | `/api/v1/super-admin/plans` | `PlanCreate` | `PlanResponse` | SUPER_ADMIN | **Verified** |
| **Super Admin: License**| `POST` | `/api/v1/super-admin/licenses/generate` | `LicenseGenerateRequest` | `LicenseResponse` | SUPER_ADMIN | **Verified** |
| **Tenant: Profile** | `GET` | `/api/v1/tenants/profile` | None | `TenantResponse` | VENDOR_OWNER / MANAGER | **Integrated via SaasBusinessRepository** |
| **Tenant: Update** | `PUT` | `/api/v1/tenants/profile` | `TenantUpdate` | `TenantResponse` | VENDOR_OWNER | **Integrated via SaasBusinessRepository** |
| **Tenant: Subscription**| `GET` | `/api/v1/tenants/subscription` | None | Subscription + Manager Quota | VENDOR_OWNER / MANAGER | **Verified** |
| **Users: List** | `GET` | `/api/v1/users/` | None | `List[UserResponse]` | VENDOR_OWNER | **Integrated via StaffManagementScreen** |
| **Users: Create** | `POST` | `/api/v1/users/` | `UserCreate` (role, branches, perms) | `UserResponse` | VENDOR_OWNER | **Enforces Plan Quota (2/5/25)** |
| **Catalog: Categories**| `GET` | `/api/v1/catalog/categories`| None | `List[CategoryResponse]` | catalog:read | **Integrated via SaasCatalogRepository** |
| **Catalog: Create Cat** | `POST` | `/api/v1/catalog/categories`| `CategoryCreate` | `CategoryResponse` | catalog:write | **Integrated via SaasCatalogRepository** |
| **Catalog: Products** | `GET` | `/api/v1/catalog/products` | Query: search, category, lowStock | `List[ProductResponse]` | catalog:read | **Integrated via SaasCatalogRepository** |
| **Catalog: Product Detail**| `GET`| `/api/v1/catalog/products/{id}`| None | `ProductResponse` | catalog:read | **Verified** |
| **Catalog: Create Prod**| `POST` | `/api/v1/catalog/products` | `ProductCreate` | `ProductResponse` | catalog:write | **Integrated via SaasCatalogRepository** |
| **Catalog: Update Prod**| `PUT` | `/api/v1/catalog/products/{id}`| `ProductUpdate` | `ProductResponse` | catalog:write | **Integrated via SaasCatalogRepository** |
| **Catalog: Delete Prod**| `DELETE`| `/api/v1/catalog/products/{id}`| None | Status message | catalog:write | **Verified (Soft Delete)** |
| **Billing: Create Inv** | `POST` | `/api/v1/billing/invoices` | `InvoiceCreate` + Idempotency-Key | `InvoiceResponse` | billing:create | **Integrated via SaasInvoiceRepository** |
| **Billing: List Invs** | `GET` | `/api/v1/billing/invoices` | Query: search, status, skip, limit| `List[InvoiceResponse]` | billing:read | **Integrated via SaasInvoiceRepository** |
| **Billing: Return Inv** | `POST` | `/api/v1/billing/invoices/{id}/return` | `ReturnInvoiceRequest` | `InvoiceResponse` | billing:return | **Verified** |
| **Reports: Summary** | `GET` | `/api/v1/reports/summary` | Query: start_date, end_date | Sales summary metrics | reports:view | **Integrated via SaasInvoiceRepository** |
| **Reports: Valuation** | `GET` | `/api/v1/reports/stock-valuation` | None | Stock valuation metrics | reports:view | **Verified** |
| **Payments: Razorpay** | `POST` | `/api/v1/payments/razorpay/create-order` | `RazorpayOrderCreate` | `RazorpayOrderResponse` | billing:create | **Verified** |
| **Payments: Verify** | `POST` | `/api/v1/payments/razorpay/verify-payment` | `RazorpayPaymentVerify`| Transaction response | billing:create | **Verified** |
| **Payments: Webhook** | `POST` | `/api/v1/payments/razorpay/webhook` | Raw Body + Signature Header | `{"status": "processed"}`| Public (HMAC Verified)| **Verified** |
| **Migration: Import** | `POST` | `/api/v1/migration/import-standalone` | Standalone backup payload | Migration counts | VENDOR_OWNER | **Verified (SHA256 Integrity)** |
