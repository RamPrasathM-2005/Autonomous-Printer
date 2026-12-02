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

The edge print agents communicate strictly outbound over HTTPS using per-station device tokens validated against SHA-256 hashes. The central server never requires inbound firewall openings to student labs or department subnets.

---

## Core Components

| Component | Technology | Role |
| --- | --- | --- |
| **Frontend Web & Mobile** | Flutter / Dart | Responsive customer web app, Android APK, and administrative management dashboard. |
| **Backend API** | FastAPI / Python 3.12+ | Document processing, OTP verification, Razorpay integration, role-based access control, and job routing. |
| **Async Worker** | Python | Background email notification dispatch, order expiration, and automated refund processing. |
| **Print Agent** | Python / CUPS / Flask | Edge daemon running on Raspberry Pi nodes managing local printer queues and touchscreen PIN release. |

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

The existing NEC installation serves `https://nec.edu.in/achuppori/`. The on-site developer needs the update bundle and its matching SHA-256 file in `~/Downloads`. Follow the [NEC server-room guide](docs/MANUAL_PRODUCTION_DEPLOYMENT.md) and the [Cloudflare cache instructions](docs/CLOUDFLARE_CACHE_RULE.md). For a first installation, use the [Docker and Apache setup guide](docs/DOCKER_APACHE_DEPLOYMENT.md).

### Prepare the existing-server handoff

Run these PowerShell commands from the repository root on the packaging workstation. The example uses the release ID and signed APKs specified in the server-room guide. It requires the [Android release files](docs/ANDROID_SECURITY_RELEASE.md), Docker with Linux containers, Flutter, and the release's verification record in `release-artifacts`. For a new release, update the guide's release ID, APK hashes and previous-server baseline before packaging.

```powershell
$r = 'release-20261202-r4'
$out = 'release-artifacts'
$image = "achuppori-backend:$r"
docker buildx build --platform linux/amd64 --load -t $image backend
if ($LASTEXITCODE -ne 0) { throw 'Backend image build failed' }
python scripts/package_deployment.py --existing-nec --release $r --apk "$out/achuppori-1.0.8+15009.apk" --apk-x86-64 "$out/achuppori-1.0.8+15009-x86_64.apk"
if ($LASTEXITCODE -ne 0) { throw 'Release packaging failed' }
docker save -o "$out/achuppori-backend-$r-linux-amd64.tar" $image
if ($LASTEXITCODE -ne 0) { throw 'Backend image export failed' }
python scripts/package_update_bundle.py --release $r --verification "$out/RELEASE-VERIFICATION-$r.txt"
if ($LASTEXITCODE -ne 0) { throw 'Handoff packaging failed' }
```

Transfer `release-artifacts/achuppori-update-bundle-release-20261202-r4.zip` together with its `.zip.sha256` file. Inside the ZIP, the server-room guide is named `MANUAL_DEPLOYMENT.md`.

---

## Local Development Setup

### Prerequisites
- Python 3.12+
- Flutter SDK 3.47.5 / Dart 3.13.4 or a compatible SDK satisfying frontend/pubspec.yaml

### Run on a team laptop

From the project root, use Python to start the API, worker and web app:

```powershell
python run-server.py setup
python run-server.py run
```

Run setup on a new checkout. It creates missing local configuration and defaults a new backend to SQLite. Existing MySQL and other private settings are preserved. After pulling changes on a configured laptop, run `python run-server.py run` again. The launcher rebuilds changed frontend sources and prints the local URL.

To include a configured print agent on the same computer, use `python run-local.py setup` and `python run-local.py run`. Use Ctrl+C to stop the services.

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
# Backend tests
cd backend
python -m pytest tests -q

# Print agent tests
cd ../print-agent
python -m pytest tests -q

# Frontend static analyzer
cd ../frontend
flutter analyze --no-pub

# Frontend tests
flutter test --no-pub

# Repository and launcher tests
cd ..
python -m pytest scripts/tests -q
```

---

## License & Ownership

Developed for National Engineering College (Autonomous), Kovilpatti. All rights reserved.


### Local launcher security configuration

Local startup requires `ENVIRONMENT=development`; production uses the deployment scripts. The launcher creates independent local OTP keys outside the checkout under the current user's `.achuppori` directory and preserves them on later runs. An explicit missing `OTP_KEYRING_FILE` is an error and must be restored. Existing private environment files and database settings are preserved. Browser cookies use the local root path and selected local origin. The frontend uses the same-origin API proxy, including hot mode.

Launcher verification: isolated API/migration/worker/frontend startup and guest-cookie creation passed; no production database or external payment/printer services were used. Physical agent and complete hot-reload browser behavior still require their configured environments. The security review ZIP predates these launcher corrections; rebuild a bundle before distributing the current source.
