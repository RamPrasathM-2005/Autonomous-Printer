# NEC server-room deployment for `release-20261202-r4`

Send `achuppori-update-bundle-release-20261202-r4.zip` and its `.zip.sha256` file as documents. The developer downloads both to `~/Downloads` on `web-ProLiant-DL380-Gen9` and runs the blocks below locally, in order, in the same Bash session. The ZIP includes the Linux amd64 image, compiled website, signed Android 1.0.8 downloads, print-agent files, backup tools and this guide as `MANUAL_DEPLOYMENT.md`.

**Release settings:** production backend, staff authentication, SMTP, MySQL and physical CUPS printing. **Only Razorpay uses Test Mode.** Arrange a maintenance window, the college Cloudflare administrator, the Razorpay test-account owner and someone at the printer. Confirm the expected SHA-256 with the sender before extracting the ZIP. Keep server secrets on site.

## 1. Verify the handoff and the running release

Start a fresh Bash shell. The first block defines the paths used below. A failed command stops this shell. Investigate the failed step before resuming. After a shell interruption, restore the variables and inspect which steps already completed, especially the database cleanup.

```bash
set -euo pipefail
umask 077
R=release-20261202-r4
PREV=release-20261124-r2
APP=/opt/achuppori
OLD="$APP/releases/$PREV"
NEW="$APP/releases/$R"
WEB=/var/www/html/nec.edu.in/achuppori
OLD_WEB="$WEB/releases/$PREV"
NEW_WEB="$WEB/releases/$R"
ENV_FILE=/etc/achuppori/backend.env
STORE=/var/lib/achuppori/storage
KEYS=/etc/achuppori/keys
REC="/var/backups/achuppori/cutover-$R"
PY="$NEW/ops-venv/bin/python"
BUNDLE="achuppori-update-bundle-$R.zip"
SITE=https://nec.edu.in/achuppori
old() { sudo docker compose -p achuppori --env-file "$OLD/release.env" -f "$OLD/deploy/docker/compose.yaml" "$@"; }
new() { sudo docker compose -p achuppori --env-file "$NEW/release.env" -f "$NEW/deploy/docker/compose.yaml" "$@"; }
origin() { curl --noproxy '*' --resolve nec.edu.in:443:127.0.0.1 --connect-timeout 5 --max-time 25 "$@"; }

cd "$HOME/Downloads"
sha256sum -c "$BUNDLE.sha256"
HANDOFF=$(mktemp -d "$HOME/achuppori-handoff.XXXXXX")
unzip -q "$BUNDLE" -d "$HANDOFF"
cd "$HANDOFF"
sha256sum -c SHA256SUMS
test "$(uname -m)" = x86_64
test "$(readlink -e "$WEB/current")" = "$OLD_WEB"
for service in api worker; do
  test "$(sudo docker inspect -f '{{.State.Running}} {{.Config.Image}} {{index .Config.Labels "com.docker.compose.project.config_files"}}' "achuppori-$service-1")" = "true achuppori-backend:$PREV $OLD/deploy/docker/compose.yaml"
  test "$(sudo docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data/storage"}}{{.Type}} {{.Source}} {{.RW}}{{end}}{{end}}' "achuppori-$service-1")" = "bind $STORE true"
done
sudo test -f "$ENV_FILE"
test "$(sudo stat -c '%u:%a' "$ENV_FILE")" = '0:600'
sudo test -d "$STORE"
sudo test -s "$OLD_WEB/downloads/achuppori.apk"
sudo apache2ctl configtest
curl -fsS --max-time 15 http://127.0.0.1:8010/health
origin -fsS "$SITE/release-info.json" | python3 -c 'import json,sys; assert json.load(sys.stdin)["release"] == sys.argv[1]' "$PREV"
old ps
df -h "$APP" "$STORE" /var/backups/achuppori
```

The recorded NEC vhost is `/etc/apache2/sites-enabled/nec.edu.in.conf`. Its inline Alias serves `/achuppori/` from `/var/www/html/nec.edu.in/achuppori/current/`. Its proxies map `/achuppori/api/` to `http://127.0.0.1:8010/api/` and `/achuppori/health` to `http://127.0.0.1:8010/health`. Preserve those routes. The `AH00558` warning alongside `Syntax OK` does not require a vhost change. Resolve any different release, storage mount or frontend target before proceeding.

## 2. Stage the candidate while the old services are online

Ubuntu needs `unzip`, `curl`, `python3.12` with `venv`, `mysql` and `mysqldump`. On Ubuntu 24.04, install missing prerequisites before the window from the college's approved repository (packages `unzip curl python3.12-venv mysql-client`). The ZIP supplies the Python wheels. The server does not need Flutter, a registry login or a backend build.

```bash
for tool in python3.12 mysql mysqldump; do command -v "$tool"; done
for dir in "$NEW" "$NEW_WEB" "$REC"; do sudo test ! -e "$dir"; sudo test ! -L "$dir"; done
sudo install -d -o root -g root -m 0700 "$REC"
sudo install -m 0600 "$ENV_FILE" "$REC/backend.env.before"
sudo install -d -o root -g root -m 0755 "$NEW" "$NEW_WEB"
sudo unzip -q "$HANDOFF/achuppori-$R.zip" -d "$NEW"
sudo bash -c 'cd "$1" && sha256sum --quiet -c SHA256SUMS' _ "$NEW"
sudo find "$NEW" -type d -exec chmod 0755 {} +
sudo find "$NEW" -type f -exec chmod 0644 {} +
grep -Fx "ACHUPPORI_IMAGE=achuppori-backend:$R" "$NEW/release.env"
sudo docker load -i "$HANDOFF/achuppori-backend-$R-linux-amd64.tar"
test "$(sudo docker image inspect --format '{{.Os}}/{{.Architecture}}' "achuppori-backend:$R")" = linux/amd64
sudo python3.12 -m venv "$NEW/ops-venv"
sudo "$PY" -m pip install --no-index --find-links "$NEW/host-tools" --require-hashes -r "$NEW/host-tools/requirements.txt"
sudo "$PY" -m pip check

for apk in achuppori.apk achuppori-x86_64.apk; do
  test -s "$NEW/web/downloads/$apk"
  test "$(stat -c %s "$NEW/web/downloads/$apk")" -le 25000000
done
echo "356c7f06f726057e6e10778a6e529fe34eb68cf317eb0f4150ceda88042789e1  $NEW/web/downloads/achuppori.apk" | sha256sum -c -
echo "7ef9c5a719e335bae4ed487d519991b069e8e2e4eb235178dc558c55b9e61ff1  $NEW/web/downloads/achuppori-x86_64.apk" | sha256sum -c -
sudo cp -a "$NEW/web/." "$NEW_WEB/"
for d in "$OLD_WEB"/flutter-assets-*; do
  test -d "$d" || continue
  name=$(basename "$d")
  [[ "$name" =~ ^flutter-assets-[0-9a-f]{20}$ ]] || { echo 'Unexpected old asset directory'; exit 1; }
  if ! test -e "$NEW_WEB/$name"; then sudo cp -a --reflink=auto "$d" "$NEW_WEB/"; fi
done
sudo cmp "$NEW/web/downloads/achuppori.apk" "$NEW_WEB/downloads/achuppori.apk"
sudo cmp "$NEW/web/downloads/achuppori-x86_64.apk" "$NEW_WEB/downloads/achuppori-x86_64.apk"
```

The website's Android button serves `/achuppori/downloads/achuppori.apk` (19,497,531 bytes) for both 32-bit and 64-bit ARM phones. Intel Android devices can use `/achuppori/downloads/achuppori-x86_64.apk` (11,816,798 bytes). Version 1.0.5 through 1.0.7 users can install 1.0.8 in place. The older 1.0.4 APK used a different signing key. Those users must finish active jobs and uninstall 1.0.4 once before installing 1.0.8 and signing in again. Uninstalling clears local app data.

For verified Android links, merge the Achuppori fingerprint from `$NEW/deploy/android/assetlinks.json` into the college's existing association at `https://nec.edu.in/.well-known/assetlinks.json`. Preserve existing statements and fingerprints. Verify that the domain-root URL returns the JSON over HTTPS and that a supported link opens in the installed app. [Android App Links](https://developer.android.com/training/app-links/configure-assetlinks)

## 3. Prepare credentials, keys and the Cloudflare rule

Keep the existing MySQL URL, JWT signing secret, SMTP account, department settings and staff accounts. Use the original private environment to initialize the key pair only when this installation has never had one. If a previously used key is missing, recover it from the operator's key store.

```bash
if ! sudo test -e "$KEYS/otp-keys.json" && ! sudo test -e "$KEYS/backup.key"; then
  sudo "$PY" "$NEW/scripts/initialize_security_keys.py" --directory "$KEYS" --legacy-env "$REC/backend.env.before"
fi
sudo test -s "$KEYS/otp-keys.json"
sudo test -s "$KEYS/backup.key"
sudo chown 10001:10001 "$KEYS/otp-keys.json"
sudo chown root:root "$KEYS/backup.key"
sudo chmod 0600 "$KEYS/otp-keys.json" "$KEYS/backup.key"
sudoedit "$ENV_FILE"
```

Keep a separate encrypted operator recovery copy of both keys. In the existing environment file, edit entries in place. Use `ENVIRONMENT=production`, `ROOT_PATH=/achuppori`, `STORAGE_ROOT=/data/storage`, `ALLOWED_ORIGINS='["https://nec.edu.in"]'` and `EMAIL_PROVIDER=smtp`. Keep a working `ADMIN_EMAIL` for alerts. Clear the values of `DEFAULT_PRINT_SERVER_ID` and `INTERNAL_AGENT_TOKEN` to prevent the old dummy station being recreated at startup. Existing administrators do not need a new bootstrap password.

- Enter the college's actual `STAFF_ACCESS_TEAM` slug and `STAFF_ACCESS_AUDIENCE`. Protect `nec.edu.in/achuppori/api/auth/admin/login` with the staff Cloudflare Access application and college MFA. Staff identity emails must match their Achuppori accounts.
- Supply the **test** `RAZORPAY_KEY_ID` (`rzp_test_…`), its matching `RAZORPAY_KEY_SECRET`, and the test webhook's `RAZORPAY_WEBHOOK_SECRET`. Configure `https://nec.edu.in/achuppori/api/payments/webhook` in the merchant's Test Mode for `payment.captured` and `order.paid`. Keep this endpoint outside the staff Access policy. Enter secrets using the editor, never in chat or inline shell commands.
- Have the Cloudflare operator apply the path-specific bypass before cutover and perform the scoped purge after the switch. See [Cloudflare cache instructions](CLOUDFLARE_CACHE_RULE.md).

Run the candidate preflight with the real private settings while the previous release still serves traffic. It checks credentials' format and mode, MySQL connectivity, the keyring, writable storage and PDF processing. The following compares the selected MySQL instance and database with the running API.

```bash
sudo chmod 0600 "$ENV_FILE"
new config --quiet
new run --rm --no-deps -T --pull never api python deployment_check.py --payment-mode test
dbid='from app.config.database import engine; from sqlalchemy import text; c=engine.connect(); print(c.scalar(text("SELECT CONCAT(@@hostname, CHAR(47), @@port, CHAR(47), DATABASE())"))); c.close()'
OLD_DB=$(old exec -T api python -c "$dbid")
NEW_DB=$(new run --rm --no-deps -T --pull never api python -c "$dbid")
test -n "$OLD_DB" && test "$OLD_DB" = "$NEW_DB" || { echo 'Database identity mismatch'; exit 1; }
DB_NAME=$(old exec -T api python -c 'from app.config.database import engine; from sqlalchemy import text; c=engine.connect(); print(c.scalar(text("SELECT DATABASE()"))); c.close()')
test -n "$DB_NAME"
```

## 4. Pause new writes and back up before changing MySQL

Finish active prints. Have the operator verify that **all existing orders and payments are pre-launch test data**, including any captures or refunds that need reconciliation. The cleanup covers every transaction in the selected database. A new test key cannot establish the mode of historical records. Stop here if any real transactions must be retained. Stop the old Pi agents after their queues drain.

The temporary Apache include blocks API writes on the college hostname. The persistent include sets the app's cache headers. Keep the working Alias, ProxyPass, TLS configuration and other college sites in place.

```bash
CACHE=/etc/apache2/conf-available/achuppori-cache-only.conf
GATE=/etc/apache2/conf-available/achuppori-cutover-write-gate.conf
sudo test ! -e "$GATE"
sudo test ! -e /etc/apache2/conf-enabled/achuppori-cutover-write-gate.conf
if sudo test -e "$CACHE"; then sudo cp -a "$CACHE" "$REC/cache.conf.before"; fi
if sudo test -e /etc/apache2/conf-enabled/achuppori-cache-only.conf; then sudo touch "$REC/cache.was-enabled"; fi
sudo install -m 0644 "$NEW/deploy/apache/achuppori-cache-only.conf" "$CACHE"
sudo install -m 0644 "$NEW/deploy/apache/achuppori-maintenance.conf" "$GATE"
sudo a2enmod headers
sudo a2enconf achuppori-cache-only achuppori-cutover-write-gate
sudo apache2ctl configtest
sudo systemctl reload apache2
test "$(origin -sS -D "$HANDOFF/gate.headers" -o /dev/null -w '%{http_code}' -X POST "$SITE/api/_deployment_gate")" = 403
grep -i '^X-Achuppori-Maintenance: 1' "$HANDOFF/gate.headers"
old stop worker api
test -z "$(sudo docker ps -q --filter label=com.docker.compose.project=achuppori)"
SNAP=$(sudo "$PY" "$NEW/scripts/backup_production.py" --env-file "$ENV_FILE" --storage-dir "$STORE" --backup-dir "$REC/before-schema" | python3 -c 'import json,sys; print(json.load(sys.stdin)["backup_path"])')
printf '%s\n' "$SNAP" | sudo tee "$REC/before-schema.path"
sudo "$PY" "$NEW/scripts/restore_production.py" --env-file "$ENV_FILE" --storage-dir "$STORE" --backup-dir "$SNAP" --dry-run
```

## 5. Upgrade the schema and clear dummy transactions and mappings

Keep all writers stopped. First add the new tables and columns, then inspect the actual row counts. No services start during either command.

```bash
new run --rm --no-deps -T --pull never api python -m app.db.migrate --schema-only
clear_data() { sudo "$PY" "$NEW/scripts/clear_production_data.py" --env-file "$ENV_FILE" --storage-dir "$STORE" --scope transactions-and-mappings --expect-database "$DB_NAME" "$@"; }
clear_data
```

Review `delete_rows` and `preserved_rows`. The deletion covers orders, payments, refunds, jobs, release codes, printers, agent registrations, discovered queues and their pending notices/replay records. Accounts (including administrators), departments, settings, documents, stored files and audit logs are retained. Apply once after confirming the preview.

```bash
test -z "$(sudo docker ps -q --filter label=com.docker.compose.project=achuppori)"
clear_data --apply --services-stopped --confirm CLEAR-TRANSACTIONS-AND-MAPPINGS --backup-dir "$REC/before-clear"
clear_data
new run --rm --no-deps -T --pull never api python -m app.db.migrate
```

The apply step takes and verifies another encrypted snapshot, deletes in one transaction with foreign keys enabled, and records completion. The second preview must show zero in every `delete_rows` entry and `cutover_completed: true`. A repeat apply is refused. The full migration then completes the security and storage backfills.

## 6. Start, switch and verify

```bash
new up -d --no-build --pull never --wait --wait-timeout 240 api worker
new ps
curl -fsS --max-time 10 http://127.0.0.1:8010/health
curl -fsS --max-time 10 http://127.0.0.1:8010/api/payments/capabilities | python3 -c 'import json,sys; assert json.load(sys.stdin)["paymentMode"] == "test"'
test "$(readlink -e "$WEB/current")" = "$OLD_WEB"
sudo ln -s "$NEW_WEB" "$WEB/.current-$R"
sudo mv -Tf "$WEB/.current-$R" "$WEB/current"
test "$(readlink -e "$WEB/current")" = "$NEW_WEB"
python3.12 "$NEW/scripts/verify_served_release.py" --web "$NEW_WEB" --release "$R" --route origin
```

Have the Cloudflare operator purge the path, then run the public check. Both checks verify the release markers, versioned bootstrap and JavaScript, APK bytes, API, worker and test payment mode. A failure here occurs **after** the switch. Keep the write gate active while investigating.

```bash
python3.12 "$NEW/scripts/verify_served_release.py" --web "$NEW_WEB" --release "$R" --route public
sudo a2disconf achuppori-cutover-write-gate
sudo apache2ctl configtest
sudo systemctl reload apache2
test "$(origin -sS -D "$HANDOFF/open.headers" -o /dev/null -w '%{http_code}' -X POST "$SITE/api/_deployment_gate")" = 404
if grep -qi '^X-Achuppori-Maintenance:' "$HANDOFF/open.headers"; then echo 'Write gate still active'; exit 1; fi
sudo cmp "$NEW/deploy/apache/achuppori-maintenance.conf" "$GATE"
sudo unlink "$GATE"
```

## 7. Pair the physical printer and accept the release

In **Admin → Settings → Pricing**, save the college's black-and-white rate, colour rate and base fee. The public endpoint `/achuppori/api/print-servers/pricing` returns all three. On an Android phone, tap **Add document** on the website and the installed APK. Confirm both show **Scan & print** and **Upload & print**. Try a one-page scan and a file from the picker. On the website and the new APK, start a fresh order and compare its total with Razorpay Test Mode. For ₹1 per page in both modes, enter `1` in both rate fields and `0` in the base fee. Existing orders keep their original amount.

Open `https://nec.edu.in/achuppori/api/auth/admin/login` in the staff browser. In **Printers → Agents → Add Agent**, register the real station with its department and record its new one-time credentials privately. On the Pi, use the `print-agent/` directory from this verified release. Set `ENVIRONMENT=production`, `MOCK_CUPS=false`, `AGENT_ID` and `AGENT_TOKEN` from Admin, `BACKEND_URL=https://nec.edu.in/achuppori/api`, `KIOSK_WEB_URL=https://nec.edu.in/achuppori/` and `PORT=5001` in its private `.env`.

For an installed Pi, run these commands **on the Pi from the newly extracted print-agent directory**, separate from the installed directory. The existing service's working directory contains the `.env` to edit.

```bash
PI_INSTALL=$(systemctl show print-agent.service -p WorkingDirectory --value)
test -n "$PI_INSTALL" && sudo test -f "$PI_INSTALL/.env"
sudoedit "$PI_INSTALL/.env"
sudo chmod 0600 "$PI_INSTALL/.env"
sudo bash scripts/update.sh --maintenance
systemctl is-active cups print-agent
curl -fsS http://127.0.0.1:5001/health
lpstat -p -d
```

For a new Pi, place the provided directory at `~/print-agent`, run `cd ~/print-agent`, `cp -n .env.example .env` and `chmod 600 .env`, edit the same values, then run `sudo bash scripts/deploy.sh "$(id -un)"`. Confirm a fresh heartbeat in Admin, discover the real CUPS queue and register it under the correct department. Print a one-page test checkout using **Razorpay Test Mode**. Verify actual SMTP delivery, the test capture/webhook, the release code, paper output and the completed order before announcing availability.

## If a check fails

| Observation | Operator action |
| --- | --- |
| Preflight fails | Check the field names it reports, legacy key ownership, the existing dedicated MySQL account, `/data/storage` and the Linux PDF sandbox. Keep the old services running until preflight passes. |
| `/health/live` passes but `/health` returns 503 | Run `new ps`, `new logs --tail=60 worker` and `new exec -T worker python -m app.services.worker_health`. Readiness requires a successful worker pass. |
| Apache origin fails with a healthy loopback API | Inspect `sudo apache2ctl -S`, `new logs --tail=60 api` and `sudo journalctl -u apache2 -n 40`. Check the existing `/achuppori/api/` and `/achuppori/health` proxies to `127.0.0.1:8010`. |
| Origin passes and public verification fails | Keep the release staged/selected and correct the Cloudflare rule, purge or TLS/origin connectivity as indicated by the public response. See [Cloudflare cache instructions](CLOUDFLARE_CACHE_RULE.md). |

**Before the first schema migration**, the database is still compatible with the old image. If abandoning the window, restore `$REC/backend.env.before` to `$ENV_FILE` with root ownership and mode `0600`, run `old up -d --no-build --pull never --wait`, verify loopback health, then disable the write gate and reload Apache after `configtest`. After confirming writes are open, remove the disabled gate file installed during this window. If the cache include itself caused a configuration failure, restore `$REC/cache.conf.before` when present and its prior enabled state recorded by `$REC/cache.was-enabled`. The original vhost and old web release are still available.

**After the first schema migration or cleanup**, keep writes paused and stop the candidate with `new stop worker api` while investigating. Prefer correcting the cause and resuming at the failed step. To roll back, have the DBA restore the **before-schema** snapshot identified by `$REC/before-schema.path` to a clean recovery database and separate storage, validate it with the preserved legacy keys, and reconcile any activity accepted since that snapshot. Only after selecting that compatible database/storage and the saved private environment, point the frontend symlink back to `$OLD_WEB` atomically, start `old`, and verify the old origin and public marker before reopening. Switching the symlink alone cannot undo database changes.
