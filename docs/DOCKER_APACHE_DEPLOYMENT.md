> Security candidate prerequisite: read [SECURITY_OPERATIONS.md](SECURITY_OPERATIONS.md) before following deployment commands. Independent private keys, encrypted backups and Linux parser isolation are required. The current candidate has no verified Docker image or new signed APK; historical release artifacts below do not certify it.

> Updating the existing college installation? Use [UPGRADE_EXISTING_SERVER.md](UPGRADE_EXISTING_SERVER.md) for release-20261117-r1. Do not repeat first-install database or secret preparation.

# Docker deployment: Apache, existing MySQL, and a remote print agent

For a server already running Achuppori, follow [UPGRADE_EXISTING_SERVER.md](UPGRADE_EXISTING_SERVER.md). Keep its existing environment file, MySQL database, storage, Apache configuration and port 8010. Do not rerun first-install SQL or the preparation script during an update.

This is the current Docker runbook. The older ERP/systemd and offline ZIP guides describe a different installation method; do not mix them with this one. Local checks are not proof of the college's TLS, SMTP, payment provider, MySQL, or printer.

Default public URL: `https://nec.edu.in/achuppori/`. The release's `release.json` and `web/env.json` record its actual URL. Commands below assume this default and an example release name `release-001`; use the name of the delivered archive throughout.

## Deployment method

For the first installation, transfer the prepared ZIP and its `.sha256` file through AnyDesk. If supplied, also transfer the tested Linux/amd64 image tar and its checksum: it lets an x86_64 server skip rebuilding the backend. The ZIP includes compiled Flutter web files, backend source, Docker definitions, Apache routing, and clean agent source. Ubuntu needs Docker, but does not need Flutter or a host Python installation for the backend. Docker installation needs access to its package repository. Building instead of loading the image also needs registry and PyPI access.

For repeated deployments, use a private registry with tested versioned images (prefer immutable digests). A registry avoids rebuilding Python dependencies on the server but does not replace frontend files, Compose, Apache configuration, secrets, or database backups. GitHub can distribute source, but the current uncommitted changes are not on GitHub; it also does not avoid frontend builds. No Git commit/push, Docker Hub login, or image publication is performed by these scripts.

If outbound package access is blocked, build a Linux image for the server's CPU architecture on a connected machine, export it with `docker save`, transfer it, and import with `docker load`. Docker's Ubuntu packages still need a separately prepared offline installation. Do not bypass certificate or package signature checks.

## Architecture and paths

```text
Browser -> HTTPS Apache -> /achuppori/ static Flutter files
                       -> /achuppori/api/ -> 127.0.0.1:8010 Docker API
Docker API + worker -> existing host MySQL and persistent document directory
Agent -> outbound HTTPS -> backend (heartbeat, jobs, downloads, status)
Agent -> local CUPS -> LAN or USB printer
Touchscreen -> http://127.0.0.1:5001/kiosk
```

| Path | Purpose |
| --- | --- |
| `/opt/achuppori/releases/RELEASE` | Versioned backend source and deployment files |
| `/etc/achuppori/backend.env` | Private production settings read by Compose |
| `/etc/achuppori/create-database.sql` | Private first-install SQL with generated password |
| `/var/lib/achuppori/storage` | Documents shared by API and worker; retained across releases |
| `/var/www/html/nec.edu.in/achuppori/releases/RELEASE` | Public frontend release |
| `/var/www/html/nec.edu.in/achuppori/current` | Symlink selecting the public frontend |
| `/etc/apache2/achuppori/routes.conf` | Include inside existing HTTPS virtual host |
| `~/print-agent/.env` on agent | Station credentials and deployed backend URL |

Compose supplies backend settings as environment variables; they override the backend's development `.env` loader. No `.env` is copied into the image and no Windows paths are needed on Ubuntu. The image runs as UID/GID 10001, with read-only root filesystem, dropped capabilities and writable persistent storage. Host networking is intentional on Linux: it reaches existing MySQL through 127.0.0.1 without exposing 3306. It does not provide network-namespace isolation. The API binds only 127.0.0.1:8010. Do not change it to 0.0.0.0 or add public port mappings.

## 1. Laptop preparation (already performed for the delivered archive)

From the repository root in PowerShell:

```powershell
python scripts/package_deployment.py --release release-001 --url https://nec.edu.in/achuppori
```

This builds Flutter with `/achuppori/` base href and an explicit backend URL. Packaging uses an allowlist and excludes local secrets, virtual environments, documents, databases, logs and caches. It generates per-file checksums and an archive checksum in `release-artifacts/`. Choose a new release name for future packages; existing archives are not overwritten. Keep release names unique on the server as well.

/Pass `--apk PATH_TO_SIGNED_APK` to include the Android release at `/achuppori/downloads/achuppori.apk`. The November 17 update bundle includes it. Backend and agent dependencies are pinned with hashes. Retain the tested immutable image and audit any regenerated locks.

## 2. Inspect and back up the college Ubuntu server

All following server commands run in the remote Ubuntu terminal through AnyDesk, not laptop PowerShell. Obtain the college's maintenance window and backup arrangements for this shared server.

```bash
cat /etc/os-release
uname -m
df -h
free -h
sudo apache2ctl -S
sudo apache2ctl -M
sudo apache2ctl configtest
sudo ss -ltnp
sudo systemctl status apache2 mysql --no-pager
mysql --version
sudo grep -RInE 'ServerName|DocumentRoot|ProxyPass|RewriteRule' /etc/apache2/sites-enabled/
```

Identify the actual HTTPS virtual-host file and confirm port 8010 is unused. If another proxy terminates TLS, arrange its routing and trusted forwarded headers first; the bundled Apache include assumes placement in the HTTPS host. Confirm existing IMS works. Do not replace its virtual host, restart unrelated PM2 applications, install Nginx, or expose MySQL publicly.

```bash
BACKUP="/var/backups/achuppori-before-$(date +%Y%m%d-%H%M%S)"
sudo install -d -m 700 "$BACKUP"
sudo cp -a /etc/apache2 "$BACKUP/apache2"
echo "$BACKUP"
```

## 3. Transfer, verify and unpack

Transfer `achuppori-release-001.zip` and `achuppori-release-001.zip.sha256` into `~/achuppori-upload` using AnyDesk. Do not transfer laptop `.env` files.

```bash
sudo apt-get update
sudo apt-get install -y unzip rsync openssl curl ca-certificates
cd "$HOME/achuppori-upload"
sha256sum -c achuppori-release-001.zip.sha256
test ! -e "$HOME/achuppori-release-001"
mkdir "$HOME/achuppori-release-001"
unzip achuppori-release-001.zip -d "$HOME/achuppori-release-001"
cd "$HOME/achuppori-release-001"
sha256sum -c SHA256SUMS
```

Stop on checksum failure. Checksums detect transfer corruption; trust the source and compare against the laptop checksum separately if needed. If any `test` check fails, stop rather than running the following commands.

## 4. Install Docker and prepare first-time settings

```bash
sudo bash deploy/docker/install-docker-ubuntu.sh
sudo bash deploy/docker/prepare-server.sh
```

The Docker installer uses the official Ubuntu repository, refuses conflicting installed packages, and does not silently uninstall anything. It does not add users to the Docker group. Installation requires functioning HTTPS/package access. `NOSPLIT`, TLS or captive-portal errors must be resolved with college IT.

The preparation script creates private configuration with separate random DB/JWT/admin secrets. It refuses to overwrite existing backend settings or reuse UID/GID 10001 if assigned to a host account. If a previous installation exists, inspect it and follow the update procedure instead. It does not modify MySQL or Apache.

```bash
sudo nano /etc/achuppori/backend.env
```

Replace every remaining `REPLACE_...` value: admin email, SMTP configuration, Razorpay test credentials and webhook secret. Keep the generated database/JWT secrets. The generated admin password can be read privately in this file. Use single-quoted values for passwords containing `$` or `#`; do not `source` the file. `STORAGE_ROOT=/data/storage` is a container path, not the host path. CORS uses the origin only, such as `https://nec.edu.in`.

If you change the database password, update both this file and the first-time SQL; use URL encoding for reserved characters in database URLs. Generated hex avoids that issue. Never paste secret file contents in chat or print `docker compose config` without `--quiet`.

## 5. Create the independent MySQL database

Review privately:

```bash
sudo nano /etc/achuppori/create-database.sql
```

It creates only database `achuppori`, user `achuppori_app` at host `127.0.0.1`, and privileges on that database. It does not touch IMS. Run once using the college's database-admin method. Where root socket access is enabled:

```bash
sudo sh -c 'mysql < /etc/achuppori/create-database.sql'
mysql -h 127.0.0.1 -u achuppori_app -p achuppori -e 'SELECT CURRENT_USER(), DATABASE();'
```

Enter the generated password from the private configuration. Stop on errors; do not grant user access from `%` as a workaround. The application initializes/synchronizes schema at startup, requiring DDL privileges on its own database. Existing laptop SQLite data is not automatically migrated. Keep MySQL enabled at boot through the college's existing service configuration.

## 6. Install this release and build the image

From the extracted release directory:

```bash
test ! -e /opt/achuppori/releases/release-001
sudo install -d -m 755 /opt/achuppori/releases/release-001
sudo rsync -a ./ /opt/achuppori/releases/release-001/
sudo chown -R root:root /opt/achuppori/releases/release-001
cd /opt/achuppori/releases/release-001
sudo bash deploy/docker/achuppori config --quiet
```

Choose ONE image method. Recommended when the supplied image is available and `uname -m` reports `x86_64`:

```bash
cd "$HOME/achuppori-upload"
sha256sum -c achuppori-backend-release-001-linux-amd64.tar.sha256
sudo docker load -i achuppori-backend-release-001-linux-amd64.tar
cd /opt/achuppori/releases/release-001
```

Otherwise build for the server's architecture from the included source:

```bash
sudo bash deploy/docker/achuppori build --pull api
```

For either method:

```bash
sudo bash deploy/docker/achuppori run --rm --no-deps api python deployment_check.py
```

The preflight checks required configuration, MySQL connectivity and writable storage without changing database schema. It does not send emails/payments or certify the physical printer. Resolve failures before proceeding. Keep one API process and one worker; do not also run the old systemd backend/worker units.

```bash
sudo bash deploy/docker/achuppori up -d --wait --wait-timeout 180
sudo bash deploy/docker/achuppori ps
sudo bash deploy/docker/achuppori logs --tail=100 api worker
curl -fsS http://127.0.0.1:8010/health
sudo ss -ltnp
```

Confirm 127.0.0.1:8010 only. The worker starts after API health during Compose startup. Restart policies handle exited processes, not a merely unhealthy or logically stuck process; monitor logs and health. `/health` is not a continuous DB/provider check.

## 7. Publish the frontend and Apache include

```bash
test ! -e /var/www/html/nec.edu.in/achuppori/releases/release-001
sudo install -d -m 755 /var/www/html/nec.edu.in/achuppori/releases/release-001
sudo rsync -a web/ /var/www/html/nec.edu.in/achuppori/releases/release-001/
sudo chown -R root:root /var/www/html/nec.edu.in/achuppori/releases/release-001
sudo find /var/www/html/nec.edu.in/achuppori/releases/release-001 -type d -exec chmod 755 {} \;
sudo find /var/www/html/nec.edu.in/achuppori/releases/release-001 -type f -exec chmod 644 {} \;
test ! -e /var/www/html/nec.edu.in/achuppori/current
sudo ln -s /var/www/html/nec.edu.in/achuppori/releases/release-001 /var/www/html/nec.edu.in/achuppori/current
sudo install -d -m 755 /etc/apache2/achuppori
sudo install -m 644 deploy/apache/achuppori-subpath.conf /etc/apache2/achuppori/routes.conf
sudo a2enmod proxy proxy_http headers alias dir
```

Edit the actual existing HTTPS virtual-host file identified earlier. INSIDE `<VirtualHost ...:443>`, before catch-all `ProxyPass` rules, add:

```apache
Include /etc/apache2/achuppori/routes.conf
```

Check existing rewrite rules for catch-all routing that might intercept `/achuppori/`; add a suitable exclusion in that specific configuration. Do not enable this fragment globally with `a2enconf`. Do not create a competing virtual host or replace the existing certificate. The existing domain certificate covers this path.

```bash
sudo apache2ctl configtest
# Only after Syntax OK:
sudo systemctl reload apache2
curl -I https://nec.edu.in/achuppori/
curl -fsS https://nec.edu.in/achuppori/env.json
curl -fsS https://nec.edu.in/achuppori/health
```

Check existing IMS again and inspect browser network requests: API calls must go to `/achuppori/api/`, never root `/api/` or laptop localhost. Test a frontend deep link/refresh as well as the landing page. Only compiled files are public; private backend configuration and documents remain outside `/var/www`.

## 8. Providers and initial administrator

Log in with the configured admin email and generated password. After verifying access, clear `ADMIN_PASSWORD=` in the private environment file and recreate the containers if you do not want every startup to synchronize that password again. Do not clear it before the initial account exists.

Configure the Razorpay test webhook URL:

```text
https://nec.edu.in/achuppori/api/payments/webhook
```

The handler recognizes `payment.captured` and `order.paid`. Set the same webhook secret as the backend. Confirm delivery and signature handling, SMTP OTP delivery and complete test transactions before changing to live keys. A campus-only domain cannot receive public webhooks without a suitable public ingress.

## 9. Printer-side computer: agent and CUPS

This is a separate Linux/Raspberry Pi terminal. The agent and printer need local connectivity; the server can be on another network. The agent needs outbound DNS/HTTPS to the college domain. No public agent IP, inbound port forwarding, shared server filesystem, or open public port 5001/631 is required. Campus client isolation, captive portals and DNS/NAT hairpin restrictions still matter.

Copy the archive's clean `print-agent/` folder to `~/print-agent` on the printer-side machine. If it already has an agent installation, preserve `.env`, storage/journal and logs; stop the old service and update code only after active jobs finish. Never run duplicate copies of a station agent.

In deployed admin, create the station/agent with a unique ID and an explicitly supplied token generated with `openssl rand -hex 32`. Keep that token: the current backend does not return its internally generated plaintext token in the created agent object.

```bash
python3 --version
getent hosts nec.edu.in
curl -fsS https://nec.edu.in/achuppori/health
cd "$HOME/print-agent"
cp .env.example .env
chmod 600 .env
nano .env
```

Use Python 3.12+ where supported by the device OS. Set the registered `AGENT_ID` and `AGENT_TOKEN`. The supplied template already sets the deployed URLs, `MOCK_CUPS=false`, local CUPS, loopback HTTP listener and local storage/log paths. Do not use the backend's JWT secret as the agent token.

```bash
cd "$HOME"
sudo bash print-agent/scripts/deploy.sh "$(id -un)"
sudo systemctl status print-agent --no-pager
sudo journalctl -u print-agent -n 100 --no-pager
curl -fsS http://127.0.0.1:5001/health
lpinfo -v
lpstat -p -d
```

Register the physical printer in local CUPS. Example only for a verified IPP Everywhere-capable printer/URI:

```bash
sudo lpadmin -p College_Printer -E -v ipp://192.168.1.50/ipp/print -m everywhere
lp -d College_Printer "$HOME/test-page.pdf"
```

Replace the IP/URI; use the appropriate driver for older/USB models. A DHCP reservation avoids changing printer IPs. Confirm a physical test page, then register/assign the exact discovered CUPS queue in deployed admin. Keep CUPS job history and the agent journal; they support restart/retry tracking.

Open `http://127.0.0.1:5001/kiosk` on the station touchscreen. The deploy script configures desktop autostart when Chromium exists. If absent, install the OS-supported Chromium package and rerun the script. Students scan a QR pointing to the deployed HTTPS website; the local kiosk handles release. Test correct/incorrect release codes, repeated release, physical page counts, offline printer, agent restart and connection recovery.

## 10. Operations, backup, updates and rollback

Run the wrapper from the currently deployed release:

```bash
sudo bash deploy/docker/achuppori ps
sudo bash deploy/docker/achuppori logs --tail=100 api worker
sudo bash deploy/docker/achuppori restart api worker
# After changing backend.env (restart alone does not reload environment):
sudo bash deploy/docker/achuppori up -d --force-recreate --wait
```

Before an update, stop accepting new orders, finish active prints, stop the API/worker during a maintenance window and take a consistent MySQL/storage backup. Allow for payment-webhook retries/reconciliation. Preserve private config, Apache config, the previous image, frontend release, and agent journal. Example DB dump where sudo socket administration is supported:

```bash
sudo install -d -m 700 /var/backups/achuppori
sudo sh -c 'umask 077; mysqldump --single-transaction --routines --triggers --no-tablespaces achuppori > /var/backups/achuppori/database-$(date +%Y%m%d-%H%M%S).sql'
sudo sh -c 'umask 077; tar -czf /var/backups/achuppori/files-$(date +%Y%m%d-%H%M%S).tar.gz /etc/achuppori /var/lib/achuppori/storage /etc/apache2/achuppori'
```

Use college backup credentials if sudo MySQL authentication is unavailable. Store an access-controlled off-server backup and verify restoration. The archive contains secrets/private documents and must never be served publicly.

For an update, install into a NEW release directory and use its matching generated `release.env`. Do not rerun first-time preparation/SQL. Build and preflight the new image, start it with its wrapper (same Compose project name `achuppori` replaces the previous containers), and publish its frontend to a new directory. Switch the frontend link only after backend health succeeds:

```bash
# Example after preparing release-002 and its web directory:
sudo ln -s /var/www/html/nec.edu.in/achuppori/releases/release-002 /var/www/html/nec.edu.in/achuppori/current.next
sudo mv -Tf /var/www/html/nec.edu.in/achuppori/current.next /var/www/html/nec.edu.in/achuppori/current
```

Check that `current.next` does not already exist first. Do not prune old images/releases until the new release is accepted. Rollback selects the previous image via that release's wrapper (`up -d --no-build`) and switches the web link back. Startup can migrate schema: verify backward compatibility before rollback, and do not overwrite new payment records by blindly restoring an old DB backup. A code rollback is not automatically a database rollback.

Before normal service: test existing IMS, admin/student auth, SMTP, uploads, test payments/webhooks, agent heartbeat, assigned printer, physical printing and duplicate/recovery cases. Test server reboot only in an approved window; confirm MySQL, Docker, API/worker and the separate agent all return.

## Optional private registry / offline image distribution

After testing a Linux image, tag it for your private registry and publish only when authorized. Do not publish secrets/source to a public registry unintentionally. On Ubuntu, authenticate using the registry's recommended token flow, edit `release.env` to the exact private image tag/digest, then:

```bash
sudo bash deploy/docker/achuppori pull
sudo bash deploy/docker/achuppori run --rm --no-deps api python deployment_check.py
sudo bash deploy/docker/achuppori up -d --no-build --wait
```

For offline image transfer on a connected build machine and Ubuntu respectively:

```bash
docker save -o achuppori-backend-release-001.tar achuppori-backend:release-001
sudo docker load -i achuppori-backend-release-001.tar
```

The image architecture must match `uname -m` on the server (commonly amd64/x86_64; Pi may be arm64). Retain the release package for web/Compose/Apache even when using registry or image tar distribution.

## References

- Docker installation: https://docs.docker.com/engine/install/ubuntu/
- Linux host networking: https://docs.docker.com/engine/network/drivers/host/
- Compose services: https://docs.docker.com/reference/compose-file/services/
- Apache proxy ordering: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html
- CUPS printer administration: https://www.cups.org/doc/admin.html
