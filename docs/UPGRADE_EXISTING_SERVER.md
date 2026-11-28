> Security candidate prerequisite: read [SECURITY_OPERATIONS.md](SECURITY_OPERATIONS.md) before following deployment commands. Independent private keys, encrypted backups and Linux parser isolation are required. The current candidate has no verified Docker image or new signed APK; historical release artifacts below do not certify it.

# Update the running Achuppori installation: release-20261117-r1

Public address: `https://nec.edu.in/achuppori/`. This procedure preserves the existing Apache include, HTTPS configuration, MySQL database, `/etc/achuppori/backend.env`, private storage, and station credentials. Production continues on `127.0.0.1:8010`. A candidate must not run migrations, refunds or notification workers against production while the old release serves traffic. The included smoke test uses temporary SQLite and a random loopback port.

This is a maintenance-window update, not zero downtime. Finish active physical printing and prevent new orders before cutover. Pending paid orders remain in the existing DB and can resume afterward. Arrange webhook retry/reconciliation for the brief downtime. Do not reinstall Docker, recreate MySQL, rerun `prepare-server.sh`, replace the server environment file with a template, or copy a laptop `.env`.

## What to transfer

Use `release-artifacts/achuppori-update-bundle-release-20261117-r1.zip` and its `.sha256` file from the laptop. The bundle contains a compiled frontend/source release ZIP, checksums, and a tested Linux/amd64 Docker image tar. A private registry is optional; the transfer bundle needs no registry login or source checkout on Ubuntu.

On the laptop, future releases can be built using:

```powershell
cd frontend
flutter build apk --release --dart-define=BACKEND_URL=https://nec.edu.in/achuppori
cd ..
python scripts/package_deployment.py --release NEW_RELEASE_NAME --url https://nec.edu.in/achuppori --apk frontend/build/app/outputs/flutter-apk/app-release.apk
docker build -t achuppori-backend:NEW_RELEASE_NAME backend
python scripts/verify_docker_release.py --image achuppori-backend:NEW_RELEASE_NAME
docker save -o release-artifacts/achuppori-backend-NEW_RELEASE_NAME-linux-amd64.tar achuppori-backend:NEW_RELEASE_NAME
```

Use a unique immutable release name. A code/image release does not contain production secrets or customer data. The website is compiled on the laptop; Ubuntu needs no Flutter SDK.

This release includes the current website, backend, and student-only Android 1.0.3 (build 5004). Admin sessions end four hours after sign-in, with 15-minute access tokens. Existing admin tokens are rejected and administrators must sign in again. Compose explicitly sets these limits, overriding old environment values. Student session lifetimes are unchanged. Use the new bundle and keep the same Ubuntu terminal open through activation so the detected previous-release variable is available.

## 1. Inspect the existing server

All following commands run on Ubuntu through AnyDesk/SSH. Read outputs and stop if paths or ports differ from the actual installation. These defaults match the original release, but inspect the running containers to confirm.

```bash
uname -m
df -h
free -h
sudo docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}'
ls -l /opt/achuppori/releases/
sudo test -f /etc/achuppori/backend.env
readlink -f /var/www/html/nec.edu.in/achuppori/current
curl -fsS http://127.0.0.1:8010/health
curl -fsS https://nec.edu.in/achuppori/health
sudo apache2ctl configtest
```

Both health responses must be JSON with `status: healthy`, not Flutter HTML. Keep the current backend image and release directory. If the current frontend is not selected through this symlink, adapt the update to the server's actual Apache alias before proceeding; do not overwrite a live directory.

The bundled image requires `x86_64`. For ARM, build the new image on that machine from included source instead of loading the amd64 tar.

Identify the actual previous release from the running API's Compose label. There must be exactly one API container for this project. Stop if detection fails or the printed directory differs from the active installation:

```bash
API_CONTAINER="$(sudo docker ps --filter label=com.docker.compose.project=achuppori --filter label=com.docker.compose.service=api --format '{{.ID}}')"
PREVIOUS_RELEASE="$(sudo docker inspect "$API_CONTAINER" | python3 -c 'import json,re,sys; p=json.load(sys.stdin)[0]["Config"]["Labels"]["com.docker.compose.project.config_files"]; assert re.fullmatch(r"/opt/achuppori/releases/[^/]+/deploy/docker/compose[.]yaml",p), "Unexpected Compose layout"; print(p[:-len("/deploy/docker/compose.yaml")])')"
printf 'Previous release: %s\n' "$PREVIOUS_RELEASE"
sudo test -f "$PREVIOUS_RELEASE/release.env"
sudo test -f "$PREVIOUS_RELEASE/deploy/docker/achuppori"
```

## 2. Verify and extract the bundle

Transfer the outer ZIP/checksum to the Ubuntu user's home, then:

```bash
cd "$HOME"
sha256sum -c achuppori-update-bundle-release-20261117-r1.zip.sha256
mkdir "$HOME/achuppori-update-20261117"
unzip achuppori-update-bundle-release-20261117-r1.zip -d "$HOME/achuppori-update-20261117"
cd "$HOME/achuppori-update-20261117"
sha256sum -c achuppori-release-20261117-r1.zip.sha256
sha256sum -c achuppori-backend-release-20261117-r1-linux-amd64.tar.sha256
sudo test ! -e /opt/achuppori/releases/release-20261117-r1
sudo install -d -m 755 /opt/achuppori/releases/release-20261117-r1
sudo unzip achuppori-release-20261117-r1.zip -d /opt/achuppori/releases/release-20261117-r1
cd /opt/achuppori/releases/release-20261117-r1
sha256sum -c SHA256SUMS
sudo chown -R root:root /opt/achuppori/releases/release-20261117-r1
```

Stop on any failed check or existing release directory. The `test ! -e` command only checks absence; `install -d` creates the directory. Do not extract the whole release into `/var/www/html`; only `web/` is public.

## 3. Load the image and test it without production data

```bash
sudo docker load -i "$HOME/achuppori-update-20261117/achuppori-backend-release-20261117-r1-linux-amd64.tar"
cd /opt/achuppori/releases/release-20261117-r1
sudo python3 scripts/verify_docker_release.py --image achuppori-backend:release-20261117-r1
sudo bash deploy/docker/achuppori config --quiet
sudo bash deploy/docker/achuppori run --rm --no-deps api python deployment_check.py
```

The smoke command creates and removes one temporary isolated container. It does not start another production worker or modify the production database. The deployment preflight reads the existing DB/config and checks storage access without migrating schema. `docker compose config --quiet` deliberately avoids printing secrets.

ARM alternative to loading the supplied image:

```bash
sudo bash deploy/docker/achuppori build --pull api
```

## 4. Set up host backup tools once

The added backup/restore feature needs host Python and a matching MySQL CLI client. Ubuntu normally already has Python 3; these tools are separate from the container's backend runtime. Do not replace Ubuntu's system Python.

```bash
sudo apt-get update
sudo apt-get install -y python3-venv default-mysql-client
sudo python3 -m venv /opt/achuppori/tools-venv
sudo /opt/achuppori/tools-venv/bin/python -m pip install 'python-dotenv>=1.0,<2'
cd /opt/achuppori/releases/release-20261117-r1
sudo bash deploy/docker/achuppori backup --dry-run
```

If that virtual environment already exists, keep it and verify `import dotenv` instead of recreating it. The wrapper loads `/etc/achuppori/backend.env` privately and translates storage to `/var/lib/achuppori/storage` for host backups. It fails if settings are missing; it never guesses a SQLite DB. MySQL backups use `mysqldump` and fail visibly if privileges/client compatibility are insufficient. Resolve a failure before cutover. Use the college's matching MySQL client package if `default-mysql-client` is incompatible with the installed server.

Also confirm `command -v rsync` and `command -v unzip`. Install them with `sudo apt-get install -y rsync unzip` if absent; activation copies the compiled web files with rsync.

Keep the existing secrets. Do not rotate `JWT_SECRET_KEY` as part of this update: it also protects encrypted release codes/outbox payloads. Ensure `ADMIN_EMAIL` matches the deployed admin. If the initial admin account already exists, leave `ADMIN_PASSWORD=` empty unless intentionally synchronizing its password.

Optional report recipients can be appended to the existing private file using `sudo nano /etc/achuppori/backend.env`:

```dotenv
REPORT_PRINCIPAL_EMAIL=YOUR_APPROVED_PRINCIPAL_ADDRESS
REPORT_ACCOUNTS_EMAIL=YOUR_APPROVED_ACCOUNTS_ADDRESS
REPORT_SYSADMIN_EMAIL=YOUR_APPROVED_REPORT_ADMIN_ADDRESS
REPORT_DEPARTMENT_EMAILS={"CSE":"APPROVED_CSE_ADDRESS","ECE":"APPROVED_ECE_ADDRESS"}
```

Set only verified destinations. Missing destinations or SMTP failures are reported as failed deliveries. There is no inferred `hod.CODE@...` recipient. The report button sends on request; a calendar scheduler is not installed by this release. Existing SMTP/Razorpay credentials continue to be used. The current institutional-email policy permits `nec.edu.in` and the configured admin address; explicitly configure `ALLOWED_STUDENT_EMAIL_DOMAINS` if the college uses additional student domains.

## 5. Cut over during maintenance

Finish physical jobs and pause use of the service. Use the actual previous directory detected in step 1; `release-001` and older dated releases are only historical examples.

```bash
cd /opt/achuppori/releases/release-20261117-r1
sudo bash deploy/docker/upgrade.sh "${PREVIOUS_RELEASE:?Identify the current release in step 1 first}"
```

The script checks for active released/printing jobs, encrypts the environment backup and saves previous pointers, stops the old API/worker, backs up MySQL/documents, starts the new image, then switches the frontend symlink. If backup fails it restarts the previous release. If new startup fails, it leaves the frontend link unchanged and stops for diagnosis. Read the printed backup location. Both releases use the same Compose project `achuppori`, so the final cutover replaces the previous services on the same port.

There is no Apache edit/reload and no domain change in this update. A new backend port would require changing Apache; keep 8010 for the final service. Do not run the first-install scripts or SQL.

## 6. Verify before reopening normal use

```bash
sudo bash deploy/docker/achuppori ps
sudo bash deploy/docker/achuppori logs --tail=100 api worker
curl -fsS http://127.0.0.1:8010/health
curl -fsS https://nec.edu.in/achuppori/health
curl -fsS https://nec.edu.in/achuppori/env.json
curl -fI https://nec.edu.in/achuppori/downloads/achuppori.apk
sudo docker stats --no-stream
```

Hard refresh the browser. Verify existing college applications, admin login, departments/printers/users, populated reports, Excel/PDF/CSV exports and filters, SMTP, a payment/webhook, existing paid release codes, station heartbeat and one physical print. Check repeated release protection and retry/refund restrictions. A static health response alone does not prove those integrations.

Report totals describe order/job values and resource use, not provider settlement or bank-verified receipts. Reconcile actual money with Razorpay before treating reports as accounts reconciliation.

Containers use the server's CPU/RAM. This release retains the existing resource policy; it does not invent hard limits without workload/capacity data. Inspect `docker stats`, especially during PDF/report generation. Set tested limits separately if needed for the shared server.

## 7. Agent update (separate computer)

The backend keeps the existing device token/heartbeat protocol. A backend-only update does not require immediate agent replacement or re-registration. To install the agent-side fixes later, finish printing and stop `print-agent` on the Pi. Back up its directory and journal, then copy only the new `print-agent/app`, `scripts`, `deploy`, and `requirements.txt` from the package. Preserve `.env`, storage, logs, CUPS queues and tokens. Rerun its deployment script as the station user and verify heartbeat and physical output. Never run two agent instances with the same credentials.

## Rollback

Retain previous image, backend directory and frontend directory. The November 27 security update adds guest-session, email-challenge, rate-counter, release-code and migration tables plus a document-session index, and encrypts legacy release-code JSON. Back up before startup migration and do not roll back blindly to code that expects plaintext release codes. The exact running college version is not known; compare its schema before rollback because other accumulated updates may migrate it. Never restore an old production DB over newer payments automatically.

If the new release fails before acceptance, inspect logs. During maintenance, select the previous image using its wrapper:

```bash
sudo bash /opt/achuppori/releases/release-20261117-r1/deploy/docker/achuppori stop
sudo bash "$PREVIOUS_RELEASE/deploy/docker/achuppori" up -d --no-build --wait
```

Restore the previous web link from the saved `previous-web.txt` only after verifying its target. Create a temporary symlink in the same directory and use `mv -Tf` to switch it; do not delete frontend release directories.

The new notification worker must be stopped before running an older backend. Retained queued notifications will wait until the new worker returns. Clear any deliberately configured bootstrap admin/station credentials from an old release's environment before running it if they would reset accounts; preserve the actual JWT/DB/provider secrets.

For a necessary DB/files restore, stop both services, confirm the exact backup folder and lost-new-data implications, then dry-run the new restore tool:

```bash
sudo bash /opt/achuppori/releases/release-20261117-r1/deploy/docker/achuppori restore --backup-dir /var/backups/achuppori/EXACT_BACKUP_FOLDER --dry-run
```

Use `--confirm` only after deciding to overwrite the target DB/files. This is a recovery operation, not the normal update path. The storage restore overlays files; preserve the current storage snapshot separately and inspect stale files before reopening. After a root-run restore, restore container ownership with `sudo chown -R 10001:10001 /var/lib/achuppori/storage`. Verify restored DB, documents, release codes, payments and printer state before accepting new work.

## Android release

Install `achuppori-1.0.3+5004.apk` from the bundle after verifying `SHA256SUMS`. It uses the existing application ID and release keystore so it can update an installation signed with that same key. The version code 5004 exceeds previous split APK codes 1003/2003/4003. Back up the keystore separately; never upload it or key.properties. The app connects to `https://nec.edu.in/achuppori` and has no admin routes. Admin access remains on the website at `/achuppori/#/admin/login`. Test installation over the existing app, student OTP, upload, payment, and order history on a physical Android device before distributing broadly. SHA-256 files detect corruption; they are not digital signatures. The APK itself is digitally signed.

## Monthly database backup

From the extracted release directory on the NEC server, install the timer with the existing host backup environment:

\`\`\`bash
sudo install -d -m 0755 /opt/achuppori/backup-tools
sudo install -m 0644 scripts/{monthly_backup,backup_production,backup_crypto,production_config}.py /opt/achuppori/backup-tools/
sudo install -m 0644 scripts/systemd/achuppori-monthly-backup.{timer,service} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now achuppori-monthly-backup.timer
sudo systemctl start achuppori-monthly-backup.service
systemctl list-timers achuppori-monthly-backup.timer
sudo journalctl -u achuppori-monthly-backup.service -n 20 --no-pager
\`\`\`

Monthly copies live under /var/backups/achuppori/monthly/YYYY-MM-DD-Month with a SHA-256 manifest. The timer uses India time and catches up after downtime. Monthly snapshots are encrypted; review and expire copies older than twelve months unless institutional retention requires otherwise. Student document files are excluded. A second run within the same month reuses the published snapshot. Verify the manifest and restore a copy into an isolated database before relying on this schedule.
