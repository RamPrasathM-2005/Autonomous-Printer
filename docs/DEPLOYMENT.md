# Server deployment

The college server (Ubuntu 24.04, `web-ProLiant-DL380-Gen9`) runs Achuppori with one command, `achuppori`. It pulls the code from GitHub, builds it on the server, and switches over only when you run it. Nothing updates by itself, and nobody needs to build or copy a ZIP on a laptop.

```text
Laptop (Windows)            GitHub (main)               College server
edit, test, push   ──────►  RamPrasathM-2005/   ──────► sudo achuppori update
                            Autonomous-Printer          builds, backs up, switches, verifies
```

## What lives where

| Item | Location |
|---|---|
| Code checkout (read-only, updated by the command) | `/opt/achuppori/source` |
| Backend releases | `/opt/achuppori/releases/<release>`; `current` and `previous` links in `/opt/achuppori` |
| Website releases | `/var/www/html/nec.edu.in/achuppori/releases/<release>`; Apache serves `.../achuppori/current` |
| Settings and secrets | `/etc/achuppori/backend.env` (root, 0600) |
| Keys | `/etc/achuppori/keys/otp-keys.json`, `/etc/achuppori/keys/backup.key` |
| Uploaded documents | `/var/lib/achuppori/storage` |
| Backups | `/var/backups/achuppori` |
| Containers | `achuppori-api-1`, `achuppori-worker-1` on `127.0.0.1:8010` |

A release is named `<date>-<time>-<commit>`, for example `20261215-1030-9f3c2ab`.

## Commands

```bash
sudo achuppori status            # running release, health, how many new commits are on GitHub
sudo achuppori update            # build and switch to the latest main
sudo achuppori update <branch|tag|commit>
sudo achuppori rollback          # back to the previous release; orders and payments are kept
sudo achuppori logs              # follow API and worker logs (logs api / logs worker)
sudo achuppori env               # edit settings, then restart
sudo achuppori restart
sudo achuppori backup            # encrypted database and document backup
sudo achuppori apk achuppori.apk [achuppori-x86_64.apk]   # publish a signed Android build
```

## What `update` does

1. Fetches GitHub and shows the incoming commits. Nothing changes until you answer `y`.
2. Builds the backend image and the website on the server while the current site keeps running. The first build downloads Flutter (about 10 minutes); later builds reuse it.
3. Checks the settings, database, storage and document sandbox with the new version.
4. Waits for any print in progress to finish.
5. Pauses customer writes at Apache (pages still load), stops the old version and takes an encrypted backup.
6. Updates the database (only adds tables and columns), starts the new version and switches the website.
7. Verifies the site through Apache: pages, assets, health, payment mode and APK.
8. Reopens writes. Keeps the last three releases and five pre-update backups.

If step 6 or 7 fails, it restores the backup, starts the previous release and reopens writes. If anything before step 5 fails, the site was never touched.

## First time on the NEC server

The server already runs `release-20261204-r1` with live payments. These steps adopt it without stopping it.

**1. Check internet access from the server.** The build downloads code and packages.

```bash
curl -sSI https://github.com | head -1
curl -sSI https://storage.googleapis.com | head -1
curl -sSI https://pub.dev | head -1
curl -sSI https://pypi.org/simple/ | head -1
sudo docker pull debian:bookworm-slim && sudo docker pull python:3.12-slim-bookworm
```

Each must succeed. If one is blocked, ask the network team to allow `github.com`, `storage.googleapis.com`, `pub.dev`, `pypi.org`, `files.pythonhosted.org`, `deb.debian.org`, `registry-1.docker.io` and `production.cloudflare.docker.com`.

A certificate error (`self-signed certificate in certificate chain`) means the campus firewall is inspecting HTTPS. Ask the network team to exempt the server for these sites. Do not turn certificate checks off. If access cannot be opened, use the ZIP method in [MANUAL_PRODUCTION_DEPLOYMENT.md](MANUAL_PRODUCTION_DEPLOYMENT.md), without its data reset.

**2. Install the tools and the command.**

```bash
sudo apt-get install -y git rsync python3-venv
sudo git clone https://github.com/RamPrasathM-2005/Autonomous-Printer.git /opt/achuppori/source
sudo bash /opt/achuppori/source/deploy/server/achuppori setup
sudo achuppori status
```

`setup` finds the running release from its containers and records it as `current`. Run it once; afterwards always use `sudo achuppori update`.

**3. Razorpay dashboard.** Under Webhooks for `https://nec.edu.in/achuppori/api/payments/webhook`, keep `payment.captured` and `order.paid`, and add `refund.created` and `refund.processed`. A refund made in the dashboard then cancels the print automatically.

**4. First update.**

```bash
sudo achuppori update
```

Then open `https://nec.edu.in/achuppori` on a phone, pay for a one-page print and release it at a station. In the admin console, open Reconciliation, press Sync and check the payment appears.

## Settings

`sudo achuppori env` opens `/etc/achuppori/backend.env`. Type secrets only in that editor, never in chat or on a command line. Required production values:

```text
ENVIRONMENT=production
ROOT_PATH=/achuppori
STORAGE_ROOT=/data/storage
ALLOWED_ORIGINS='["https://nec.edu.in"]'
EMAIL_PROVIDER=smtp
DATABASE_URL=mysql+pymysql://<user>:<password>@127.0.0.1:3306/<database>
JWT_SECRET_KEY=<keep the existing value>
SMTP_HOST / SMTP_USER / SMTP_PASSWORD / SMTP_FROM_EMAIL / ADMIN_EMAIL
RAZORPAY_KEY_ID=rzp_live_...
RAZORPAY_KEY_SECRET=<live key secret>
RAZORPAY_WEBHOOK_SECRET=<live webhook secret>
STAFF_ACCESS_REQUIRED=false      # true once the Cloudflare Access staff app exists
```

The full list with comments is [deploy/docker/backend.env.example](../deploy/docker/backend.env.example). The Razorpay key is shared with the fee portal; rotate it only together with that team.

Keep an encrypted offline copy of `/etc/achuppori/keys`. Without `otp-keys.json` paid release codes cannot be read, and without `backup.key` backups cannot be restored. Key rotation is described in [SECURITY_OPERATIONS.md](SECURITY_OPERATIONS.md).

## Rollback and restore

`sudo achuppori rollback` switches code back to the previous release and keeps all data. This is safe because updates only add tables and columns.

To return the database itself to a backup (for example after data was damaged), stop the service and restore with the release's tools:

```bash
R=/opt/achuppori/current
sudo docker compose -p achuppori --env-file $R/release.env -f $R/deploy/docker/compose.yaml stop worker api
sudo ACHUPPORI_BACKUP_KEY_FILE=/etc/achuppori/keys/backup.key $R/ops-venv/bin/python $R/scripts/restore_production.py \
  --env-file /etc/achuppori/backend.env --storage-dir /var/lib/achuppori/storage --backup-dir <backup folder> --dry-run
# repeat with --confirm instead of --dry-run, then:
sudo achuppori restart
```

Payments captured after the backup are still at Razorpay; the worker picks them up again after the restore.

## Android APK

The APK is signed on the release laptop (see [ANDROID_SECURITY_RELEASE.md](ANDROID_SECURITY_RELEASE.md)); the signing key never goes to the server or GitHub. Copy the signed files to the server, then:

```bash
sudo achuppori apk ~/achuppori.apk ~/achuppori-x86_64.apk
```

Updates carry the published APK into every new release.

## Cloudflare and caching

Each build puts its files in a new `flutter-assets-<hash>/` folder, so Cloudflare never serves a mix of old and new files. Older asset folders are replaced by a small script that moves stale pages to the live build. No cache purge is needed. Details: [CLOUDFLARE_CACHE_RULE.md](CLOUDFLARE_CACHE_RULE.md).

## A brand-new server

1. Install Docker, Apache, MariaDB client and tools: `sudo apt-get install -y docker.io docker-compose-v2 apache2 mariadb-client git rsync python3-venv curl`.
2. Create the MySQL database and user, then `/etc/achuppori/backend.env` (0600) from the example.
3. Create the keys once: `sudo python3 /opt/achuppori/source/scripts/initialize_security_keys.py --directory /etc/achuppori/keys` (needs `python3-cryptography`), then `sudo chown 10001:10001 /etc/achuppori/keys/otp-keys.json`.
4. Create `/var/lib/achuppori/storage` owned by `10001:10001`, and add [deploy/apache/achuppori-subpath.conf](../deploy/apache/achuppori-subpath.conf) inside the HTTPS virtual host.
5. Clone the code and run `sudo bash /opt/achuppori/source/deploy/server/achuppori setup`, then `sudo achuppori update`. The first update installs the first release; publish the APK afterwards with `sudo achuppori apk`.
