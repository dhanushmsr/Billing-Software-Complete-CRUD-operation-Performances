# Feature Implementation Matrix

States: **Verified** (workflow + persistence + enforcement + test) · **Partial** · **Not audited** · **Missing**.
Only rows I have actually inspected or tested are marked; "Not audited" means exactly that, not "broken".

| Module | Screen / API | State | Evidence / gap |
|---|---|---|---|
| Login, logout, logout-all | `saas_login_screen` / `/auth/*` | **Verified (backend)** | `tests/test_security_hardening.py`, `test_auth_and_rbac.py`; Flutter: 30-min expiry handled by refresh-and-retry; `must_change_password` routed to `security_setup_screen` |
| Change password | `/auth/change-password` | **Verified (backend)**; Flutter screen exists (`security_setup_screen`), not exercised in a running app | Forced-change gate + invalidation tested |
| Super Admin bootstrap/reset | `python -m app.cli` | **Verified (unit)**; not run against Atlas | CLI paths exercised via `bootstrap_super_admin` tests |
| Offline license issue (server) | `/super-admin/licenses/generate` | **Verified** | Fails closed (503) without key; token verifies with public key |
| Offline license verify (client) | `offline_activation_screen` | **Verified (unit/widget)** | 13 license tests; screen text still mentions old key style — wording update pending |
| Password policy / hashing | users, register, change-password | **Verified** | Argon2id + legacy upgrade tests |
| CORS / error handling / prod config | `main.py`, `config.py` | **Verified** | Config refusal + CORS + generic error tests |
| Refresh rotation, sessions list/revoke | `/auth/refresh`, `/auth/sessions` | **Verified (backend + Flutter client logic)** | `test_sessions_mfa_crypto.py`; Flutter refresh tests. No sessions-management screen yet |
| TOTP MFA + recovery codes | `/auth/mfa/*`, `security_setup_screen`, login dialog | **Verified (backend + client logic)** | Screens compile and are routed but have not been exercised in a running app/browser |
| Password reset, breached-password check, rate limiting | `/auth/forgot-password`, `/auth/reset-password`, login dialog | **Verified (backend + client logic)** | `test_reset_ratelimit_pwned.py`; real SMTP and live HIBP calls not exercised |
| Envelope encryption | `core/crypto.py` | **Verified (unit)**; used for MFA secrets only | Not applied to business data yet |
| Tenant isolation / BOLA | all tenant endpoints | **Partial** | Existing `test_tenant_isolation.py` passes; not reviewed endpoint-by-endpoint |
| Branch-level authorization | billing, payments | **Verified for billing/payments** | Other modules (catalog, reports, expenses) not yet branch-scoped |
| RBAC & overrides | `deps.require_permission` | **Partial** | Logic reviewed; manager self-grant protection not yet verified |
| Feature entitlements | `deps.require_feature`, `entitlement_service` | **Not audited** | |
| Inventory modes / atomic stock | billing | **Verified (backend, mock-DB)** | ENABLED/DISABLED/SELECTIVE, atomic reservation, rollback; `test_billing_integrity.py`. `catalog.py` stock endpoints not yet reviewed |
| Invoice numbering, idempotency | billing | **Verified (backend, mock-DB)** | Atomic counter + unique partial indexes; real-Mongo load test pending |
| Payment orders/verify/webhooks | payments | **Verified (backend, mock gateway)** | Real Razorpay API and live webhooks not exercised |
| Excel Center | excel, `excel_center_screen` | **Not audited** | |
| Invoice designer / PDF | invoice_templates, `invoice_designer_screen` | **Not audited** | Known payload/schema mismatch to verify |
| Saved filters, devices | filters, devices | **Not audited** | |
| Backups / restore | `backup_screen`, sqlite backup repo | **Not audited** | |
| Local DB encryption, web persistence | `database_helper.dart` | **Missing / Not audited** | Phase B/C |
| Audit log tamper evidence | `audit_logs` | **Partial** | Events written for auth; not hash-chained, writable by app |

Next phases (not started): B (refresh/MFA/secure storage/encryption), C (tenant/branch/inventory/webhook/audit/backups), D (features), E (performance & regression).

## Added in the second Phase C pass (backend verified; no Flutter UI yet)

| Module | API | Permission | Persisted data | Test |
|---|---|---|---|---|
| Tamper-evident audit | `/super-admin/audit-logs/verify|head` | Super Admin | `audit_logs.{scope,seq,prev_hash,hash}` | `test_audit_chain.py` |
| Customers (encrypted PII, balances) | `/customers`, `/customers/{id}/balance` | `billing:read` / `billing:create` | `customers` (+ blind indexes) | `test_ledger_customers_backups.py` |
| Partial payments / refunds | `/billing/invoices/{id}/payments`, `/refunds` | `billing:create` / `billing:return` | `invoice_payments` ledger | same |
| Encrypted backups + restore | `/backups*` | business owner | `backups`, `backup_chunks`, `restore_tokens` | same |
| Excel import (preview, history, errors) | `/excel/products/import?dry_run`, `/imports`, `/imports/{id}/errors` | `catalog:create` + feature `excel_import` | `import_jobs` | `test_excel_hardening.py` |
| Migration (additive, preview) | `/migration/import-standalone?dry_run` | owner | `source:"migration"` records | `test_migration_reports_entitlement.py` |
| Subscription read-only mode | all tenant writes | — | `subscriptions` | same |
| Template validation | `/invoice-templates` | `administration:update` + feature | `invoice_templates` | `test_catalog_tenants_templates.py` |
