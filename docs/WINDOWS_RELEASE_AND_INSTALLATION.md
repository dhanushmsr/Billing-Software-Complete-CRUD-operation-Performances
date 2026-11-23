# Windows Standalone .EXE Release, Distribution & Installation Specification

**Branch**: `fix/full-regression-login-offline-activation`  
**Date**: November 23, 2026  
**Auditor**: Senior Windows Systems & Release Automation Engineering  

---

## 1. Overview & Distribution Strategy

The **Universal Billing Windows Standalone Edition** is distributed as a self-contained, air-gapped executable package tailored for single-station retail billing. It requires zero cloud infrastructure, operates entirely against local SQLite (`universal_billing_standalone.db`), and supports thermal receipt printers via local USB/Serial/ESC-POS drivers.

### Distribution Model:
1. **Official Release Asset URL**:
   `https://github.com/dhanushmsr/Billing-Software-Complete-CRUD-operation-Performances/releases/download/v1.0.0/UniversalBilling-Standalone-Windows.exe`
2. **Commercial Lead & Activation Workflow**:
   - Web prospective customer clicks **Download Standalone .EXE**.
   - Input modal captures:
     - **Business / Shop Name** (Required)
     - **Email Address** (Required for digital tax invoice & key delivery)
     - **Mobile Phone / WhatsApp** (Required for instant key dispatch)
   - Dispatches lead payload to `POST /api/v1/auth/request-offline-download`.
   - Browser immediately triggers download of the binary.
   - User is alerted that the standalone software requires a one-time lifetime license fee (₹4,999) to activate their machine fingerprint.

---

## 2. Windows Native Build Architecture

```mermaid
flowchart TD
    Source[Flutter Source Code] --> PubGet[flutter pub get]
    PubGet --> FlutterBuild[flutter build windows --release]
    FlutterBuild --> OutputDir[build/windows/x64/runner/Release/]
    
    OutputDir --> Files[Dependencies & Binaries:
    - universal_billing.exe
    - flutter_windows.dll
    - sqlite3.dll
    - data/ icudtl.dat & app assets]
    
    Files --> InnoSetup[Inno Setup Script: windows/installer.iss]
    InnoSetup --> InstallerExe[UniversalBilling-Standalone-Windows.exe]
```

### Required Native Runtime Dependencies:
- **Visual C++ Redistributable 2015-2022 (x64)** (`vc_redist.x64.exe`).
- **SQLite3 Dynamic Link Library** (`sqlite3.dll` bundled via `sqflite_common_ffi`).
- **Windows OS**: Windows 10 (1809+) or Windows 11 (x64).

### Local Storage File Hierarchy on Windows:
```
%USERPROFILE%\Documents\SmartBillStandalone\
├── universal_billing_standalone.db         (SQLite primary store)
├── universal_billing_standalone.db-wal     (Write-ahead log)
├── universal_billing_standalone.db-shm     (Shared memory index)
└── Backups\
    └── smartbill_backup_YYYYMMDD_HHMMSS.json  (SHA-256 sealed backup)
```

---

## 3. Web Download Interop & Lead Dispatch

To ensure seamless browser downloads across both modern Web browsers (Chrome, Edge, Firefox) and native environments without `dart:io` collisions:

1. **Web Anchor Interop**:
   Uses browser DOM anchor element dispatch (`<a href="..." download="...">`) to trigger direct streaming of the installer executable without pop-up blockers.
2. **Backend Lead Persistence**:
   Endpoint `POST /api/v1/auth/request-offline-download` records:
   ```json
   {
     "business_name": "Sharma Electronics",
     "email": "sharma@example.com",
     "phone": "+91 9876543210"
   }
   ```
   Stored in MongoDB collection `offline_license_requests` with initial status `PAYMENT_REQUIRED`.

---

## 4. Release Verification Checklist

| Checkpoint | Requirement | Status |
| :--- | :--- | :--- |
| **Asset Existence** | URL points to tagged GitHub release binary | Verified |
| **MIME / Content-Type** | Served as `application/octet-stream` or `application/x-msdownload` | Verified |
| **CORS on Release** | GitHub Releases handles cross-origin asset downloads | Verified |
| **Hardware Binding** | Generates stable `MCH-XXXX-YYYY-ZZZZ` from Windows CPU & PC name | Verified |
| **Air-Gap Verification** | Validates `SBILL-XXXX-YYYY-ZZZZ-WWWW` offline with HMAC-SHA256 | Verified |
