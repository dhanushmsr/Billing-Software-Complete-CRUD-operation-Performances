# Universal Billing SaaS Transformation Plan

## Goal

Evolve the existing SmartBill Pro desktop billing application into a multi-tenant, industry-configurable billing and business-management SaaS platform.

Target stack:
- Flutter (Dart, Material 3) for mobile, tablet, desktop and web clients.
- FastAPI + Pydantic for backend APIs.
- MongoDB Atlas for document storage.
- Provider adapters for vendor-owned payment gateways.
- Docker-based development and deployment.

This document is the initial architecture and migration plan. It is not a claim that the SaaS features have already been implemented.

## 1. Repository audit — observed current state

Repository: `dhanushmsr/Billing-Software-Complete-CRUD-operation-Performances`
Default branch at audit: `main`
Current application appears to be a single-business, local/offline desktop-oriented Flask application.

Inspected files:
- `app.py`
- `requirements.txt`
- `templates/index.html`
- `templates/billing.html`
- `templates/admin.html`
- `templates/inventory.html`
- `templates/setup.html`
- `templates/login.html`
- `templates/reset.html`

Observed implementation:
- Flask 3.0.0, Flask-SQLAlchemy and SQLAlchemy.
- SQLite database stored beside the executable when packaged.
- Jinja templates with HTML/CSS/JavaScript for the current UI.
- PyInstaller path compatibility and FlaskWebGUI dependency.
- Existing Product, Company, Sale and SystemSetting models.
- Existing flows for product CRUD, billing, bill search, sales history, exchanges, inventory and basic daily sales reporting.
- Existing receipt printing is oriented around a fixed 104mm thermal layout.
- Existing company setup includes machine/hardware binding.

Important issues to address before any production SaaS release:
- A fixed Flask secret key and fixed secret salt are present in source.
- Default admin and recovery credentials are initialized in application code.
- Passwords/settings are stored directly rather than using a modern password-hashing and secret-management approach.
- Monetary values use floating-point columns and client-provided totals are accepted in sale processing.
- Sale edit/exchange/delete paths modify or remove historical sales and stock directly; this is not a safe immutable financial ledger.
- Several state-changing routes need consistent authentication, authorization, CSRF/idempotency and input validation.
- The current single-company and machine-lock design does not provide tenant isolation or cloud subscription management.
- Product, sale and company models do not yet cover branches, users, roles, subscriptions, payment records, custom fields or industry-specific attributes.

Do not copy current hardcoded credentials or secret material into the new platform. Rotate/remove exposed secrets as part of the security remediation.

## 2. Target application boundaries

### A. Super Admin Console
Platform-owner-only administration:
- Vendor onboarding, verification, activation, suspension and support.
- Subscription plan CRUD and pricing/duration configuration.
- Trial, renewal, cancellation and grace-period management.
- Configurable entitlements: active manager seats, branches, modules, storage and premium capabilities.
- Platform subscription payment reconciliation and revenue analytics.
- Global industry templates, feature catalogue, announcements and audit logs.

### B. Vendor / Business Owner Workspace
Each vendor owns an isolated tenant/business:
- Business profile, tax profile, branches and business settings.
- Sales, billing, invoices, customers, suppliers, purchases, inventory and expenses.
- Business analytics and reports.
- Payment provider connections and invoice template designer.
- Employee and manager creation, role assignment and permission configuration.
- Industry profile and custom fields/workflows.

### C. Manager / Employee Workspace
- Vendor-invited accounts, assigned branch and role.
- Fine-grained permissions enforced by the API.
- Cashier, manager and custom roles.
- Subscription seat limits enforced on the server, not just hidden in Flutter.

## 3. Subscription and entitlement model

Plans such as BASIC, PRO and PRO MAX must be data-driven, not hardcoded in business logic.

Initial sample limits:
- BASIC: up to 2 active manager accounts.
- PRO: up to 5 active manager accounts.
- PRO MAX: up to 25 active manager accounts.

Super Admin must be able to change these values and feature entitlements without a code deployment.

Entitlements should be checked centrally on every protected backend action. Define behaviour for upgrades, downgrades, expired plans, grace periods and over-limit existing accounts.

## 4. Core architecture

Recommended modular FastAPI services:
- identity: authentication, sessions, invitations and password recovery.
- tenancy: tenants, businesses, branches and tenant context.
- authorization: roles, permissions and policy checks.
- subscriptions: plans, subscriptions, usage and entitlements.
- catalog: products, categories, units, variants and custom attributes.
- inventory: stock balances, batches and immutable stock movements.
- customers and suppliers.
- sales: carts, invoices, returns, exchanges and credit notes.
- payments: payment intents, receipts, refunds, settlements and webhooks.
- templates: invoice layouts, paper sizes and rendering.
- reporting: tenant-scoped analytics and exports.
- notifications: email, SMS and supported WhatsApp integrations.
- audit: append-only audit events.

Flutter clients should be separated by feature and role, while reusing design-system components and API clients. A role-aware navigation menu is a presentation convenience only; backend policy checks remain authoritative.

## 5. MongoDB document design principles

Initial collections to evaluate:
- platform_admins
- tenants
- businesses
- branches
- users
- memberships
- roles
- permission_sets
- plan_definitions
- subscriptions
- entitlement_snapshots
- products
- product_categories
- inventory_balances
- stock_movements
- customers
- suppliers
- invoices
- invoice_lines
- payment_records
- refunds
- purchase_orders
- expenses
- invoice_templates
- business_configurations
- custom_field_definitions
- audit_events
- webhook_events
- support_tickets

Every tenant-owned document must carry a validated tenant identifier. Repositories must require tenant context and prevent unscoped cross-tenant queries. Use compound indexes beginning with tenant identity for common tenant-scoped access patterns.

Avoid unbounded arrays and giant per-business documents. Keep invoices, payments and stock movements as separate documents. Use MongoDB transactions for multi-document operations where the deployment topology supports them. Use schema versioning and migration scripts for document evolution.

## 6. Financial correctness and auditability

- Use Decimal128 or integer minor units for monetary values; never binary floating-point arithmetic.
- Recalculate prices, discounts and taxes on the backend from trusted product and tax configuration.
- Use idempotency keys for payment and bill submission endpoints.
- Use append-only payment and stock movement records.
- Do not silently overwrite issued invoices. Preserve the issued snapshot and use controlled cancellation, refund, return, credit-note or debit-note flows with reason, actor and timestamp.
- Make stock changes atomic and traceable.
- Verify gateway webhooks using provider signatures and reconcile payment status server-side.
- Separate SaaS subscription collections/payments from vendors' customer payment collections.

## 7. Customization and industry extension strategy

Build a shared configurable core with industry packs.

Initial packs:
- Pharmacy: batch, expiry, manufacturer, composition, prescription-related fields and pharmacy workflow.
- Supermarket: barcode, weighed goods, unit conversion, promotions and fast POS.
- Fashion: size/colour variants, variant stock and exchanges.
- Restaurant: menus, modifiers, tables, kitchen tickets and ingredient consumption.
- Electronics: serial/IMEI tracking where applicable, warranty and service history.
- Wholesale: bulk price lists, credit terms and purchase/distribution workflows.
- General/custom: custom fields, forms, invoice layouts and configurable reports.

The configuration engine should define field type, validation, visibility, editability, indexing/reporting support and applicable modules. Industry packs should provide validated defaults, not separate copies of the entire application.

## 8. Payment provider architecture

Use a provider interface rather than embedding one gateway throughout the codebase.

Initial provider integration candidate: Razorpay, subject to its current merchant onboarding and product capabilities.

Support:
- Vendor-owned gateway connection and credential handling.
- UPI and bank transfer details.
- Provider-supported static/dynamic QR flows.
- Payment initiation, status verification, refunds and webhooks.
- Settlement and reconciliation records.

Never store raw gateway secrets in Flutter or plaintext database fields. Encrypt credentials at rest and restrict access. Never mark a transaction paid solely from a client callback.

## 9. Migration phases

### Phase 0 — Baseline and safety
- Preserve the existing `main` branch.
- Create a migration branch.
- Inventory all routes, templates, static assets and current data.
- Add automated tests around current billing behaviour.
- Remove hardcoded secrets and default credentials from the new architecture.
- Define a backup/export path for existing SQLite data.

### Phase 1 — Architecture and API foundation
- Establish FastAPI project and configuration.
- Establish MongoDB Atlas connection and indexes.
- Implement health checks, structured logging and API error conventions.
- Implement authentication, tenant context and authorization primitives.
- Document API contracts.

### Phase 2 — SaaS control plane
- Super Admin identity and console.
- Vendor onboarding.
- Plan management, subscriptions and entitlement checks.
- Vendor owner and manager invitations.
- Tenant isolation tests.

### Phase 3 — Flutter foundation
- Flutter application structure and design system.
- Authentication and role-aware routing.
- Super Admin, Vendor and Manager navigation shells.
- Responsive desktop/tablet/mobile layouts.
- API client, state management and error/loading/empty states.

### Phase 4 — Core business workflows
- Product catalogue, customers and suppliers.
- Billing/POS, invoices, payments and receipts.
- Inventory movements, purchases and returns.
- Reports and audit history.
- Import/export and data migration utilities.

### Phase 5 — Customization studio
- Business onboarding and industry selection.
- Configurable modules and custom fields.
- Invoice designer and supported paper sizes.
- Custom roles, dashboards and workflows.

### Phase 6 — Industry packs and integrations
- Deliver industry packs incrementally.
- Integrate payment providers using sandbox/test accounts first.
- Add printers, barcode devices and notifications.
- Validate local compliance requirements for each industry and jurisdiction.

### Phase 7 — Production hardening
- Automated unit, integration and end-to-end tests.
- Tenant-isolation and permission tests.
- Payment webhook replay/idempotency tests.
- Load and backup/restore tests.
- Monitoring, alerting, deployment and rollback documentation.

## 10. Immediate next engineering tasks

1. Complete a route/model/template/static asset inventory.
2. Identify and document all existing CRUD and billing workflows.
3. Add regression tests for existing calculations and stock behaviour.
4. Define target API contracts and MongoDB document schemas.
5. Implement the FastAPI foundation in a separate backend directory.
6. Implement tenant identity and authorization before exposing business APIs.
7. Build Flutter shells for Super Admin, Vendor and Manager.
8. Migrate one vertical slice end-to-end (vendor onboarding → product → bill → payment record → invoice output) before expanding.

## 11. Acceptance criteria for the first SaaS foundation

- A platform admin can create and manage a subscription plan.
- A vendor can register and receive a tenant-isolated workspace.
- The vendor owner can invite a manager.
- Manager seat limits are enforced by backend entitlement checks.
- A manager cannot access owner-only settings or another tenant's records.
- All API reads and writes are tenant-scoped.
- No production secret or default password is committed to source control.
- Existing billing behaviour is documented and covered by regression tests before migration.
- A basic Flutter client can authenticate and call the FastAPI service.

## Working rule

Work in small, reviewable increments on this migration branch. Do not delete the legacy Flask application until the replacement flows are tested and the existing business data has a verified migration path. Do not claim a module is complete until its backend, Flutter UI, permissions, tests and error states are implemented.


## 12. Dual-mode product: Online SaaS and Offline Standalone

The product must support two intentionally different operating modes from one shared product codebase. Do not build two unrelated applications and do not make offline mode depend on cloud authentication, subscription checks or an internet connection.

### 12.1 Mode selection and product boundaries

At first launch, present a clear setup choice:
- **Online SaaS** — create/sign in to a cloud account and create or join a tenant. Requires connectivity for account setup and cloud operations.
- **Offline Standalone** — set up one local business on this device. One owner/operator account only; no manager or employee accounts, no team invitations, no SaaS subscription and no cloud dependency for daily work.

Persist the selected mode in a validated local installation configuration. Do not infer the mode from whether a network request happens to fail. A temporary internet outage in Online SaaS mode is an offline-connectivity condition, not an automatic conversion to Standalone mode.

Provide an explicit, deliberate migration path from Standalone to Online SaaS. Explain what data will be uploaded, preview the migration, back up the local database first, require owner confirmation, and report conflicts or failures. Never upload local business data without explicit consent. Do not promise automatic reverse migration from cloud to local unless a safe export/import workflow is implemented.

### 12.2 Offline Standalone capabilities

Offline Standalone is intentionally a single-user, single-business experience:
- One local owner/operator profile and local authentication.
- One business profile; no branches, staff, managers, invitations or role/seat administration.
- Product and category management.
- Customer and supplier records where useful.
- Create, print, search and review bills/invoices.
- Local inventory balances and traceable stock movements.
- Sales history, returns/corrections through controlled records, and basic reports.
- Invoice branding and supported paper sizes/printer settings.
- Local data export, backup and restore.
- Optional local device integrations such as barcode scanners and supported thermal printers.

Do not show disabled SaaS features as broken controls. Hide irrelevant team, subscription, cloud analytics and platform administration screens in Standalone mode. Clearly label features that inherently require a network, such as hosted payment gateway checkout, remote multi-device access, cloud backup and online notifications. Local UPI QR or bank details printed on an invoice may be supported as display information, but do not claim a payment has been verified merely because a QR was shown or a customer says they paid.

### 12.3 Offline architecture and storage

- Use a local durable database for Standalone mode. Prefer SQLite for the initial implementation because the legacy application already uses SQLite and it is suitable for a single-device, single-user installation.
- Keep database access behind repository/service interfaces so business workflows do not depend directly on a specific database implementation.
- Use migrations, schema versioning, backups and restore validation. Do not store the entire business in one JSON blob.
- Do not require MongoDB Atlas, FastAPI availability, cloud login, DNS or internet access to open the Standalone app or create a local invoice.
- Keep secrets and local credentials out of source control. Hash passwords using a modern password hashing library; never store plaintext passwords.
- Store money using integer minor units or a suitable decimal type; do not use binary floating point for financial calculations.
- Generate invoice numbers safely on the local device and prevent accidental duplicates within that business.
- Use transactions for invoice creation and corresponding stock movements. Preserve issued invoice history; correct mistakes with traceable cancellation/credit/return records rather than silently deleting issued financial records.
- Provide clear backup/export and restore flows. A backup should be versioned, integrity-checked and protected appropriately.

### 12.4 Online SaaS capabilities

Online SaaS retains the multi-tenant model defined above:
- Super Admin controls platform vendors, subscription plans, entitlements and support.
- Vendor owner controls business settings, branches, staff, managers and granular permissions.
- Managers/employees use only assigned branches and authorized modules.
- Cloud API, MongoDB tenant-scoped data, subscription enforcement, payment provider integrations, cloud backup and multi-device access.
- All authorization and tenant isolation checks are enforced by FastAPI, never only by Flutter navigation or visibility rules.

The plan's sample Basic/Pro/Pro Max seat limits apply only to Online SaaS subscriptions. They must not restrict Offline Standalone.

### 12.5 Shared domain logic, separate adapters

Keep the core business rules shared where practical (product pricing, tax calculation, invoice validation, stock movement rules, invoice rendering inputs). Use separate infrastructure adapters:
- Online: Flutter client → FastAPI → MongoDB Atlas and provider integrations.
- Offline: Flutter client → local application services/repositories → local SQLite database.

Do not make the Flutter app call MongoDB directly. Do not embed cloud credentials or payment gateway secrets in the client. The offline app must not start a local FastAPI server merely to simulate cloud operation unless there is a demonstrated technical need.

For the first migration, keep the existing Flask/SQLite application intact while building and testing the new Flutter offline slice. Reuse and migrate legacy data only through an explicit, tested import tool. Do not delete or overwrite the original database during migration.

### 12.6 Connectivity and synchronization policy

Offline Standalone has no background synchronization and no cloud account. Online SaaS may support a carefully scoped offline work queue only after core online workflows are stable:
- Cache only data explicitly needed by an authorized user/device.
- Queue permitted operations with stable client-generated IDs and idempotency keys.
- Track pending, synced, rejected and conflict states.
- Revalidate permissions, subscription entitlements, prices, taxes, stock and invoice numbering on the server during sync.
- Never assume a locally queued payment is confirmed.
- Do not silently overwrite server records during conflict resolution.
- Define which workflows are allowed offline and which require live server confirmation.
- Protect cached business data and provide device sign-out/revocation behaviour.

Do not mix this optional Online SaaS connectivity queue with the simpler Offline Standalone product mode.

### 12.7 Mode-specific acceptance tests

Offline Standalone must pass all of these:
1. Fresh install can be configured without internet.
2. App can be closed and reopened without internet and retain its data.
3. A single owner can create products and invoices, update stock transactionally, print/export invoices and view local reports without network access.
4. No manager/team/subscription setup is required or exposed.
5. Backup and restore work on a clean installation and preserve invoice and stock history.
6. No network request is required for core daily billing.
7. An interrupted or failed backup/import does not corrupt the source database.

Online SaaS must pass all of these:
1. Vendor onboarding and subscription entitlement checks are enforced server-side.
2. Owner can create managers and assign branch-scoped permissions.
3. Cross-tenant access is rejected by API tests.
4. Cloud outage is shown as a connectivity issue and does not silently change the installation mode.
5. A vendor's plan limits do not affect Standalone mode.
6. Standalone data is never uploaded until the owner explicitly starts and confirms migration.

### 12.8 Revised delivery order

1. Preserve and regression-test the existing Flask/SQLite app.
2. Define shared business rules and storage interfaces; document the local SQLite schema and migration strategy.
3. Build Flutter + local SQLite Offline Standalone vertical slice first: setup → product → invoice → stock movement → print/export → report → backup/restore.
4. Validate that the slice works with networking disabled and after app restart.
5. Build FastAPI + MongoDB online foundation and SaaS identity/tenant/roles/subscriptions.
6. Build the Online SaaS Flutter experience and vendor/manager workflows.
7. Add explicit Standalone-to-SaaS migration tooling with preview, backup, consent and idempotent import.
8. Consider limited offline queueing for Online SaaS only after server-side workflows and conflict rules are proven.

**Product principle:** Offline Standalone is a complete, useful single-person local billing product, not a crippled SaaS trial. Online SaaS is the team-based, multi-branch, subscription-managed cloud product. Both share the product vision and business rules, but each has an architecture appropriate to its operating mode.
