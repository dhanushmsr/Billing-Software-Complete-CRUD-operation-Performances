# Universal Billing SaaS Backend

FastAPI multi-tenant cloud SaaS backend powering the online tier of the Universal Billing & Business Management Platform.

## Features
- Multi-tenancy with strict tenant isolation.
- Role-Based Access Control: Super Admin, Vendor Owner, Manager, Cashier.
- Dynamic subscription tiers (Basic, Pro, Pro Max) with backend seat limit enforcement.
- Integer-only Money arithmetic (zero floating-point drift).
- Razorpay payment provider adapter & HMAC-SHA256 verified webhooks.
- Offline-to-SaaS migration import with SHA-256 seal verification.
