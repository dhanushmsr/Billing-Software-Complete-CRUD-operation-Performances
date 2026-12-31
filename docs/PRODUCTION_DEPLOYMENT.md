# Production Deployment & Environment Guide

> [!WARNING]
> **Superseded for environment variables, authentication, and licensing.** Do not use deprecated variables (`RAZORPAY_KEY_ID`, `LICENSE_MASTER_SECRET`, `SUPER_ADMIN_PASSWORD`) or `ACCESS_TOKEN_EXPIRE_MINUTES=1440` listed below. Follow [DEPLOYMENT_RUNBOOK_PHASES_A-C.md](./DEPLOYMENT_RUNBOOK_PHASES_A-C.md) for current production setup.

This document defines the configuration, environment variables, build commands, and deployment topology for production hosting on Render (FastAPI) and Vercel (Flutter Web).

---

## 1. Environment Variable Reference

### Backend (Render Web Service)

| Variable | Required in Prod | Description | Safe Example / Placeholder |
| :--- | :--- | :--- | :--- |
| `ENV` | Yes | Deployment environment (`production` or `development`) | `production` |
| `DEBUG` | Yes | Enable detailed debug output (must be `false` in prod) | `false` |
| `PROJECT_NAME` | No | Service display name | `Universal Billing SaaS Platform` |
| `API_V1_STR` | No | Base API prefix | `/api/v1` |
| `SECRET_KEY` | **YES** | Cryptographically secure 256-bit JWT secret (>= 32 chars) | `<GENERATE_RANDOM_64_CHAR_HEX>` |
| `ACCESS_TOKEN_EXPIRE_MINUTES` | No | JWT session validity duration in minutes | `1440` (24h) |
| `MONGODB_URL` | **YES** | TLS-enabled MongoDB Atlas connection string | `mongodb+srv://<user>:<password>@<cluster>.mongodb.net/?retryWrites=true&w=majority` |
| `MONGODB_DB_NAME` | Yes | SaaS database name | `universal_billing_saas` |
| `SUPER_ADMIN_EMAIL` | **YES** | Primary bootstrap email for Platform Super Admin | `admin@yourdomain.com` |
| `SUPER_ADMIN_PASSWORD` | **YES** | Strong initial password for Super Admin | `<GENERATE_STRONG_RANDOM_PASSWORD>` |
| `LICENSE_MASTER_SECRET`| **YES** | 256-bit secret used to generate offline air-gapped activation keys | `<GENERATE_SECURE_KEY>` |
| `ALLOWED_ORIGINS` | Yes | Comma-separated list of allowed frontend origins for CORS | `https://your-frontend.vercel.app` |
| `RAZORPAY_KEY_ID` | No | Razorpay Gateway Key ID (if payment gateway enabled) | `rzp_live_...` or placeholder |
| `RAZORPAY_KEY_SECRET` | No | Razorpay Gateway Secret | `...` |
| `RAZORPAY_WEBHOOK_SECRET`| No | Razorpay Webhook HMAC secret | `...` |

### Frontend (Vercel Build Environment)

| Variable | Required in Prod | Description | Example |
| :--- | :--- | :--- | :--- |
| `API_BASE_URL` | Yes | Fully-qualified public URL to backend API prefix | `https://your-api.onrender.com/api/v1` |

---

## 2. Render Deployment Instructions (Backend)

1. Root Directory: `backend`
2. Build Command: `pip install -r requirements.txt`
3. Start Command: `uvicorn app.main:app --host 0.0.0.0 --port $PORT`
4. Runtime: `Python 3.12` or `3.11`
5. Configure Health Check Path: `/health`
6. Supply all required environment variables via Render Dashboard (never hardcode in repository!).

---

## 3. Vercel Deployment Instructions (Frontend)

1. Root Directory: `frontend` (or project root with `vercel.json` routing)
2. Build Command: `bash vercel-build.sh`
3. Output Directory: `build/web` (or `frontend/build/web`)
4. Configure SPA rewrite rules in `vercel.json` to route all nested routes to `/index.html`.
5. Supply `API_BASE_URL` in Vercel Project Settings > Environment Variables.
