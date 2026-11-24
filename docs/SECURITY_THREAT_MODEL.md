# Security Threat Model (initial)

Assets: tenant business/financial records, credentials and sessions, license signing key, payment webhooks, platform control plane (Super Admin).

Actors: anonymous internet client; authenticated tenant staff (cashier/manager/owner); a malicious tenant; a malicious or compromised Super Admin session;
a customer with the offline installer (full control of their own machine); someone holding a leaked repository copy or old build.

## Trust boundaries
Flutter client (untrusted) → FastAPI on Render (trusted, enforces auth/tenant/feature) → MongoDB Atlas. Offline client ↔ nothing (self-contained) except one-way signed license tokens.

## Threats and status (STRIDE-style)

| # | Threat | Control | Status |
|---|---|---|---|
| T1 | Credential stuffing / guessing | Argon2id, policy, per-account lockout | Partly (no IP/global rate limit, no MFA) |
| T2 | Backdoor / default credential login | Removed; legacy accounts locked; tests | Done |
| T3 | Token theft / replay | 30 min lifetime, revocation list, logout-all, password-change cutoff | Partly (no refresh rotation; tokens still held by client) |
| T4 | Forged offline license | Ed25519, public key only in client | Done in code; needs key rollout |
| T5 | Cross-tenant access (IDOR/BOLA) | Tenant from server-side user record, not client | **Not yet audited per endpoint** |
| T6 | Privilege escalation via role/permission claims | `deps.py` reads role/permissions from DB, not token | Done for auth layer; endpoint review pending |
| T7 | Anonymous self-upgrade to paid plan | — | **Open (V-12)** |
| T8 | Info leakage via errors | Generic 500 + correlation id | Done |
| T9 | CORS abuse | Exact origins, no wildcard | Done |
| T10 | Payment webhook forgery/replay | Fails closed without secret (settings no longer default); signature/replay logic not yet re-reviewed | Pending |
| T11 | Malicious uploads (XLSX bombs, formula injection) | — | Pending |
| T12 | Data at rest exposure (Atlas, local SQLite, backups) | Atlas encryption at rest to be verified; no app-level encryption yet | Open |
| T13 | Secrets in Git history | — | Open (V-15) |
| T14 | Offline user rolls back clock / copies DB | Clock tolerance, machine check | Mitigated, not eliminated (physical control) |

Residual risk statement: an offline-standalone user controls their device and can in principle patch the client binary; licensing deters casual copying and forging, it does not stop a determined reverse-engineer.
