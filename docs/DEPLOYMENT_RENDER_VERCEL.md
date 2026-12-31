# Production Deployment Guide: Render (Backend) & Vercel (Frontend)

> [!WARNING]
> **Superseded for environment variables, authentication, and licensing.** Do not use deprecated variables (`RAZORPAY_KEY_ID`, `LICENSE_MASTER_SECRET`, `SUPER_ADMIN_PASSWORD`) or legacy default passwords listed below. Follow [DEPLOYMENT_RUNBOOK_PHASES_A-C.md](./DEPLOYMENT_RUNBOOK_PHASES_A-C.md) for current production setup.

This guide provides exact, step-by-step instructions to deploy the **Universal Billing & Business Management Platform** to cloud production.

---

## Architecture Topology

```
+-------------------------------------------------------------+
|                     Vercel Frontend                         |
|   Flutter Web (HTML5 / CanvasKit / WASM Single Page App)    |
|   https://universal-billing.vercel.app                      |
+------------------------------+------------------------------+
                               |
                               | HTTPS REST API (JSON / JWT)
                               v
+-------------------------------------------------------------+
|                      Render Backend                         |
|           FastAPI + Uvicorn Python Web Service              |
|   https://billing-software-complete-crud-operation.onrender.com   |
+------------------------------+------------------------------+
                               |
                               | TLS MongoDB Driver (Motor)
                               v
+-------------------------------------------------------------+
|                    MongoDB Atlas Cluster                    |
|             Cluster: builling.g98xemt.mongodb.net           |
|             Database: universal_billing_saas                |
+-------------------------------------------------------------+
```

---

## 1. Deploying FastAPI Backend on Render

### Method A: Connect GitHub Repository (Recommended)

1. Log into your [Render Dashboard](https://dashboard.render.com).
2. Click **New +** -> **Web Service**.
3. Select your GitHub repository: `Billing-Software-Complete-CRUD-operation-Performances`.
4. Configure service settings:
   - **Name**: `billing-software-complete-crud-operation`
   - **Region**: Oregon (US West) or Singapore / Frankfurt (choose closest to your users)
   - **Branch**: `saas-transformation/architecture-foundation` (or merged `main`)
   - **Root Directory**: `backend`
   - **Runtime**: `Python`
   - **Build Command**: `pip install -r requirements.txt`
   - **Start Command**: `uvicorn app.main:app --host 0.0.0.0 --port $PORT`
   - **Plan**: `Free` or `Starter`
5. Click **Advanced** and add the following **Environment Variables**:

| Variable Name | Value | Description |
| :--- | :--- | :--- |
| `PYTHON_VERSION` | `3.12.7` | Python runtime version |
| `ENV` | `production` | Environment mode |
| `DEBUG` | `false` | Disable debug mode in production |
| `MONGODB_URL` | `mongodb+srv://<username>:<password>@cluster.mongodb.net/?retryWrites=true&w=majority` | Atlas MongoDB connection string |
| `MONGODB_DB_NAME` | `universal_billing_saas` | Target database name |
| `SECRET_KEY` | `REPLACE_WITH_A_LONG_RANDOM_SECRET_KEY_MIN_32_CHARS` | JWT encryption secret |
| `SUPER_ADMIN_EMAIL` | `admin@yourdomain.com` | Super Admin primary email |
| `SUPER_ADMIN_PASSWORD` | `GENERATE_STRONG_RANDOM_PASSWORD` | Super Admin password |
| `LICENSE_MASTER_SECRET` | `GENERATE_SECURE_256BIT_SECRET` | Offline machine-binding key generator secret |
| `ALLOWED_ORIGINS` | `https://your-frontend.vercel.app` | Allowed CORS origins (comma-separated) |
| `RAZORPAY_KEY_ID` | `rzp_test_placeholder_key` | Razorpay Key ID |
| `RAZORPAY_KEY_SECRET` | `placeholder_secret_never_commit` | Razorpay Key Secret |
| `RAZORPAY_WEBHOOK_SECRET` | `placeholder_webhook_secret` | Webhook verification secret |

6. Click **Create Web Service**. Render will install dependencies and launch the API server.
7. Your API is live at: `https://billing-software-complete-crud-operation.onrender.com`
8. Verify health check: `https://billing-software-complete-crud-operation.onrender.com/health` returns `{"status":"healthy"}`.
9. Interactive Swagger Documentation: `https://billing-software-complete-crud-operation.onrender.com/api/v1/docs`.

---

## 2. Deploying Flutter Frontend on Vercel

### Method A: Deploy Pre-built Bundle (Fastest & Zero Setup)

1. Build the production web bundle locally:
   ```powershell
   cd frontend
   flutter build web --release
   ```
2. In your terminal, deploy using Vercel CLI:
   ```powershell
   npx vercel build/web --prod
   ```

### Method B: Connect GitHub Repository on Vercel Dashboard

1. Log into your [Vercel Dashboard](https://vercel.com).
2. Click **Add New...** -> **Project**.
3. Import repository: `Billing-Software-Complete-CRUD-operation-Performances`.
4. Configure Project Settings:
   - **Framework Preset**: `Other`
   - **Root Directory**: `frontend`
   - **Build Command**: `bash vercel-build.sh`
   - **Output Directory**: `build/web`
5. Under **Environment Variables**, optionally set:
   - `API_BASE_URL`: `https://billing-software-complete-crud-operation.onrender.com/api/v1`
6. Click **Deploy**.

---

## 3. Seeded Accounts & Credentials

### A. Super Admin Platform Control Plane
- **Login URL**: Select **Online SaaS Mode** on the login screen
- **Identifier**: `dhanush` OR `dhanush@universalbilling.io`
- **Password**: `123`
- **Capabilities**:
  - Offline Standalone `.exe` One-Time License Generation (tied to client machine fingerprint)
  - Vendor onboarding, status activation, and suspension
  - Dynamic subscription plan editing (pricing & manager seat limits)
  - Platform-wide Monthly Recurring Revenue (MRR) analytics

### B. Demo Pro Max Subscribed Vendor
- **Business Name**: Dhanush MegaMart Hypermarket
- **Plan**: `pro_max` (Tier: Pro Max Enterprise, up to 25 managers, unlimited counters)
- **Vendor Owner**:
  - Email / Username: `vendor@universalbilling.io` / `demo_vendor`
  - Password: `123`
- **Store Manager**:
  - Email / Username: `manager@universalbilling.io` / `demo_manager`
  - Password: `123`
- **Lead Cashier**:
  - Email / Username: `cashier@universalbilling.io` / `demo_cashier`
  - Password: `123`
- **Pre-Seeded Data**:
  - Products: Groceries (Atta, Tata Salt), Pharmacy (Dolo 650 with batch & expiry), Electronics (Boat Earphones with serial number & warranty), Fashion (Cotton Formal Shirts with size & color).
  - Invoices: Completed sales invoice `INV-202611-0001` with stock movement audit logs.
