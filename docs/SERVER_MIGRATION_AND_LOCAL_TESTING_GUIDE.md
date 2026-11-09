# Server Migration and Local Testing Guide

**Author:** Hermionee  
**Target User on Pi / Server:** `achuppori`  
**Application Root:** `/opt/achuppori` (Production) / `d:\Autonomous-Printer` (Local Dev)  

---

## Part 1: Tomorrow's Local LAN Testing Workflow

This section outlines the exact steps and commands for running your local on-premise test using your Ubuntu machine as the central server and your Raspberry Pi as the kiosk station.

### Network Assumptions
* **Ubuntu Server (Backend & Web):** LAN IP `172.17.3.5` (ports 8000 and 3000).
* **Raspberry Pi (Touchscreen Kiosk + Print Agent):** LAN IP `172.17.3.6` (port 5001).
* **Physical Printer (HP LaserJet 400 M401dn):** Network IP `172.17.3.2` (IPP Everywhere) or direct USB.
* **Customer Smartphone:** Connected to the same Wi-Fi / LAN network.

---

### Step 1: Start Central Server on Ubuntu

On your local Ubuntu machine:

1. Open a terminal and navigate to the project directory:
   ```bash
   cd /opt/achuppori   # or your local repo path
   ```

2. Verify that Python dependencies and Flutter web assets are ready:
   ```bash
   python3 run-server.py setup
   ```

3. Launch the unified foreground runner (starts FastAPI backend on port 8000, background worker, and the web reverse proxy on port 3000):
   ```bash
   python3 run-server.py run
   ```

4. Verify server health from another terminal on Ubuntu:
   ```bash
   curl -f http://127.0.0.1:8000/health
   curl -f http://127.0.0.1:3000/health
   ```

*(Keep this terminal open and running during testing)*

---

### Step 2: Raspberry Pi Auto-Boot & Kiosk Verification

When the Raspberry Pi powers on, it automatically runs the user session for `achuppori`:
* The kiosk autostart script launches Chromium in fullscreen kiosk mode pointing to `http://172.17.3.5:3000`.
* The `print-agent` systemd daemon starts automatically in the background on port 5001.

**To verify the Pi status via SSH or terminal as user `achuppori`:**

1. Check that the print agent service is active:
   ```bash
   sudo systemctl status print-agent --no-pager
   ```

2. Confirm the print agent local health probe responds:
   ```bash
   curl -f http://127.0.0.1:5001/health
   ```

3. Verify CUPS printer detection and hardware status:
   ```bash
   lpstat -p -d
   lpstat -v
   ```
   *(Ensure your HP printer shows idle/ready and does NOT have `device-uri file:/dev/null`)*

4. Check recent print agent logs for successful backend heartbeats:
   ```bash
   sudo journalctl -u print-agent --since '-5 minutes' --no-pager
   ```

5. If you need to manually restart the print agent daemon:
   ```bash
   sudo systemctl restart print-agent
   ```

6. If the touchscreen needs to be restarted manually without rebooting:
   ```bash
   bash /home/achuppori/achuppori/print-agent/deploy/kiosk/kiosk-session.sh
   ```

---

### Step 3: Execute End-to-End Test from Smartphone

1. Connect your smartphone to the local Wi-Fi.
2. Open a browser and navigate to:
   ```
   http://172.17.3.5:3000/?station=AGENT-CSE-3DD780
   ```
3. Upload a test PDF document (try a 2 to 3 page document).
4. Select print options (e.g., 1 copy, Duplex, Custom Range or All).
5. Complete payment using the Razorpay test modal.
6. The 6-digit OTP release code will appear on your phone screen.
7. Walk to the Raspberry Pi touchscreen kiosk, type the 6-digit OTP on the numeric keypad, and tap **Release Print**.
8. Observe:
   * Touchscreen transitions from "Validating" -> "Printing in progress".
   * The HP LaserJet warms up and prints the pages.
   * Phone screen and touchscreen both display "Print Completed".
   * Spool files are automatically cleaned up from the Pi storage.

---

## Part 2: Migration from Local to Production Server

This section covers migrating the central server from a local development environment to a publicly hosted Linux production server with domain name, SSL/TLS certificates, Nginx reverse proxy, and systemd services.

---

### 1. Required System Packages & Toolchains

Run these commands on the production Ubuntu server (Ubuntu 22.04 or 24.04 LTS):

```bash
# Update APT index
sudo apt update && sudo apt upgrade -y

# Install system dependencies, Nginx, Certbot, and Python build tools
sudo apt install -y git python3 python3-pip python3-venv python3-dev \
    build-essential nginx certbot python3-certbot-nginx curl unzip \
    xz-utils libglu1-mesa libcups2-dev pkg-config

# Create dedicated system user for Achuppori
sudo useradd --system --create-home --home-dir /var/lib/achuppori --shell /bin/bash achuppori

# Create application directory
sudo mkdir -p /opt/achuppori
sudo chown -R achuppori:achuppori /opt/achuppori
```

---

### 2. Codebase Deployment & Python Virtualenv Setup

As user `achuppori`:

```bash
# Clone the repository
sudo -u achuppori git clone https://github.com/RamPrasathM-2005/Autonomous-Printer.git /opt/achuppori

# Navigate to application root
cd /opt/achuppori

# Create Python virtual environment
sudo -u achuppori python3 -m venv /opt/achuppori/.venv

# Upgrade pip and install all backend requirements
sudo -u achuppori /opt/achuppori/.venv/bin/pip install --upgrade pip
sudo -u achuppori /opt/achuppori/.venv/bin/pip install -r /opt/achuppori/backend/requirements.txt
```

---

### 3. Frontend Web Asset Build

You can build the Flutter web application directly on the server or build it locally and copy the `frontend/build/web` folder to `/opt/achuppori/frontend/build/web`.

To build directly on the server:

```bash
# Install Flutter SDK for achuppori user
sudo -u achuppori git clone --depth 1 --branch 3.47.5 https://github.com/flutter/flutter.git /opt/achuppori/flutter-sdk

# Build the release bundle
sudo -u achuppori env PATH=/opt/achuppori/flutter-sdk/bin:$PATH bash -c 'cd /opt/achuppori/frontend && flutter build web --release'
```

---

### 4. Environment Configuration Changes (`.env`)

#### A. Central Backend (`/opt/achuppori/backend/.env`)

Copy the template and lock down file permissions:
```bash
sudo cp /opt/achuppori/backend/.env.example /opt/achuppori/backend/.env
sudo chown achuppori:achuppori /opt/achuppori/backend/.env
sudo chmod 600 /opt/achuppori/backend/.env
sudo -u achuppori nano /opt/achuppori/backend/.env
```

**Key Differences: Local vs Production:**

| Variable | Local Value | Production Value | Description |
| :--- | :--- | :--- | :--- |
| `ENVIRONMENT` | `development` | `production` | Enables strict CORS and security rules |
| `DATABASE_URL` | `sqlite:///./print_platform.db` | `mysql+pymysql://achuppori_user:SECURE_PASS@127.0.0.1:3306/achuppori_db` | Switch to MySQL for production load |
| `STORAGE_ROOT` | `./storage` | `/opt/achuppori/backend/storage` | Absolute path for document storage |
| `JWT_SECRET_KEY` | *default dev key* | *Generate with secrets command below* | Must be at least 32 characters |
| `ALLOWED_ORIGINS` | `["*"]` | `["https://print.example.edu"]` | Strict whitelist of your domain |
| `RAZORPAY_KEY_ID` | `rzp_test_...` | `rzp_live_...` | Live Razorpay Key ID |
| `RAZORPAY_KEY_SECRET` | *test secret* | *live secret* | Live Razorpay Secret |
| `RAZORPAY_WEBHOOK_SECRET` | *test secret* | *live webhook secret* | Enforces HMAC verification on webhooks |
| `ADMIN_EMAIL` | `admin@achuppori.com` | `your-admin@yourdomain.edu` | Master administrator email |
| `ADMIN_PASSWORD` | `Admin@123456` | *Strong 16+ character password* | Master administrator password |
| `SMTP_HOST` | *(empty)* | `smtp.sendgrid.net` / `smtp.gmail.com` | Real mail relay host |
| `SMTP_PORT` | `587` | `587` | Mail submission port |
| `SMTP_USER` | *(empty)* | `apikey` / your SMTP user | SMTP authentication username |
| `SMTP_PASSWORD` | *(empty)* | *SMTP API token / password* | SMTP authentication password |

**Generate a cryptographically secure JWT key:**
```bash
python3 -c 'import secrets; print(secrets.token_urlsafe(48))'
```

---

#### B. Raspberry Pi Print Agent (`/home/achuppori/achuppori/print-agent/.env`)

On the Raspberry Pi station, update `print-agent/.env`:

```dotenv
AGENT_ID=AGENT-CSE-3DD780
AGENT_TOKEN=TOKEN_GENERATED_FROM_ADMIN_DASHBOARD
BACKEND_URL=https://print.example.edu/api
KIOSK_WEB_URL=https://print.example.edu
MOCK_CUPS=false
CUPS_SERVER=localhost
PRINTER_NAME=HP_LaserJet_400_M401dn_E9A0F4
HOST=127.0.0.1
PORT=5001
STORAGE_ROOT=./storage
LOG_DIR=./logs
```

---

### 5. Database Initialization & Integrity Check

Initialize database schema and seed initial administrative records:

```bash
# Ensure storage folder exists
sudo -u achuppori mkdir -p /opt/achuppori/backend/storage

# Run database migrations and seed admin user
sudo -u achuppori bash -c 'cd /opt/achuppori/backend && /opt/achuppori/.venv/bin/python -m app.db.migrate && /opt/achuppori/.venv/bin/python -m app.db.seed'

# Audit database state for foreign-key and status consistency
sudo -u achuppori /opt/achuppori/.venv/bin/python /opt/achuppori/scripts/check_database.py
```

---

### 6. Systemd Service Deployment

Install the backend API and worker systemd service units:

```bash
# Copy systemd unit files
sudo cp /opt/achuppori/deploy/systemd/achuppori-backend.service /etc/systemd/system/
sudo cp /opt/achuppori/deploy/systemd/achuppori-worker.service /etc/systemd/system/

# Reload systemd daemon
sudo systemctl daemon-reload

# Enable and start services
sudo systemctl enable --now achuppori-backend achuppori-worker

# Verify status
sudo systemctl status achuppori-backend --no-pager
sudo systemctl status achuppori-worker --no-pager
```

---

### 7. Nginx & SSL/TLS Configuration (Let's Encrypt)

1. Obtain SSL certificate using Certbot:
   ```bash
   sudo systemctl stop nginx
   sudo certbot certonly --standalone -d print.example.edu
   ```

2. Copy and customize the Nginx configuration:
   ```bash
   sudo cp /opt/achuppori/deploy/nginx/achuppori.conf /etc/nginx/sites-available/achuppori
   sudo nano /etc/nginx/sites-available/achuppori
   ```
   *(Replace `print.example.edu` with your actual public domain name)*

3. Enable the site and restart Nginx:
   ```bash
   sudo ln -sfn /etc/nginx/sites-available/achuppori /etc/nginx/sites-enabled/achuppori
   sudo nginx -t
   sudo systemctl start nginx
   sudo systemctl enable nginx
   ```

4. Configure automatic certificate renewal hooks:
   ```bash
   sudo install -d /etc/letsencrypt/renewal-hooks/pre /etc/letsencrypt/renewal-hooks/post
   printf '#!/bin/sh\nsystemctl stop nginx\n' | sudo tee /etc/letsencrypt/renewal-hooks/pre/nginx >/dev/null
   printf '#!/bin/sh\nsystemctl start nginx\n' | sudo tee /etc/letsencrypt/renewal-hooks/post/nginx >/dev/null
   sudo chmod +x /etc/letsencrypt/renewal-hooks/pre/nginx /etc/letsencrypt/renewal-hooks/post/nginx
   sudo certbot renew --dry-run
   ```

---

### 8. Production Verification Checklist

1. Verify public HTTPS endpoints:
   ```bash
   curl -f https://print.example.edu/health
   ```
2. Open `https://print.example.edu/admin` in a browser and log in with your configured admin credentials.
3. Verify that the station (`AGENT-CSE-3DD780`) reports a live heartbeat.
4. Verify that the HP CUPS queue appears under **Printers** in the Admin panel.
5. In your Razorpay Dashboard, configure Webhooks:
   * **Webhook URL:** `https://print.example.edu/api/payments/webhook`
   * **Secret:** Same value as `RAZORPAY_WEBHOOK_SECRET` in `backend/.env`.
   * **Events to Subscribe:** `payment.captured`, `payment.failed`, `refund.processed`.
