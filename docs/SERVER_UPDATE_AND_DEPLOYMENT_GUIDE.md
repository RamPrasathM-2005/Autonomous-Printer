# College Server Update and Deployment Runbook

For the running installation at `nec.edu.in/achuppori/`, use the [NEC server-room guide](MANUAL_PRODUCTION_DEPLOYMENT.md). The instructions below cover the historical college update.

This guide records the earlier workstation and server procedure.

---

## Deployment Architecture

```text
Host Environment: Ubuntu Linux Server (x86_64)
Web Server: Apache HTTPD (Existing campus virtual host)
Database: MySQL on Host (Port 3306, accessed locally by host network Docker container)

Public Traffic:
https://nec.edu.in/achuppori/        -> Static Flutter Web (/var/www/html/nec.edu.in/achuppori/current)
https://nec.edu.in/achuppori/api/    -> Proxied to http://127.0.0.1:8010/api/ (Docker FastAPI API)
https://nec.edu.in/achuppori/health  -> Proxied to http://127.0.0.1:8010/health

Docker Container:
  - Image: achuppori-api:latest
  - Network: Host networking (accesses host MySQL at 127.0.0.1:3306)
  - Persistent Storage: /var/lib/achuppori/storage (documents, receipts, logs)
```

---

## Phase 1: Local Release Packaging (Workstation)

Always package releases on a clean working tree with all automated tests passing.

1. Verify test suites locally:
   ```powershell
   cd backend; python -m pytest tests -q; cd ..
   cd print-agent; python -m pytest tests -q; cd ..
   cd frontend; flutter test --no-pub; cd ..
   ```

2. Run the deployment packager with a unique version identifier:
   ```powershell
   python scripts/package_deployment.py --release release-20261027-v1 --url https://nec.edu.in/achuppori
   ```

   This automated packaging script:
   - Builds Flutter web with `--base-href /achuppori/`.
   - Embeds production `env.json` pointing to `https://nec.edu.in/achuppori`.
   - Packages backend code, Docker configuration, deployment scripts, and database migrations.
   - Excludes local `.env`, sqlite databases, caches, test files, and node/python virtual environments.
   - Generates SHA-256 checksums (`achuppori-release-20261027-v1.zip.sha256`) in the `release-artifacts/` folder.

---

## Phase 2: Transfer Archive to College Server

1. Connect to the college Ubuntu server via AnyDesk, SCP, or secure FTP.
2. Transfer both files to the server upload directory:
   - `release-artifacts/achuppori-release-20261027-v1.zip`
   - `release-artifacts/achuppori-release-20261027-v1.zip.sha256`
   Target directory on server: `~/achuppori-upload/`.

---

## Phase 3: Server Verification and Unpacking

Execute the following commands in the server terminal:

1. Validate the archive integrity:
   ```bash
   cd "$HOME/achuppori-upload"
   sha256sum -c achuppori-release-20261027-v1.zip.sha256
   ```
   Do not proceed if the checksum verification fails.

2. Unpack the release into a dedicated directory:
   ```bash
   RELEASE_ID="release-20261027-v1"
   mkdir -p "$HOME/achuppori-$RELEASE_ID"
   unzip "$HOME/achuppori-upload/achuppori-$RELEASE_ID.zip" -d "$HOME/achuppori-$RELEASE_ID"
   cd "$HOME/achuppori-$RELEASE_ID"
   sha256sum -c SHA256SUMS
   ```

---

## Phase 4: Deploying the Release

Use the unified deployment manager script `deploy/docker/achuppori`.

1. Install the release into the system releases path (`/opt/achuppori/releases/`):
   ```bash
   cd "$HOME/achuppori-$RELEASE_ID"
   sudo bash deploy/docker/achuppori install-release "$HOME/achuppori-$RELEASE_ID"
   ```

2. Rebuild the Docker backend container from the new release source:
   ```bash
   sudo bash deploy/docker/achuppori build
   ```

3. Run preflight configuration check:
   ```bash
   sudo bash deploy/docker/achuppori exec -T api python backend/deployment_check.py
   ```

4. Execute database schema migrations:
   ```bash
   sudo bash deploy/docker/achuppori exec -T api python -m app.db.migrate
   ```

5. Restart the backend container and worker service:
   ```bash
   sudo bash deploy/docker/achuppori up -d
   ```

6. Switch the public frontend symlink to the new compiled web assets:
   ```bash
   sudo bash deploy/docker/achuppori switch-frontend "$RELEASE_ID"
   ```

---

## Phase 5: Verification and Health Checks

Verify that the application is running cleanly and answering requests:

1. Check local container port listener:
   ```bash
   curl -fsS http://127.0.0.1:8010/health
   ```
   Expected response: `{"status":"ok", ...}`

2. Check Apache reverse proxy sub-path:
   ```bash
   curl -fsS https://nec.edu.in/achuppori/health
   ```

3. Check API capabilities:
   ```bash
   curl -fsS https://nec.edu.in/achuppori/api/payments/capabilities
   ```

4. Inspect container and worker logs:
   ```bash
   sudo bash deploy/docker/achuppori logs -n 50 api
   sudo bash deploy/docker/achuppori logs -n 50 worker
   ```

5. Test the web application in a browser:
   - Navigate to `https://nec.edu.in/achuppori/`.
   - Log in to Admin at `https://nec.edu.in/achuppori/#/admin`.
   - Confirm stations, printers, reports, and active jobs render without errors.

---

## Rollback Procedure (Emergency Reversion)

If a newly deployed release encounters critical errors in production:

1. Identify the previous stable release name:
   ```bash
   ls -la /opt/achuppori/releases/
   ```

2. Point the frontend symlink back to the previous release:
   ```bash
   PREVIOUS_RELEASE="release-20261023-v1"
   sudo bash deploy/docker/achuppori switch-frontend "$PREVIOUS_RELEASE"
   ```

3. Switch Docker to the previous release directory and restart:
   ```bash
   cd "/opt/achuppori/releases/$PREVIOUS_RELEASE"
   sudo bash deploy/docker/achuppori up -d --build
   ```

4. Verify health endpoints:
   ```bash
   curl -fsS https://nec.edu.in/achuppori/health
   ```
