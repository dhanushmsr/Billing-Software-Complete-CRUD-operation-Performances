# Deployment runbook — Phases A–C (Render backend, Vercel frontend)

**Read this before merging to `main`.** The new backend refuses to start in production without the settings below,
and it locks legacy accounts that still use a known password. Do the steps in this order.

## 0. What happens on the first successful start
- Legacy accounts (`dhanush`, `superadmin`, demo vendor…) whose password is still a previously hard-coded one are **locked** and audited.
  You regain access with the CLI (step 4). Nobody can log in as them until then.
- Old `SBILL-…` offline licenses stop working in the NEW desktop build (the old build keeps working until replaced).
- Access tokens are 30 minutes; web users sign in again after a page reload (tokens are memory-only).

## 1. Rotate and prepare secrets (you, locally; never paste into chat or Git)
```powershell
cd backend
python -m app.cli generate-license-keypair     # PUBLIC -> Flutter build, PRIVATE -> Render
python -m app.cli generate-data-key            # -> DATA_KEYRING value {"kek-1":"<value>"}
python -m app.cli generate-blind-key           # -> DATA_BLIND_INDEX_KEY
python -c "import secrets;print(secrets.token_urlsafe(48))"   # -> SECRET_KEY (new)
```
Also rotate: the Atlas database user password, Razorpay key/secret/webhook secret, and anything that was in the local `backend/.env`.

## 2. Render → service → Environment (set these; `sync:false` ones are never read from Git)
| Variable | Value |
|---|---|
| `ENV` | `production` |
| `SECRET_KEY` | new random value (≥32 bytes) |
| `MONGODB_URL`, `MONGODB_DB_NAME` | Atlas connection (rotated) |
| `ALLOWED_ORIGINS` | exact HTTPS Vercel origin(s), comma separated, no wildcards |
| `LICENSE_SIGNING_PRIVATE_KEY`, `LICENSE_SIGNING_KEY_ID` | from step 1 |
| `DATA_KEYRING`, `DATA_ACTIVE_KEY_ID` | `{"kek-1":"…"}`, `kek-1` |
| `DATA_BLIND_INDEX_KEY` | from step 1 |
| `REQUIRE_SUPER_ADMIN_MFA` | `true` |
| _(no payment variables)_ | The platform holds **no** payment-gateway keys. Each business owner enters their own in the app (Payment settings). **Do not** set `RAZORPAY_MOCK_ORDERS`. |
| `TRUSTED_PROXY_HOPS` | `1` |
| `SMTP_HOST`, `SMTP_USER`, `SMTP_PASSWORD`, `SMTP_FROM` | optional; without them password-reset emails are not sent (an admin resets passwords instead) |
| `BACKUP_INTERVAL_HOURS`, `BACKUP_RETENTION_COUNT` | `24`, `30` |

Keep a copy of `DATA_KEYRING` and `DATA_BLIND_INDEX_KEY` in a password manager. **If they are lost, encrypted customer data and backups cannot be recovered.**
Render's free plan sleeps and has one instance; the in-process scheduler and rate limiter assume a single instance.

## 3. Atlas
Confirm in the console: encryption at rest enabled, TLS ≥ 1.2, IP access list, and (recommended) a separate database user for the app without
rights to drop collections. For stronger audit protection give the app role no `update`/`delete` on `audit_logs` and `invoice_audit_logs`.

## 4. Deploy backend, then restore admin access
1. Merge to `main` (Render auto-deploys). Watch the deploy log: a missing/insecure setting stops start-up with a clear list (the previous version keeps serving).
2. In a shell with the **production** env vars:
```powershell
python -m app.cli reset-password dhanush@universalbilling.io     # or: bootstrap-super-admin --email <you> on a fresh database
python -m app.cli encrypt-existing                                # encrypts customer PII on old invoices
```
3. Sign in; you are forced to change the password and enrol an authenticator app (Super Admin MFA is mandatory). **Save the 10 recovery codes.**
4. Check `GET /ready` = ready, then in the app: Super Admin → audit-log verify returns `ok:true`; create a backup and confirm `VERIFIED`.

## 5. Frontend (Vercel) and desktop
- Vercel builds the Flutter web app from `main` (`vercel-build.sh`). Set the build env `API_BASE_URL` to the Render URL if it is not the default.
- Desktop standalone: build with `--dart-define=LICENSE_PUBLIC_KEYS='{"lic-key-1":"<PUBLIC key>"}'`, then re-issue each customer's license
  (Super Admin → licenses/generate, same machine id) **before** shipping the new installer.

## 6. Verify live
`/health`, `/ready`, log in as Super Admin (MFA), register a test business, create a product, bill an invoice, partial-pay it, create + verify a backup,
and confirm CORS only works from your Vercel origin. Roll back by redeploying the previous Render deploy; data written by the new version stays valid
(new collections/fields are additive).

## Payments are per business
- Cash, UPI, card terminal and bank transfer are recorded through the payment ledger and need no setup.
- To accept online payments, a business owner calls `PUT /api/v1/payments/gateway` with THEIR OWN Razorpay key id and secret. The keys are
  checked with Razorpay, stored encrypted, and never returned. The response gives that business a private webhook address
  (`/api/v1/payments/webhook/razorpay/<token>`) and, if no secret was supplied, a webhook secret shown once. The owner registers the address
  (with the site's domain in front) and the secret in their own Razorpay dashboard for the `payment.captured` and `payment.failed` events.
- A webhook can only settle payments created by the business whose address and secret it used.
- There is no Flutter screen for this yet; use the API (or the interactive docs in non-production) until the settings screen is built.
