# Master Architecture & Security Audit — Phase A (Security Emergency)

Branch: `security/enterprise-hardening-and-billing-platform` (from `main` @ `a568f91`).
Status: **Phase A complete; Phase B (sessions/MFA/encryption core) in progress — see the Phase B section.** This document records only what has been inspected and verified.
Files not yet reviewed are listed as such; nothing here is inferred from older docs.

## Scope inspected so far

| Area | Inspected | Result |
|---|---|---|
| `backend/app/api/v1/endpoints/auth.py` | yes | **Critical** backdoors (fixed, below) |
| `backend/app/core/config.py`, `security.py` | yes | Hardcoded secrets/defaults, 24h tokens (fixed) |
| `backend/app/api/deps.py` | yes | Latent `NameError` on global-logout path; same-second revocation gap (fixed) |
| `backend/app/db/init_db.py`, `mongodb.py`, `main.py` | yes | Weak-password reseed on every start; CORS wildcard regex; error leakage (fixed) |
| `services/license_service.py`, `offline_license_service.dart` | yes | **Critical** shared HMAC secret embedded in client (replaced) |
| `users.py`, `super_admin.py` (license endpoint) | partly | Password policy added; license issuing moved to Ed25519 |
| Legacy Flask `app.py` + `templates/` | headers only | Not deployed by `render.yaml`/`vercel.json`; see register |
| `billing.py`, `catalog.py`, `payments.py`, `excel.py`, `invoice_templates.py`, `tenants.py`, `devices.py`, `filters.py`, `migration.py`, `entitlement_service.py`, `payment_service.py`, `excel_service.py` | **not yet** | Pending (Phases B–C) |
| Flutter screens, repositories, `api_client.dart`, `saas_auth_service.dart`, `database_helper.dart` | **not yet** | Pending |
| CI workflows, Git history secret scan | **not yet** | Pending |

## Critical vulnerability register

| ID | Finding | Severity | Status |
|---|---|---|---|
| V-01 | `login` auto-created Super Admin / vendor accounts for designated emails with passwords `123`, `123456`, `AdminDevSecure#2026`, etc. | Critical | **Fixed** — branch removed; tests prove all former passwords fail |
| V-02 | Login overwrote the stored hash with the backdoor password when a designated account's hash did not match | Critical | **Fixed** (test: hash is not reset) |
| V-03 | `init_default_data` re-created/reset two Super Admins (`123`) on **every startup** | Critical | **Fixed** — no admin seeded; legacy accounts with a known password are locked at startup |
| V-04 | `LICENSE_MASTER_SECRET` default and identical HMAC secret + tamper salt compiled into the Flutter client → licenses forgeable by anyone with the app | Critical | **Fixed in code** — Ed25519; client holds public keys only. **Old licenses must be re-issued** (see migration) |
| V-05 | Default `SECRET_KEY` committed; production could run on it | Critical | **Fixed** — no default; production refuses to start |
| V-06 | CORS allowed any `*.vercel.app` origin with credentials; hardcoded origin list | High | **Fixed** — exact origins from env only |
| V-07 | 24 h access tokens, no issuer/audience/type validation | High | Partly fixed — 30 min default (≤60 enforced in prod), iss/aud/typ/jti validated. **Refresh-token rotation not built yet (Phase B)**; clients must re-login every 30 min until then |
| V-08 | Revocation check used undefined `datetime` (500 on any token after "logout all"); same-second tokens survived logout-all | High | **Fixed** (found by new test) |
| V-09 | Passwords stored with bcrypt, min length 6–8, no breach/common-password check | Medium | Argon2id (OWASP params), legacy bcrypt verified and upgraded on next login; policy ≥10 chars, rejects known/common |
| V-10 | No brute-force protection; unknown-user vs wrong-password distinguishable by timing | Medium | Per-account lockout (5 / 15 min) + equalized work + per-IP rate limits on login, MFA, register, refresh, forgot/reset (in-memory: single instance only; use a shared store before scaling out) |
| V-11 | Readiness/500 responses leaked exception text and DB error strings | Medium | Fixed — generic message + correlation id; details only in server logs |
| V-12 | `/auth/register-vendor` lets any anonymous caller pick `plan_id` (e.g. `pro_max`) with no payment | High | **OPEN** — needs the subscription/payment flow (Phase C/D). Existing tests depend on it |
| V-13 | Local `backend/.env` (untracked, never committed) holds production-style values incl. an admin password | High | **Operator action:** treat as exposed to anyone with this machine; rotate DB, JWT, Razorpay and admin credentials. I did not read the values |
| V-14 | Legacy Flask `app.py`: hardcoded `secret_key`, license salt, default admin password `1234`, key-generation route reachable by URL | High | Not deployed by current config. **Recommend deleting from the repo after you confirm nothing runs it**; not removed yet |
| V-15 | Secrets that were ever committed (listed above) remain in Git history | High | **OPEN** — treat as compromised: rotate, do not rely on file deletion. History scan not yet done |
| V-16 | No MFA, no refresh rotation, no device/session list, Super Admin not forced to MFA | High | **Fixed in Phase B (backend + Flutter)**: rotating refresh tokens with reuse detection, session list/revoke, TOTP MFA + one-time recovery codes, mandatory MFA for Super Admin. WebAuthn/passkeys not done |
| V-17 | Flutter stored the access token in SQLite/IndexedDB metadata | High | **Fixed** — tokens are memory-only; legacy keys are wiped on logout. Cost: sign-in again after app restart until native secure storage is added |

## What changed in Phase A

Backend: `config.py` (no secret defaults, `validate_production_config`), `security.py` (Argon2id, JWT iss/aud/typ/iat_ms),
`deps.py` (`get_authenticated_user` / `get_current_user` with forced-password-change gate), `auth.py` (backdoor removal, lockout,
audit events, `POST /auth/change-password`), `init_db.py` (`bootstrap_super_admin`, `quarantine_compromised_accounts`),
`cli.py` (new), `license_service.py` + super-admin license endpoint (Ed25519), `main.py` (exact CORS, security headers,
generic errors, docs hidden in production), `render.yaml`, `.env.example`.
Frontend: `offline_license_service.dart` (Ed25519 via `cryptography`, public keys only, expiry + clock-rollback handling),
tests and a test-only key issuer.

## Operator runbook for the live deployment (required before the next deploy)

1. Rotate `SECRET_KEY`, Atlas DB user password, Razorpay keys/webhook secret.
2. Create a license key pair: `python -m app.cli generate-license-keypair` (run locally; keep the private key out of chat/Git).
   Set `LICENSE_SIGNING_PRIVATE_KEY` in Render; build Flutter with `--dart-define=LICENSE_PUBLIC_KEYS=...`.
3. Set `ALLOWED_ORIGINS` to the exact production frontend origin(s) (HTTPS).
4. Deploy. On first start the legacy `dhanush`/`superadmin`/demo accounts that still use a known password are locked and audited.
5. Create the Super Admin: `python -m app.cli bootstrap-super-admin --email <you>` (hidden prompt), or
   `python -m app.cli reset-password <email>` for an existing locked account. You will be forced to change the password at first login.

## Verification (actual results)

- Backend: `pytest` — 108 passed (29 pre-existing + 59 in `tests/test_security_hardening.py` + 20 in `tests/test_sessions_mfa_crypto.py`).
- Flutter: `flutter test` — 46 passed (incl. 13 Ed25519 license tests and 6 session/MFA/refresh tests). `flutter analyze` — 0 errors, 87 warnings/infos (unused imports etc.; none in the license files; not triaged against `main`).
- Not run: dependency vulnerability scan, static analysis (bandit), live-deployment verification, MongoDB-backed (non-mock) tests.

## Phase B (in progress) — what is done and what is not

Done and tested: refresh-token rotation (single-use, hashed at rest, reuse revokes the session), server-side sessions
(`sid` claim checked on every request, list/revoke own sessions, absolute 30-day cap), logout/logout-all/password-change/MFA-change
invalidation, TOTP MFA (secret AES-256-GCM-encrypted at rest, replay-protected, lockout on repeated failures), 10 one-time recovery codes
(stored as hashes), mandatory MFA for Super Admin (enforced in `get_current_user`; Super Admin cannot disable it), AES-256-GCM envelope
encryption module with key ids, AAD binding and `rewrap()` rotation, `reset-mfa` / `generate-data-key` CLI commands, Flutter
MFA login step, forced password-change + MFA-enrollment screen, single-flight refresh-and-retry in `ApiClient`.

Also done (second Phase B pass): password reset (emailed one-time code, hashed at rest, 30 min, newest code supersedes older, a weak choice does not burn the code,
ends all sessions, clears lockout, no account enumeration, Super Admin excluded so their recovery stays CLI-only), password-change notification emails,
HIBP breached-password screening (k-anonymity, fails open), per-IP rate limiting with spoof-resistant client-IP derivation (`TRUSTED_PROXY_HOPS`), Flutter "Forgot password?" dialog.
Tests: backend 122 (14 new), Flutter 48.

**Not done (do not rely on):** WebAuthn/passkeys; **email delivery is untested against a real SMTP server** (needs SMTP_* set; without them reset codes cannot be delivered);
refresh persistence in OS secure storage (flutter_secure_storage) and secure-cookie web sessions (needs a backend-for-frontend decision — the web build
currently holds tokens in memory, so a page reload signs the user out); SQLCipher/DPAPI for the Windows local DB (native plugin; needs a Windows build/verification pass); KMS-held KEK (the keyring is an env secret);
applying field encryption to customer/tax/employee data (Phase C, when those models are reworked); encrypted backups; shared-store rate limiting for multi-instance deployments.

## Phase C (in progress) — billing, inventory, payments, tenant/branch scoping

Endpoints now audited: `billing.py`, `payments.py`, `payment_service.py`, `devices.py`, `filters.py`, `invoice_templates.py`, `excel.py` (scoping only), `users.py`.
Still **not** audited line-by-line: `catalog.py`, `tenants.py`, `reports.py`, `migration.py`, `entitlement_service.py`, `excel_service.py`, `super_admin.py` (beyond licenses), Flutter repositories.

| ID | Finding | Severity | Status |
|---|---|---|---|
| V-18 | Invoice number = "latest + 1" read: concurrent requests collide; the unique index then failed the insert **after stock was already decremented** (stock lost, 500) | High | Fixed: atomic counter, stock reserved first and released on failure |
| V-19 | Stock check-then-decrement: concurrent sales could oversell | High | Fixed: conditional atomic `$inc` |
| V-20 | Idempotency was check-then-insert on a non-unique index: duplicates double-deducted stock | High | Fixed: unique partial index + claim/compensate |
| V-21 | Return and void were not atomic and could both run on one invoice: stock restored twice; return restored stock even when tracking was DISABLED | High | Fixed: atomic claim, restore exactly the net deducted amount |
| V-22 | Any authenticated user (e.g. inventory staff) could edit unpaid invoices | High | Fixed: permission by invoice state |
| V-23 | Unit price, tax rate and discounts taken from the client: a cashier could sell at price 1 / tax 0 | High | Fixed: catalog authoritative; override/discount need permissions |
| V-24 | `branch_id` from client not validated; no branch scoping on list/get/void/return/edit/audit-log | High | Fixed (empty `branch_ids` still means unrestricted) |
| V-25 | Invoice search interpolated user text into `$regex` (ReDoS/regex injection); unbounded `limit` | Medium | Fixed: escaped, `limit<=100` |
| V-26 | Webhook recorded the event **before** processing (a failure lost the payment forever), had a find-then-insert replay race (500), crashed on non-ASCII signatures, ignored invoice state/currency, and crashed (not failed closed) with no secret | High | Fixed |
| V-27 | `create-order` accepted any amount and the order was a local fake (real payments could not complete) | High | Fixed: amount == balance; real Orders API call; mock only in dev/test |
| V-28 | Device/product plan limits read `tenant.subscription_plan_id`, a field nothing sets, so **every tenant was limited as "basic"** | Medium | Fixed (uses `plan_id`); paid tenants now get their real limits |
| V-29 | Mutations by id only (devices, filters, templates, excel) after a tenant-scoped read | Low | Hardened: tenant added to every mutation filter |
| V-30 | Flutter calls `GET /billing/invoices/{id}` which did not exist | Medium (functional) | Endpoint added (tenant+branch scoped) |
| V-31 | Invoice templates accept `custom_css` (arbitrary CSS stored) | Medium | **OPEN** — Phase D (designer/PDF schema) |
| V-32 | Audit logs are plain writable collections; no hash chain | Medium | **OPEN** |
| V-33 | No encrypted backups / verified restore | High (availability) | **OPEN** |

Tests: backend 148 passing (+26 in `tests/test_billing_integrity.py`; 9 of them fail against the pre-Phase-C billing code, confirming they detect the original bugs). Concurrency tests use an in-memory mock and do not prove behaviour under parallel load on real MongoDB. See `docs/INVENTORY_AND_BILLING_INTEGRITY.md` for design and residual risks.

## Phase C, second pass — items previously listed as "not done"

| ID | Finding / item | Status |
|---|---|---|
| V-32 | Audit logs were plain writable collections | **Done (tamper-EVIDENT, not immutable)**: per-scope SHA-256 hash chain, unique `(scope, seq)`, every audit write goes through `services/audit.py` (secret-looking keys are dropped), Super Admin `GET/POST /super-admin/audit-logs/verify` and `/head`. A database operator with full write access can recompute the chain or truncate its tail; save `head` externally and use a DB role without update/delete on `audit_logs` to close that. Records written before this change are unchained |
| V-33 | No encrypted backups / verified restore | **Done (server side)**: AES-256-GCM envelope per backup bound to tenant+id, chunked, SHA-256 of ciphertext, read-back verification, owner-only API, encrypted download (bearer auth, no URL tokens), restore preview + single-use 10-minute token + automatic PRE_RESTORE safety backup + automatic rollback, foreign-tenant records refused, retention, daily scheduler with a cross-instance lease. **Not done:** Flutter UI, and local (offline SQLite) encrypted backups |
| V-31 | Template `custom_css` / unvalidated component settings | **Fixed**: raw CSS rejected, component ids and setting keys/values whitelisted, https-only URLs, hex colours, font allow-list. The PDF renderer that must *use* the template is Phase D |
| — | Customer/PII field encryption | **Done for**: customers (phone, email, address, tax id) and invoice customer phone/address/tax id, with HMAC blind indexes for exact-match search. Business tax id is public on invoices and employees hold no sensitive fields beyond login email, so those are intentionally not encrypted. **Trade-offs:** name stays searchable plaintext; phone/email match exactly, not partially; invoices created before this change stay plaintext until `python -m app.cli encrypt-existing` is run |
| — | Partial payments, refunds, customer balances | **Done**: append-only `invoice_payments` ledger, status derived (PENDING/PARTIAL/PAID/REFUNDED/REFUND_DUE), overpayment and over-refund refused, idempotent, concurrency-safe, gateway captures settle only the remaining balance, legacy invoices backfilled on first touch, customer balances + credit limit derived from invoices. **Not done:** credit notes as separate documents, multi-currency, customer statements/PDF |
| V-34 | Excel import: ZIP bomb, macros, unbounded rows/memory, float money, substring header matching, non-atomic, partial commits, formula injection on export, regex search | **Fixed** (see `test_excel_hardening.py`); preview (`dry_run`), history, error-report download, all-or-nothing with rollback |
| V-35 | Migration: upserts overwrote live data, trusted client totals/ids, `$ne` id injection, no limits, not atomic | **Fixed**: additive-only, strict typed records, 422 on any bad record, plan limit, opening-balance ledger, counter bump, rollback, dry run |
| V-36 | Reports: no branch scoping, 500 on bad dates, dropped last second | **Fixed** |
| V-37 | Entitlements: ambiguous alias, `*` granting unknown ids, naive-datetime crash, no subscription expiry | **Fixed**; expired subscriptions become read-only (reads/exports work, writes return 402) after a 7-day grace; data is never deleted |
| V-38 | Catalog: lost-update on stock adjust, cost price visible to cashiers, no barcode uniqueness, no product limit, regex search | **Fixed** |
| V-39 | Tenant settings accepted any dict (mass assignment); branch limit unenforced | **Fixed**: typed whitelist, partial merge, audited; branch plan limit enforced atomically |

Review method note: the Excel and migration/entitlement/reports reviews were first done by two independent read-only reviewers; I verified each finding against the code before acting and did not apply any that I could not reproduce or reason about. Findings I judged not worth changing: Super Admin "platform" tenant context (migration now refuses it; other tenant endpoints return empty results), CGST/SGST 50/50 split in the summary report (a presentation choice that needs a tax-jurisdiction decision from you).

Verification: backend **203 passed**, bandit clean at medium+ severity, pip-audit: no known vulnerabilities in `requirements.txt`; Flutter **48 passed**. Not verified: behaviour against real MongoDB Atlas under load, real SMTP, live Razorpay, live deployment.

## Still open (honest list)
Flutter screens for customers, backups, payments/refunds and the invoice designer; PDF rendering from the saved template (Phase D); WebAuthn; OS secure storage for the refresh token; SQLCipher/DPAPI for the Windows database; managed KMS for the key ring; multi-document transactions around sale/stock/invoice (documented crash window); shared-store rate limiting; Git-history secret scan and secret rotation (yours to do); live-site verification.

## Per-business payment gateways
The platform-wide Razorpay settings (`RAZORPAY_KEY_ID/SECRET/WEBHOOK_SECRET`) were removed: one shared gateway cannot serve many independent businesses and would
have made the platform the holder of everyone's payment credentials. Each business now saves its own keys (validated with the provider, encrypted with
AAD bound to business+provider+field, never returned), gets its own unguessable webhook address and its own webhook secret, and the payment lookup in the
webhook is scoped to that business. Providers are pluggable (`payment_service.PROVIDERS`); only Razorpay is implemented. 210 backend tests pass.
Open: Flutter settings screen; additional providers (Stripe, PayU, Cashfree…) need an adapter each; the old shared webhook route no longer exists, so any webhook
previously registered with Razorpay must be re-registered per business.
