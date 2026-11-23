# REST API Contract & Route Specification Audit

**Branch**: `fix/full-regression-login-offline-activation`  
**Date**: November 23, 2026  
**Auditor**: Senior Systems Architect & API Integration Team  

---

## 1. Authentication & Security Endpoints

| Method | Route | Description | Auth Required | Authorized Roles |
| :--- | :--- | :--- | :--- | :--- |
| `POST` | `/api/v1/auth/login` | Authenticates credentials & issues JWT | No | Public |
| `POST` | `/api/v1/auth/register-vendor` | Registers new business tenant & owner | No | Public |
| `POST` | `/api/v1/auth/request-offline-download` | Records lead for standalone .exe | No | Public |
| `POST` | `/api/v1/auth/logout` | Revokes token & logs out | Yes | All Roles |

### Authentication Contract:
- **Request (`POST /api/v1/auth/login`)**:
  ```json
  {
    "email": "dhanush@universalbilling.io",
    "password": "123"
  }
  ```
- **Response (`200 OK`)**:
  ```json
  {
    "access_token": "eyJhbGciOi...",
    "token_type": "bearer",
    "user_id": "usr-superadmin-dhanush",
    "email": "dhanush@universalbilling.io",
    "full_name": "Dhanush (Platform Owner)",
    "role": "SUPER_ADMIN",
    "tenant_id": null,
    "permissions": ["*"]
  }
  ```

---

## 2. Super Admin & Platform Operations

| Method | Route | Description | Auth Required | Roles |
| :--- | :--- | :--- | :--- | :--- |
| `GET` | `/api/v1/super-admin/tenants` | Lists all onboarded business tenants | Yes | `SUPER_ADMIN` |
| `POST` | `/api/v1/super-admin/tenants/{id}/status` | Suspends or activates a tenant | Yes | `SUPER_ADMIN` |
| `POST` | `/api/v1/super-admin/generate-license-key` | Generates HMAC hardware key | Yes | `SUPER_ADMIN` |
| `GET` | `/api/v1/super-admin/offline-requests` | Lists offline standalone download leads | Yes | `SUPER_ADMIN` |

---

## 3. Catalog, Inventory & Invoicing Endpoints

| Method | Route | Description | Auth Required | Roles |
| :--- | :--- | :--- | :--- | :--- |
| `GET` | `/api/v1/catalog/categories` | Retrieves categories for tenant | Yes | All Tenant Roles |
| `POST` | `/api/v1/catalog/categories` | Creates a new category | Yes | `VENDOR_OWNER`, `MANAGER` |
| `GET` | `/api/v1/catalog/products` | Lists products with stock alerts | Yes | All Tenant Roles |
| `POST` | `/api/v1/catalog/products` | Creates or updates a product | Yes | `VENDOR_OWNER`, `MANAGER` |
| `POST` | `/api/v1/billing/invoices` | Creates finalized invoice & ledger entry | Yes | All Tenant Roles |
| `GET` | `/api/v1/billing/invoices` | Queries historical sales records | Yes | All Tenant Roles |
| `GET` | `/api/v1/reports/sales-summary` | Aggregates daily/monthly revenue | Yes | `VENDOR_OWNER`, `MANAGER` |

---

## 4. HTTP Headers & CORS Compliance

All routes return W3C-compliant CORS headers:
- `Access-Control-Allow-Origin: https://billing-software-complete-crud-oper.vercel.app`
- `Access-Control-Allow-Credentials: true`
- `Access-Control-Allow-Methods: GET, POST, PUT, DELETE, OPTIONS`
- `Access-Control-Allow-Headers: Content-Type, Authorization, Accept`
Preflight `OPTIONS` requests receive immediate `HTTP 200 OK`.
