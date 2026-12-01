# Manual production update: backend and frontend

Before switching releases, configure individual staff accounts, the staff Access application and phishing-resistant MFA as described in [Security operations](SECURITY_OPERATIONS.md#staff-sign-in-and-worker-readiness). Verify staff sign-in through the college edge on staging. Production staff sign-in requires the configured issuer and audience.


Target: the **existing** `https://nec.edu.in/achuppori/` installation with an
Apache HTTPS virtual host, Docker Compose project `achuppori`, host MySQL,
private `/etc/achuppori/backend.env`, `/var/lib/achuppori/storage`, and a
frontend `current` symlink. This is an operator runbook, not a script. Run
each block and stop on a failed check. No command here drops or clears
the database. The supplied server checks establish the active routes and
release paths; private configuration, migration behavior and live services
still require the checks below.

Observed on 30 November 2026: the active API and worker use
`release-20261124-r2`; the frontend symlink points to that release; both
health endpoints pass. Achuppori's Alias and ProxyPass rules are inline in
`/etc/apache2/sites-enabled/nec.edu.in.conf`. Preserve those working routes.

## Failure modes found in the source

| Symptom | Source finding / check |
| --- | --- |
| Old web build after upload | The prior Flutter bootstrap registered a caching service worker, and the compiled main file has the stable name `main.dart.js`. This release unregisters the Achuppori worker and bypasses Cloudflare cache on this path. Verify origin and edge release markers separately. |
| Wrong version or API target | Flutter needs `--base-href /achuppori/`; the web API chooses the same-origin `/achuppori/api/`. A build under `/` or a mismatched Apache alias can load mixed files. |
| Cloudflare page but backend fails | Apache routes `/achuppori/api/` and `/achuppori/health` to host loopback 8010. A green static page does not show API, MySQL, or worker health. |
| Docker starts but application fails | API startup runs schema and security migration, and mounts the persistent storage and OTP keyring. Check the private env, key file, MySQL, mount ownership, and startup logs. The read-only preflight checks configuration before startup. |
| Wrong or empty DB | Compose must load `/etc/achuppori/backend.env`; never copy laptop `backend/.env` or rerun first-install SQL. Inspect row counts before and after. |

The [cache-only Apache file](../deploy/apache/achuppori-cache-only.conf),
[Compose file](../deploy/docker/compose.yaml),
[Dockerfile](../backend/Dockerfile),
[Cloudflare rule](CLOUDFLARE_CACHE_RULE.md), and
[Flutter bootstrap](../frontend/web/flutter_bootstrap.js) are the deployment
files. No production secrets belong in this repository.

## 1. Inspect the live server first (Ubuntu SSH)

```bash
sudo docker ps --filter label=com.docker.compose.project=achuppori --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}'
readlink -f /var/www/html/nec.edu.in/achuppori/current
sudo test -f /etc/achuppori/backend.env
sudo test -f /etc/achuppori/keys/otp-keys.json
sudo test -d /var/lib/achuppori/storage
sudo apache2ctl configtest
curl -fsS http://127.0.0.1:8010/health
curl -fsS https://nec.edu.in/achuppori/health
sudo mysql -N -e 'SELECT COUNT(*) FROM information_schema.tables WHERE table_schema="achuppori";'
```

Both health responses must be JSON `status: healthy`; the table count must
be greater than zero. If the MySQL root socket is unavailable, have the DB
administrator verify this using their approved account. Locate the actual
Achuppori rules in the active Apache configuration. They may be inline:

```bash
sudo apache2ctl -S
sudo grep -RInE 'achuppori|8010' /etc/apache2/sites-enabled /etc/apache2/conf-enabled 2>/dev/null
sudo ss -ltnp '( sport = :8010 )'
```

Identify the old release from Compose, not from a guessed directory name.
The next command must print exactly one container ID:

```bash
API_CONTAINER="$(sudo docker ps --filter label=com.docker.compose.project=achuppori --filter label=com.docker.compose.service=api --format '{{.ID}}')"
printf '%s\n' "$API_CONTAINER"
OLD="$(sudo docker inspect "$API_CONTAINER" | python3 -c 'import json,re,sys; p=json.load(sys.stdin)[0]["Config"]["Labels"]["com.docker.compose.project.config_files"]; assert re.fullmatch(r"/opt/achuppori/releases/[^/]+/deploy/docker/compose[.]yaml",p), "Unexpected Compose layout"; print(p[:-len("/deploy/docker/compose.yaml")])')"
printf 'Current backend release: %s\n' "$OLD"
sudo test -f "$OLD/release.env"
```

If any path, project name, or active vhost differs, stop and adapt the
commands to the inspected layout. Keep this SSH terminal open so `$OLD`
persists. Check CPU architecture and free space before building:

```bash
uname -m
df -h / /opt /var
sudo docker compose --env-file "$OLD/release.env" -f "$OLD/deploy/docker/compose.yaml" ps
```

## 2. Receive the verified release ZIP on the server

The deployment ZIP contains a release ZIP and a tested Linux x86_64 Docker
image tar, each with a checksum. The release ZIP contains the compiled web
build, backend source, Compose and Apache files, this guide, the Cloudflare
rule, and a release marker. No private environment file or customer data is
included. Send both `achuppori-deployment-release-20261130-r4.zip` and its
`.zip.sha256` file to the on-site developer through WhatsApp **as documents**.
The developer downloads both files to the server without renaming them. Set
`SOURCE_DIR` to the directory containing those downloads. These commands run
locally in the server terminal; no SSH connection is needed:

```bash
RELEASE=release-20261130-r4
SOURCE_DIR="$HOME/Downloads"
test -f "$SOURCE_DIR/achuppori-deployment-$RELEASE.zip"
test -f "$SOURCE_DIR/achuppori-deployment-$RELEASE.zip.sha256"
install -d -m 700 "$HOME/achuppori-upload"
install -m 600 "$SOURCE_DIR/achuppori-deployment-$RELEASE.zip" "$HOME/achuppori-upload/"
install -m 600 "$SOURCE_DIR/achuppori-deployment-$RELEASE.zip.sha256" "$HOME/achuppori-upload/"
cd "$HOME/achuppori-upload"
sha256sum -c "achuppori-deployment-$RELEASE.zip.sha256"
unzip -q "achuppori-deployment-$RELEASE.zip"
sha256sum -c "achuppori-$RELEASE.zip.sha256"
sha256sum -c "achuppori-backend-$RELEASE-linux-amd64.tar.sha256"
test ! -e "$RELEASE"
mkdir "$RELEASE"
unzip -q "achuppori-$RELEASE.zip" -d "$RELEASE"
(cd "$RELEASE" && sha256sum -c SHA256SUMS)
```

Stop if any checksum fails. If the download is elsewhere, change only
`SOURCE_DIR` before running the block; keep both filenames unchanged.

## 3. Stage and preflight the new release (Ubuntu SSH)

Replace the release name with the one just uploaded. Nothing is live yet.
Do not point a second worker at the production database.

```bash
RELEASE=release-20261130-r4
STAGE="$HOME/achuppori-upload/$RELEASE"
NEW="/opt/achuppori/releases/$RELEASE"
test -f "$STAGE/backend/Dockerfile"
test -f "$STAGE/backend/app/main.py"
test -f "$STAGE/web/deployment.json"
test -f "$STAGE/web/index.html"
test -f "$STAGE/deploy/docker/compose.yaml"
test ! -e "$NEW"
sudo install -d -m 755 "$NEW"
sudo cp -a "$STAGE/." "$NEW/"
sudo chown -R root:root "$NEW"
sudo chmod -R go-w "$NEW"
sudo install -d -m 755 "$NEW/web/downloads"
printf 'ACHUPPORI_IMAGE=achuppori-backend:%s\n' "$RELEASE" | sudo tee "$NEW/release.env"
test "$(uname -m)" = x86_64
sudo docker load -i "$HOME/achuppori-upload/achuppori-backend-$RELEASE-linux-amd64.tar"
sudo docker image inspect "achuppori-backend:$RELEASE" --format '{{.Os}}/{{.Architecture}}'
sudo docker compose --env-file "$NEW/release.env" -f "$NEW/deploy/docker/compose.yaml" config --quiet
sudo docker compose --env-file "$NEW/release.env" -f "$NEW/deploy/docker/compose.yaml" run --rm --no-deps api python deployment_check.py
```

The image inspection must report `linux/amd64`. If loading fails, stop and
diagnose. Building from the included source is the fallback when the server
has working package access:

```bash
sudo docker build --pull -t "achuppori-backend:$RELEASE" "$NEW/backend"
```

The preflight reads the existing DB but does not run the API lifespan or
schema migration. If the OTP keyring is absent, **stop** and follow
[security key recovery](SECURITY_OPERATIONS.md); generating replacement keys
can make paid release codes unreadable. If the preflight fails, leave the old
release running. Review the error without posting env file contents.

Check pending physical work before downtime:

```bash
sudo docker compose --env-file "$NEW/release.env" -f "$NEW/deploy/docker/compose.yaml" run --rm --no-deps api python -c 'from app.config.database import SessionLocal; from app.db.models.print_job import PrintJob,PrintJobStatus; db=SessionLocal(); print(db.query(PrintJob).filter(PrintJob.status.in_([PrintJobStatus.RELEASED,PrintJobStatus.PRINTING])).count()); db.close()'
```

The result must be `0`. Rehearse this candidate's automatic startup
migrations against an isolated recent MySQL copy before using it on live data.
`Base.metadata.create_all`, `sync_schema` and security migration run at API
startup; a healthy `deployment_check.py` alone does not test them.

## 4. Maintenance window, backup, and backend cutover (Ubuntu SSH)

Pause new orders, finish printing, and allow in-flight payments to settle.
Arrange payment webhook retry/reconciliation for this maintenance window.
These commands use the *existing* MySQL root socket. If it is unavailable,
use an approved DBA backup method; do not insert a DB password into the
shell command or copy the private env into the release.

```bash
BACKUP="/var/backups/achuppori/manual-$RELEASE-$(date +%Y%m%d-%H%M%S)"
sudo install -d -m 700 "$BACKUP"
sudo docker compose --env-file "$OLD/release.env" -f "$OLD/deploy/docker/compose.yaml" stop api worker
sudo bash -c 'umask 077; mysqldump --single-transaction --quick --routines --triggers --events --no-tablespaces achuppori > "$1/database.sql"' _ "$BACKUP"
sudo bash -c 'umask 077; tar -C / -czf "$1/private-files.tar.gz" etc/achuppori var/lib/achuppori/storage' _ "$BACKUP"
sudo sha256sum "$BACKUP/database.sql" "$BACKUP/private-files.tar.gz" | sudo tee "$BACKUP/SHA256SUMS"
sudo sha256sum -c "$BACKUP/SHA256SUMS"
sudo test -s "$BACKUP/database.sql"
sudo test -s "$BACKUP/private-files.tar.gz"
sudo docker compose --env-file "$NEW/release.env" -f "$NEW/deploy/docker/compose.yaml" up -d --no-build --wait --wait-timeout 180
curl -fsS http://127.0.0.1:8010/health
sudo docker compose --env-file "$NEW/release.env" -f "$NEW/deploy/docker/compose.yaml" ps
sudo docker compose --env-file "$NEW/release.env" -f "$NEW/deploy/docker/compose.yaml" logs --tail=80 api worker
```

**Stop immediately** if backup or startup fails. The backup is plaintext
inside a root-only directory; move it to the institution's encrypted backup
store under its retention policy. Never download or attach it to a support
request. Keep the old image and release. Do not restore an older DB over new
payment records as a routine rollback.
If the backup failed **before** starting the new API, restart the old release:

```bash
sudo docker compose --env-file "$OLD/release.env" -f "$OLD/deploy/docker/compose.yaml" up -d --no-build --wait
```

## 5. Publish the web files and origin cache headers (Ubuntu SSH)

First preserve the existing signed APK if present; this source update does
not create one. The web release is immutable after publication.

```bash
WEB_BASE=/var/www/html/nec.edu.in/achuppori
WEB="$WEB_BASE/releases/$RELEASE"
test -L "$WEB_BASE/current"
test ! -e "$WEB"
sudo install -d -m 755 "$NEW/web/downloads" "$WEB"
if test -f "$WEB_BASE/current/downloads/achuppori.apk"; then sudo cp -a "$WEB_BASE/current/downloads/achuppori.apk" "$NEW/web/downloads/achuppori.apk"; fi
sudo cp -a "$NEW/web/." "$WEB/"
sudo chown -R root:root "$WEB"
sudo find "$WEB" -type d -exec chmod 755 {} +
sudo find "$WEB" -type f -exec chmod 644 {} +
sudo test ! -e /etc/apache2/conf-available/achuppori-cache-only.conf
sudo test ! -e /etc/apache2/conf-enabled/achuppori-cache-only.conf
sudo install -m 644 "$NEW/deploy/apache/achuppori-cache-only.conf" /etc/apache2/conf-available/achuppori-cache-only.conf
sudo apache2ctl -M 2>/dev/null | grep -q headers_module || sudo a2enmod headers
sudo a2enconf achuppori-cache-only
sudo apache2ctl configtest
sudo systemctl reload apache2
test ! -e "$WEB_BASE/current.next"
sudo ln -s "$WEB" "$WEB_BASE/current.next"
sudo mv -Tf "$WEB_BASE/current.next" "$WEB_BASE/current"
```

The new include changes cache headers only for `nec.edu.in/achuppori/`.
It does not edit the existing Alias, ProxyPass, rewrite, or virtual-host
directives. If configtest fails, **do not reload**. Disable the new include
and recheck before continuing:

```bash
sudo a2disconf achuppori-cache-only
sudo apache2ctl configtest
```

## 6. Cloudflare and release verification

Apply the scoped [Cache Rule](CLOUDFLARE_CACHE_RULE.md)
before cutover, and purge the listed Achuppori URLs after the web switch.
This account-level change cannot be
completed from the server SSH session. Compare the origin and edge responses:

```bash
curl -fsS --resolve nec.edu.in:443:127.0.0.1 https://nec.edu.in/achuppori/deployment.json
curl -fsS https://nec.edu.in/achuppori/deployment.json
curl -sSI https://nec.edu.in/achuppori/
curl -sSI https://nec.edu.in/achuppori/flutter_bootstrap.js
curl -sSI https://nec.edu.in/achuppori/main.dart.js
curl -sS -D - -o /dev/null https://nec.edu.in/achuppori/api/downloads/availability
curl -fsS https://nec.edu.in/achuppori/health
sudo mysql -N -e 'SELECT COUNT(*) FROM information_schema.tables WHERE table_schema="achuppori";'
```

The two deployment markers must match the new release. The main page,
bootstrap, JS, and API must have `Cache-Control: no-store`; no Achuppori
response should be `CF-Cache-Status: HIT`. Health must be JSON, never an
HTML fallback. The `--resolve` probe uses the local Apache TLS listener with
the production hostname, bypassing Cloudflare without skipping TLS checks.

In a browser, load the page once, then reload it to release an old service
worker controller. If an old tab still loads old code, close all Achuppori
tabs and clear **only this site's** browser storage/service worker. Check
DevTools Network for `main.dart.js`, bootstrap, and API URLs under
`/achuppori/`. Finally test admin login, an existing order, a payment using
approved live test procedure, agent heartbeat, and one physical print.
Confirm worker health and email outbox before reopening normal use.

## 7. Failure diagnosis and rollback boundary

```bash
sudo docker compose --env-file "$NEW/release.env" -f "$NEW/deploy/docker/compose.yaml" logs --tail=150 api worker
sudo journalctl -u apache2 -n 100 --no-pager
curl -sS -D - -o /dev/null https://nec.edu.in/achuppori/health
curl -sSI https://nec.edu.in/achuppori/deployment.json
```

`52x` with a healthy loopback API points to Apache/upstream/Cloudflare
routing. A wrong deployment marker with correct origin marker points to
Cloudflare/browser cache or the public route. A new API container that fails
preflight points to env, MySQL or mounts; a failure **after** startup can be
schema/security migration. Use request IDs and logs; do not infer root cause
from a generic browser error. For a failed cutover, keep payments paused.
Switching the web symlink back is safe; restarting old backend code requires
checking compatibility with any migration the new backend already ran.
Never automatically replace the current DB with the pre-cutover backup.
