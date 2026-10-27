# Autonomous Printer (Achuppori)

Autonomous Printer (Achuppori) is an automated, self-service campus printing system designed for multi-department deployment. The architecture decouples the cloud/server platform, student payment and ordering flows, and edge print hardware across campus labs.

---

## System Architecture

```text
Student Mobile / Web Browser
       |
       | HTTPS (Order creation, PDF rendering, Razorpay payment)
       v
Central College Server (https://nec.edu.in/achuppori)
  - Apache HTTPD Reverse Proxy (/achuppori/api/ -> 127.0.0.1:8010)
  - FastAPI Application Container (Docker host network)
  - Async Reconciliation and Refund Worker
  - MySQL Database
       ^
       | Outbound Authenticated Polling & Heartbeats (Token-based)
       v
Department Print Agent (Raspberry Pi Node)
  - Local CUPS Print Server (Raw 9100 / IPP 631)
  - Physical Touchscreen Kiosk UI
  - Hardware Print Engine
```

The edge print agents communicate strictly outbound over HTTPS using hardware-bound SHA-256 tokens. The central server never requires inbound firewall openings to student labs or department subnets.

---

## Core Components

| Component | Technology | Role |
| --- | --- | --- |
| **Frontend Web & Mobile** | Flutter / Dart | Responsive customer web app, Android APK, and administrative management dashboard. |
| **Backend API** | FastAPI / Python 3.12+ | Document processing, OTP verification, Razorpay integration, role-based access control, and job routing. |
| **Async Worker** | Python | Background email notification dispatch, order expiration, and automated refund processing. |
| **Print Agent** | Python / CUPS / FastAPI | Edge daemon running on Raspberry Pi nodes managing local printer queues and touchscreen PIN release. |

---

## Security Model

1. **Passwordless Student Authentication:**
   Students authenticate exclusively through institution email OTP verification, eliminating credential storage vulnerabilities.
2. **Role-Based Token Lifecycles:**
   - **Administrators:** Strict 6-hour access token TTL (`JWT_ADMIN_ACCESS_TOKEN_EXPIRE_MINUTES = 360`) and 1-day refresh token TTL for security compliance.
   - **Students:** Long-lived 60-minute access token and 30-day refresh token for seamless mobile access.
3. **Printer & Agent Isolation:**
   All print agents authenticate with high-entropy 32-byte secret tokens validated via SHA-256 hashes stored in the database.
4. **Data Privacy:**
   Rendered documents are retained in secured storage during job processing and marked for automated cleanup post-printing or upon order cancellation.

---

## Production Deployment (College Server)

The production instance is hosted at `https://nec.edu.in/achuppori/` on Ubuntu Linux via Docker and Apache.

### 1. Release Packaging
To build and package a production release on a workstation:

```powershell
python scripts/package_deployment.py --release release-YYYYMMDD-v1 --url https://nec.edu.in/achuppori
```

This compiles Flutter web assets with the correct `/achuppori/` base href, packages backend sources and Docker configurations, excludes local development artifacts and secrets, and produces an integrity checksum (`.sha256`).

### 2. Server Deployment
Transferred archives are deployed on the Ubuntu server using the Docker management wrapper:

```bash
# Verify checksum and unpack
sha256sum -c achuppori-release-YYYYMMDD-v1.zip.sha256
unzip achuppori-release-YYYYMMDD-v1.zip -d ~/achuppori-release-YYYYMMDD-v1

# Install and activate release
cd ~/achuppori-release-YYYYMMDD-v1
sudo bash deploy/docker/achuppori install-release ~/achuppori-release-YYYYMMDD-v1
sudo bash deploy/docker/achuppori build
sudo bash deploy/docker/achuppori exec -T api python -m app.db.migrate
sudo bash deploy/docker/achuppori up -d
sudo bash deploy/docker/achuppori switch-frontend release-YYYYMMDD-v1
```

---

## Local Development Setup

### Prerequisites
- Python 3.12+
- Flutter SDK (3.19+)
- MySQL Server (Local or Docker container)

### 1. Backend Configuration
Create `backend/.env` from `backend/.env.example`:

```ini
ENVIRONMENT=development
DATABASE_URL=mysql+pymysql://printer_user:printer_pass@127.0.0.1:3306/printer
SECRET_KEY=local-dev-secret-key-minimum-32-chars-long
JWT_SECRET_KEY=local-dev-jwt-secret-key-minimum-32-chars
ADMIN_EMAIL=admin@nec.edu.in
ADMIN_PASSWORD=AdminSecurePassword123!
```

### 2. Running Services Locally

On Windows:
```powershell
# Launch all services (Backend, Worker, Print Agent, and Frontend)
.\start_all.bat
```

Or run services individually:
```bash
# Backend API
cd backend
python -m uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload

# Async Worker
cd backend
python -m app.worker

# Print Agent (Simulated CUPS on Windows)
cd print-agent
python -m uvicorn app.main:app --host 0.0.0.0 --port 5001 --reload

# Frontend Web
cd frontend
flutter run -d chrome --web-port 3000
```

---

## Automated Verification & Testing

Run all test suites before submitting changes:

```bash
# Backend pytest suite (131 tests)
cd backend
python -m pytest tests -q

# Print agent pytest suite (52 tests)
cd ../print-agent
python -m pytest tests -q

# Frontend static analyzer
cd ../frontend
flutter analyze --no-pub

# Frontend widget and unit test suite (54 tests)
flutter test --no-pub

# Deployment package validation
cd ..
python -m unittest scripts/tests/test_deployment_package.py
```

---

## License & Ownership

Developed for National Engineering College (Autonomous), Kovilpatti. All rights reserved.
