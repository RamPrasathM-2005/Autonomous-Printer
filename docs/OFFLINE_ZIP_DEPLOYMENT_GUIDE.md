# Offline ZIP Deployment Guide (No Git Required)

> Historical native deployment guide. For the current college Apache server, use [DOCKER_APACHE_DEPLOYMENT.md](DOCKER_APACHE_DEPLOYMENT.md) and `scripts/package_deployment.py`, which excludes local secrets/data. Do not use the whole-folder ZIP commands below for the Docker release.

**Author:** Hermionee  
**Target Environment:** Institutional / College Ubuntu Server (Restricted Internet, No Git Access)  
**Target User on Server:** `achuppori`  
**Installation Destination:** `/opt/achuppori`  

---

## Overview

In many college and enterprise IT environments, server administrators do not allow installing Git or cloning repositories from the internet. 

This guide provides a **Zero-Git, Pre-Packaged ZIP Deployment Workflow**:
1. Pre-build the Flutter Web assets and package the project on your local machine.
2. Transfer the clean archive via SCP, SFTP (WinSCP / FileZilla), or USB drive.
3. Extract and configure permissions directly under `/opt/achuppori`.
4. Install dependencies and activate production systemd/Nginx services without needing Git on the target server.

---

## Step 1: Pre-Build & Package on Local Machine (Your PC)

Before creating the ZIP file, compile the web assets locally so the server does not need the Flutter SDK.

### 1.1 Build Flutter Web Locally
Run this in your local terminal (Windows PowerShell or macOS/Linux):

```powershell
# Navigate to frontend directory
cd frontend

# Build release web assets
flutter build web --release

# Return to root directory
cd ..
```

This creates the compiled static assets in `frontend/build/web/`.

---

### 1.2 Download Offline Python Wheels (Optional for Strict Air-Gapped Servers)
If the college server has no access to the public PyPI repository:

```bash
# On a machine with matching Linux Python version (or inside WSL/Ubuntu container):
pip download -r backend/requirements.txt -d ./offline_wheels
```

If the server has standard outbound HTTP/HTTPS access for `pip`, you can skip this wheel download step.

---

### 1.3 Create Clean Deployment ZIP Archive

Ensure development artifacts (`.git`, `.venv`, IDE configs, caches) are excluded so the archive stays lightweight.

#### On Windows (PowerShell):
```powershell
# Create a staging folder
$staging = "$env:TEMP\achuppori_deploy"
Remove-Item -Recurse -Force $staging -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $staging | Out-Null

# Copy required directories
Copy-Item -Recurse -Path backend, deploy, docs, scripts, print-agent -Destination $staging
New-Item -ItemType Directory -Path "$staging\frontend\build\web" -Force | Out-Null
Copy-Item -Recurse -Path frontend\build\web\* -Destination "$staging\frontend\build\web"
Copy-Item -Path run-server.py, README.md -Destination $staging

# Compress to ZIP
Compress-Archive -Path "$staging\*" -DestinationPath ".\achuppori-release.zip" -Force
Remove-Item -Recurse -Force $staging
Write-Host "Archive created: achuppori-release.zip"
```

#### On Linux / macOS (Bash):
```bash
zip -r achuppori-release.zip . \
    -x "*.git*" \
    -x "*node_modules*" \
    -x "*.venv*" \
    -x "*__pycache__*" \
    -x "*.pytest_cache*" \
    -x "*frontend/build/app*" \
    -x "*frontend/.dart_tool*" \
    -x "*.idea*" \
    -x "*.vscode*"
```

---

## Step 2: Transfer the Archive to the College Server

Upload `achuppori-release.zip` to the server's `/tmp` directory using your preferred file transfer tool:

* **Using SCP (Command Line):**
  ```bash
  scp achuppori-release.zip admin_user@COLLEGE_SERVER_IP:/tmp/
  ```
* **Using GUI (WinSCP / FileZilla):**
  Connect with SFTP using the server IP, port 22, and your assigned SSH credentials, then drag `achuppori-release.zip` into `/tmp/`.

---

## Step 3: Server Setup & Extraction (On Ubuntu Server)

Log in to the college server via SSH:

```bash
ssh admin_user@COLLEGE_SERVER_IP
```

### 3.1 Install Base Utilities
Install standard decompression and Python tools:

```bash
sudo apt update
sudo apt install -y unzip python3 python3-pip python3-venv python3-dev \
    build-essential nginx certbot python3-certbot-nginx libcups2-dev pkg-config
```

---

### 3.2 Create the Service User & Destination Directory

```bash
# Create dedicated unprivileged system user
sudo useradd --system --create-home --home-dir /var/lib/achuppori --shell /bin/bash achuppori

# Create application root directory
sudo mkdir -p /opt/achuppori
```

---

### 3.3 Extract Archive and Set Ownership

```bash
# Extract the uploaded zip into /opt/achuppori
sudo unzip -o /tmp/achuppori-release.zip -d /opt/achuppori

# Remove the temporary uploaded archive
rm /tmp/achuppori-release.zip

# Grant ownership to achuppori user
sudo chown -R achuppori:achuppori /opt/achuppori
```

---

## Step 4: Python Virtual Environment & Dependencies

Set up the virtual environment directly under `/opt/achuppori`:

```bash
# Create Python virtual environment as achuppori user
sudo -u achuppori python3 -m venv /opt/achuppori/.venv

# Upgrade pip
sudo -u achuppori /opt/achuppori/.venv/bin/pip install --upgrade pip

# Option A: Online installation (if server has internet access)
sudo -u achuppori /opt/achuppori/.venv/bin/pip install -r /opt/achuppori/backend/requirements.txt

# Option B: Offline wheel installation (if air-gapped)
# sudo -u achuppori /opt/achuppori/.venv/bin/pip install --no-index --find-links=/opt/achuppori/offline_wheels -r /opt/achuppori/backend/requirements.txt
```

---

## Step 5: Configure Production Environment (`.env`)

Create the locked `.env` file for the backend:

```bash
# Copy example configuration
sudo cp /opt/achuppori/backend/.env.example /opt/achuppori/backend/.env
sudo chown achuppori:achuppori /opt/achuppori/backend/.env
sudo chmod 600 /opt/achuppori/backend/.env

# Edit configuration
sudo -u achuppori nano /opt/achuppori/backend/.env
```

Configure these critical production parameters:

```dotenv
ENVIRONMENT=production
DATABASE_URL=sqlite:////opt/achuppori/backend/print_platform.db
# Or for MySQL:
# DATABASE_URL=mysql+pymysql://achuppori_user:YOUR_DB_PASSWORD@127.0.0.1:3306/achuppori_db
STORAGE_ROOT=/opt/achuppori/backend/storage
JWT_SECRET_KEY=GENERATE_RANDOM_SECRET_AT_LEAST_32_CHARS
ALLOWED_ORIGINS=["https://print.yourcollege.edu"]
ADMIN_EMAIL=admin@yourcollege.edu
ADMIN_PASSWORD=STRONG_ADMIN_PASSWORD
RAZORPAY_KEY_ID=rzp_live_...
RAZORPAY_KEY_SECRET=YOUR_LIVE_SECRET
RAZORPAY_WEBHOOK_SECRET=YOUR_WEBHOOK_SECRET
```

Generate a secure JWT secret:
```bash
/opt/achuppori/.venv/bin/python -c 'import secrets; print(secrets.token_urlsafe(48))'
```

---

## Step 6: Initialize Database & Run Pre-Flight Audit

```bash
# Create storage directory for uploads
sudo -u achuppori mkdir -p /opt/achuppori/backend/storage

# Run database migrations and seed default admin account
sudo -u achuppori bash -c 'cd /opt/achuppori/backend && /opt/achuppori/.venv/bin/python -m app.db.migrate && /opt/achuppori/.venv/bin/python -m app.db.seed'

# Audit database consistency
sudo -u achuppori /opt/achuppori/.venv/bin/python /opt/achuppori/scripts/check_database.py
```

---

## Step 7: Enable Systemd Daemons & Nginx

### 7.1 Install Systemd Services
```bash
# Copy service definitions
sudo cp /opt/achuppori/deploy/systemd/achuppori-backend.service /etc/systemd/system/
sudo cp /opt/achuppori/deploy/systemd/achuppori-worker.service /etc/systemd/system/

# Reload systemd and enable services on boot
sudo systemctl daemon-reload
sudo systemctl enable --now achuppori-backend achuppori-worker

# Check service status
sudo systemctl status achuppori-backend --no-pager
sudo systemctl status achuppori-worker --no-pager
```

### 7.2 Configure Nginx & SSL
```bash
# Stop Nginx temporarily to obtain Let's Encrypt certificate (if public domain is assigned)
sudo systemctl stop nginx
sudo certbot certonly --standalone -d print.yourcollege.edu

# Copy Nginx configuration
sudo cp /opt/achuppori/deploy/nginx/achuppori.conf /etc/nginx/sites-available/achuppori
sudo nano /etc/nginx/sites-available/achuppori
# Replace print.example.edu with your real domain name or internal hostname

# Enable site
sudo ln -sfn /etc/nginx/sites-available/achuppori /etc/nginx/sites-enabled/achuppori
sudo nginx -t
sudo systemctl start nginx
```

---

## Step 8: How to Deploy Future Updates via ZIP (Without Overwriting Data)

When deploying a newer version of the code in the future:

1. Package the new `achuppori-update.zip` locally (following Step 1).
2. Upload it to `/tmp/achuppori-update.zip`.
3. Stop the running background services:
   ```bash
   sudo systemctl stop achuppori-backend achuppori-worker
   ```
4. Extract the update over `/opt/achuppori`:
   ```bash
   sudo unzip -o /tmp/achuppori-update.zip -d /opt/achuppori
   sudo chown -R achuppori:achuppori /opt/achuppori
   ```
   *(Note: The database file `print_platform.db` and the `.env` file are not included in the ZIP, so your existing configuration and order history are preserved)*
5. Run any database migrations:
   ```bash
   sudo -u achuppori bash -c 'cd /opt/achuppori/backend && /opt/achuppori/.venv/bin/python -m app.db.migrate'
   ```
6. Restart the services:
   ```bash
   sudo systemctl start achuppori-backend achuppori-worker
   ```


