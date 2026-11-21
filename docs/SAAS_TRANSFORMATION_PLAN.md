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
