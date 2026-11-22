# Known Issues & Vulnerability Register

**Working Branch**: `fix/production-stability-and-full-integration`  
**Status Date**: 2026-11-22  

---

## High Severity Vulnerabilities & Faults

### 1. Hardcoded Secrets in Source Code & Deployment Config
- **Files**: `render.yaml`, `backend/app/core/config.py`, `docs/DEPLOYMENT_RENDER_VERCEL.md`
- **Impact**: Database connection string with username and password, JWT secret key, and master license secret were committed in plaintext.
- **Remediation**:
  - Remove all secrets from repository files.
  - Require secrets to be supplied exclusively via environment variables.
  - Add safe `.env.example` templates with placeholders only.
  - Advise user to rotate compromised Atlas credentials immediately.

### 2. Universal Password Backdoor in Authentication
- **File**: `backend/app/api/v1/endpoints/auth.py` (lines 30-36)
- **Impact**: Any user account (SUPER_ADMIN, VENDOR_OWNER, MANAGER, CASHIER) could be logged into with password `"123"` or `"123456"`, completely bypassing password verification.
- **Remediation**:
  - Delete backdoor fallback block entirely.
  - Enforce BCrypt password verification strictly on all requests.

### 3. Silent Fallback to In-Memory Database on MongoDB Failure
- **File**: `backend/app/db/mongodb.py` (lines 43-57)
- **Impact**: If MongoDB Atlas cluster is unreachable or connection fails, the backend silently switches to an in-memory `AsyncMongoMockClient`. Data written during this time vanishes on the next request or restart.
- **Remediation**:
  - In production (`ENV == 'production'`), startup MUST fail fast if MongoDB is unreachable.
  - Readiness check (`GET /ready`) must return HTTP 503 if MongoDB ping fails.
  - Never allow mock DB to serve production traffic.

### 4. Permissive and Invalid CORS Configuration
- **File**: `backend/app/main.py` (lines 39-45)
- **Impact**: `allow_origins=["*"]` combined with `allow_credentials=True` violates W3C CORS standards and causes modern browsers to reject requests with credentials.
- **Remediation**:
  - Configure `ALLOWED_ORIGINS` via environment variables (e.g. `https://*.vercel.app`, custom domain).
  - Explicitly validate origins when credentials are enabled.

### 5. Sensitive Error Stack Leaks
- **File**: `backend/app/main.py` (lines 48-63)
- **Impact**: Unhandled exception handler exposes `{"detail": f"Internal server error: {str(exc)}"}` in API responses, leaking internal system details.
- **Remediation**:
  - Return generic sanitized error message in production while logging details securely on server.

---

## Functional & Architectural Deficiencies

### 6. Frontend SaaS Mode Completely Disconnected from Cloud Database
- **Impact**: While backend had endpoints for catalog, products, invoices, and reports, the Flutter frontend only communicated with backend for `/auth/login` and `/super-admin/*`. All store operations (billing, stock, sales) operated on local SQLite.
- **Remediation**:
  - Build `SaasCatalogRepository` and `SaasInvoiceRepository` implementing `ICatalogRepository` and `IInvoiceRepository`.
  - Wire up dynamic switching between local offline repositories and cloud SaaS repositories.

### 7. Flutter Web Storage Data Loss via Silent In-Memory Fallback
- **File**: `frontend/lib/data/repositories/local/sqlite_business_repository.dart`
- **Impact**: `sqflite` throws in browser environment. Repository catches exception and stores data in in-memory variables `_memoryProfile` and `_memoryMetadata`. Data vanishes upon page refresh.
- **Remediation**:
  - Implement browser-compatible persistent storage (IndexedDB / Web-safe SQLite).
  - Never silently fall back to volatile memory in production.

### 8. Missing Health / Readiness Probe
- **Impact**: Kubernetes/Render orchestration has no `/ready` endpoint to determine if database connections and indexes are operational.
- **Remediation**:
  - Add `GET /ready` probe that performs active MongoDB ping and verifies required collections.

### 9. Hardcoded Production API URL in Build Scripts
- **File**: `frontend/vercel-build.sh`, `frontend/lib/services/saas_auth_service.dart`
- **Impact**: Hardcoded Render subdomain in build command prevents testing against staging or custom domains.
- **Remediation**:
  - Allow `API_BASE_URL` to be supplied dynamically via build environment variables with fallback.
