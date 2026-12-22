# NEC server-room deployment for `release-20261214-r1`

Upgrade the existing installation from `release-20261204-r1`. **Razorpay runs in Test Mode. Email, accounts, database and physical printing remain in production.** Test payments can release real paper without collecting money. Restrict this window to authorized testers and keep staff at the printers. Do not open general paid service with these settings.

The laptop prepares the ZIP. The server needs no Git, source checkout, Flutter, image pull or online package installation. Preserve every account, order, payment, station, setting, upload and key. Use the existing Apache routes.

| Item | Value on `web-ProLiant-DL380-Gen9` |
| --- | --- |
| Public URL | `https://nec.edu.in/achuppori/` (Cloudflare, then Apache vhost `/etc/apache2/sites-enabled/nec.edu.in.conf`) |
| Frontend | `/var/www/html/nec.edu.in/achuppori/current` → `releases/<release>` (Apache `Alias /achuppori/`) |
| Backend | Docker Compose project `achuppori`, containers `achuppori-api-1` and `achuppori-worker-1`, `127.0.0.1:8010` |
| Backend release files | `/opt/achuppori/releases/<release>/` (compose file in `deploy/docker/compose.yaml`) |
| Private settings | `/etc/achuppori/backend.env` (root, 0600), keys in `/etc/achuppori/keys/` |
| Uploads | `/var/lib/achuppori/storage` (owner 10001), mounted at `/data/storage` |
| Database | Host MySQL `127.0.0.1:3306`, database `achuppori`, user `achuppori_app` (read the real name in step 3) |
| Backups | `/var/backups/achuppori/` |
| Previous release | `release-20261204-r1` |

## How the Cloudflare cache problem is handled

Cloudflare kept serving files from earlier deployments. This release fixes that in the URLs and headers, so nobody needs to purge Cloudflare.

- All Flutter code, fonts, icons, the scanner and the PDF worker live in `flutter-assets-<content hash>/`. Every build gets a new folder name, so Cloudflare treats it as a new file. These files are cached for a year, which is safe because the name changes whenever the content does.
- Fixed-name files (`index.html`, `deployment.json`, `env.json`, APKs, API) are sent with `Cache-Control`, `CDN-Cache-Control` and `Cloudflare-CDN-Cache-Control: no-store`.
- If Cloudflare still hands out an old `index.html`, the app checks `deployment.json` and reloads once as `/achuppori/?v=<new folder>`. The query string makes it a new cache key, so it reaches the server.
- Old asset folders are replaced by a small redirect script. A page from the previous release lands on the new build instead of running old code against the new API.
- The website's APK link carries `?v=<release>`, so phones download the new APK.

## 0. On the packaging laptop (Windows PowerShell)

Run from the repository root. Docker Desktop must be running with Linux containers. The supplied ZIP is ready. Skip to step 1 on the server. For a new build follow [the signing guide](ANDROID_SECURITY_RELEASE.md) first. This release ships Android **1.0.10 (15011)**, built and signed with the 1.0.5+ release key as described in [ANDROID_SECURITY_RELEASE.md](ANDROID_SECURITY_RELEASE.md). Phones on 1.0.5 to 1.0.9 update in place.

```powershell
$r = 'release-20261214-r1'
$out = 'release-artifacts'
$apk = "$out/2026-12-14/achuppori-1.0.10+15011.apk"          # artifacts are grouped by build date
$apk86 = "$out/2026-12-14/achuppori-1.0.10+15011-x86_64.apk"
docker buildx build --platform linux/amd64 --load -t "achuppori-backend:$r" backend
if ($LASTEXITCODE -ne 0) { throw 'Backend image build failed' }
.\.venv\Scripts\python.exe scripts/package_deployment.py --existing-nec --release $r --apk $apk --apk-x86-64 $apk86
if ($LASTEXITCODE -ne 0) { throw 'Release packaging failed' }
docker save -o "$out/achuppori-backend-$r-linux-amd64.tar" "achuppori-backend:$r"
if ($LASTEXITCODE -ne 0) { throw 'Backend image export failed' }
Push-Location backend; ..\.venv\Scripts\python.exe -m pytest -q 2>&1 | Out-File -Encoding utf8 "..\$out\RELEASE-VERIFICATION-$r.txt"; $backendResult=$LASTEXITCODE; Pop-Location
if ($backendResult -ne 0) { throw 'Backend tests failed' }
.venv\Scripts\python.exe -m pytest -q scripts/tests 2>&1 | Out-File -Append -Encoding utf8 "$out\RELEASE-VERIFICATION-$r.txt"
if ($LASTEXITCODE -ne 0) { throw 'Script tests failed' }
Get-Content "$out\RELEASE-VERIFICATION-$r.txt" | Select-String 'passed|failed'
.\.venv\Scripts\python.exe scripts/package_update_bundle.py --release $r --verification "$out/RELEASE-VERIFICATION-$r.txt"
if ($LASTEXITCODE -ne 0) { throw 'Handoff packaging failed' }
Get-Content "$out/achuppori-update-bundle-$r.zip.sha256"
```

Stop if any test failed. Copy `achuppori-update-bundle-release-20261214-r1.zip` and its `.zip.sha256` to `~/Downloads` on the server. Keep the printed SHA-256 to compare on site.

Before the window, prepare the Razorpay **Test Mode** key pair and a separate test webhook secret. The URL is `https://nec.edu.in/achuppori/api/payments/webhook`. Enable `payment.captured`, `order.paid`, `refund.created` and `refund.processed`. Retain the live credentials privately for rollback. Finish all live checkouts and refunds first. Have someone at the printer.

## 1. Verify the handoff and the running release

Start here on the server. Use this guide for the December 4 installation only. Compare the bundle digest with the independently supplied SHA-256 before extracting the ZIP.

Open one Bash shell on the server and run every block below in it, in order. If a command fails, the shell stops. Find the cause before resuming. If the shell closes, paste block 1's variable lines again before continuing.

```bash
set -euo pipefail
umask 077
R=release-20261214-r1
PREV=release-20261204-r1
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
sha256sum "$BUNDLE"
sha256sum -c "$BUNDLE.sha256"
```

After comparing the digest, continue in the same shell.

```bash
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
sudo apache2ctl configtest
curl -fsS --max-time 15 http://127.0.0.1:8010/health
origin -fsS "$SITE/release-info.json" | python3 -c 'import json,sys; assert json.load(sys.stdin)["release"] == sys.argv[1]' "$PREV"
old ps
df -h "$APP" "$STORE" /var/backups/achuppori
```

The `AH00558` warning next to `Syntax OK` is harmless.

## 2. Stage the new release while the old one keeps serving

The server needs `unzip`, `curl`, `python3.12` with `venv`, `mysql` and `mysqldump`. It does not need Flutter or internet access to a registry.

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
sudo cp -a "$NEW/web/." "$NEW_WEB/"

# Replace every older asset folder with the redirect stub (not the old app).
for d in "$OLD_WEB"/flutter-assets-*; do
  test -d "$d" || continue
  name=$(basename "$d")
  [[ "$name" =~ ^flutter-assets-[0-9a-f]{20}$ ]] || { echo 'Unexpected old asset directory'; exit 1; }
  test -e "$NEW_WEB/$name" && continue
  sudo install -d -m 0755 "$NEW_WEB/$name"
  sudo install -m 0644 "$NEW/deploy/web/retired-bootstrap.js" "$NEW_WEB/$name/flutter_bootstrap.js"
done
ls -1d "$NEW_WEB"/flutter-assets-*
python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["asset_directory"])' "$NEW_WEB/deployment.json"
```

The `ls` lists the new asset folder, plus one stub folder for each older build (for example `flutter-assets-0ad91de6cd7b47321dae`). The last line prints the new folder's name.

## 3. Settings, keys and preflight (old release still online)

Verify the existing keys. Do not generate replacements. Check that the old service is still using the expected live mode.

```bash
sudo test -s "$KEYS/otp-keys.json"
sudo test -s "$KEYS/backup.key"
test "$(sudo stat -c '%u:%a' "$KEYS/otp-keys.json")" = '10001:600'
test "$(sudo stat -c '%u:%a' "$KEYS/backup.key")" = '0:600'
curl -fsS --max-time 10 http://127.0.0.1:8010/api/payments/capabilities | python3 -c 'import json,sys; assert json.load(sys.stdin)["paymentMode"] == "live"'
sudoedit "$ENV_FILE"
```

In the editor replace the three Razorpay credentials with the actual **test** values. Add the legacy mode line once. It identifies earlier payments in this database and does not select the active key. Keep all other settings, including SMTP, production environment, database, staff access and storage. Never paste secrets into shell commands. Do not recreate the old containers with the edited file.

```text
RAZORPAY_KEY_ID=<test key ID beginning with rzp_test_>
RAZORPAY_KEY_SECRET=<test key secret>
RAZORPAY_WEBHOOK_SECRET=<test webhook secret>
RAZORPAY_LEGACY_MODE=live
```

Run the preflight while the old containers are serving. It checks configuration, MySQL, keys, storage and the PDF sandbox. An actual test checkout is still needed to verify the gateway credentials.

```bash
sudo chmod 0600 "$ENV_FILE"
sudo grep -Fxq 'RAZORPAY_LEGACY_MODE=live' "$ENV_FILE"
new config --quiet
new run --rm --no-deps -T --pull never api python deployment_check.py --payment-mode test
dbid='from app.config.database import engine; from sqlalchemy import text; c=engine.connect(); print(c.scalar(text("SELECT CONCAT(@@hostname, CHAR(47), @@port, CHAR(47), DATABASE())"))); c.close()'
OLD_DB=$(old exec -T api python -c "$dbid")
NEW_DB=$(new run --rm --no-deps -T --pull never api python -c "$dbid")
test -n "$OLD_DB" && test "$OLD_DB" = "$NEW_DB" || { echo 'Database identity mismatch'; exit 1; }
DB_NAME=$(old exec -T api python -c 'from app.config.database import engine; from sqlalchemy import text; c=engine.connect(); print(c.scalar(text("SELECT DATABASE()"))); c.close()')
echo "Database: $DB_NAME"
```

The preflight prints a warning about password-only admin sign-in. That warning is expected while `STAFF_ACCESS_REQUIRED=false`.

Check MySQL access. If the site normally uses password authentication instead of sudo mysql, use the fallback below before running the query.

```bash
MYSQL=(sudo mysql "$DB_NAME")
"${MYSQL[@]}" -e "SELECT role, is_active, COUNT(*) FROM users WHERE role IN ('ADMIN','SUPER_ADMIN') GROUP BY role, is_active"
```

If `sudo mysql` is refused, use the app account instead: `MYSQL=(mysql -h 127.0.0.1 -u achuppori_app -p "$DB_NAME")`. It asks for the password stored in `DATABASE_URL` in `$ENV_FILE`. Confirm that an active admin can sign in.

## 4. Pause writes, stop the backend, back up

The database holds real payments. The encrypted backup is mandatory. Do not switch modes with any active live orders, submitted jobs or unresolved refunds. Review abandoned checkouts and check the live dashboard for late captures. Have staff suspend new checkouts during these checks. Leave the existing Pi service and queue configuration alone.

```bash
pending_sql="SELECT (SELECT COUNT(*) FROM orders WHERE status IN ('PAID','JOB_QUEUED','WAITING_FOR_OTP','RELEASED','PRINTING')) + (SELECT COUNT(*) FROM print_jobs WHERE status IN ('QUEUED','RELEASED','PRINTING')) + (SELECT COUNT(*) FROM refunds WHERE status IN ('PENDING','PROCESSING','FAILED'))"
"${MYSQL[@]}" -e "SELECT status, COUNT(*) FROM orders GROUP BY status; SELECT status, COUNT(*) FROM print_jobs GROUP BY status; SELECT status, COUNT(*) FROM refunds GROUP BY status; SELECT COUNT(*) AS unconfirmed FROM payments WHERE status='PENDING'"
test "$("${MYSQL[@]}" -Nse "$pending_sql")" = 0
```

If the count check fails, finish or investigate those records in live mode first. Do not delete them. When ready, pause writes and take the snapshot.

```bash
GATE=/etc/apache2/conf-available/achuppori-cutover-write-gate.conf
sudo test ! -e "$GATE"
sudo test ! -e /etc/apache2/conf-enabled/achuppori-cutover-write-gate.conf
sudo install -m 0644 "$NEW/deploy/apache/achuppori-maintenance.conf" "$GATE"
sudo a2enmod headers
sudo a2enconf achuppori-cutover-write-gate
sudo apache2ctl configtest
sudo systemctl reload apache2
test "$(origin -sS -D "$HANDOFF/gate.headers" -o /dev/null -w '%{http_code}' -X POST "$SITE/api/_deployment_gate")" = 403
grep -i '^X-Achuppori-Maintenance: 1' "$HANDOFF/gate.headers"
old stop worker api
test -z "$(sudo docker ps -q --filter label=com.docker.compose.project=achuppori)"
test "$("${MYSQL[@]}" -Nse "$pending_sql")" = 0
counts_sql="SELECT (SELECT COUNT(*) FROM users WHERE role IN ('ADMIN','SUPER_ADMIN')), (SELECT COUNT(*) FROM users), (SELECT COUNT(*) FROM orders), (SELECT COUNT(*) FROM payments), (SELECT COUNT(*) FROM printers), (SELECT COUNT(*) FROM print_servers)"
BEFORE=$("${MYSQL[@]}" -Nse "$counts_sql")
test -n "$BEFORE"
printf '%s\n' "$BEFORE" | sudo tee "$REC/counts.before"
SNAP=$(sudo "$PY" "$NEW/scripts/backup_production.py" --env-file "$ENV_FILE" --storage-dir "$STORE" --backup-dir "$REC/before-schema" | python3 -c 'import json,sys; print(json.load(sys.stdin)["backup_path"])')
printf '%s\n' "$SNAP" | sudo tee "$REC/before-schema.path"
sudo "$PY" "$NEW/scripts/restore_production.py" --env-file "$ENV_FILE" --storage-dir "$STORE" --backup-dir "$SNAP" --dry-run
```

## 5. Upgrade the schema and existing records

Keep the write gate in place. Run both migrations. They add the new schema and migrate existing ownership, security and retention records.

```bash
new run --rm --no-deps -T --pull never api python -m app.db.migrate --schema-only
new run --rm --no-deps -T --pull never api python -m app.db.migrate
```

## 6. Verify the migrated database

```bash
test "$("${MYSQL[@]}" -Nse "SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=DATABASE() AND table_name='print_jobs' AND column_name IN ('claim_token','status_events','pages_printed')")" = 3
test "$("${MYSQL[@]}" -Nse "SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=DATABASE() AND table_name='payments' AND column_name IN ('captured_at','review_code','gateway_mode')")" = 3
test "$("${MYSQL[@]}" -Nse "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=DATABASE() AND table_name IN ('settlement_syncs','settlements','settlement_items','reconciliation_reviews')")" = 4
AFTER=$("${MYSQL[@]}" -Nse "$counts_sql")
test "$AFTER" = "$(sudo cat "$REC/counts.before")"
printf 'Preserved counts (admins, users, orders, payments, printers, agents): %s\n' "$AFTER"
```

## 7. Start, switch, verify

```bash
new up -d --no-build --pull never --wait --wait-timeout 240 api worker
new ps
curl -fsS --max-time 10 http://127.0.0.1:8010/health
curl -fsS --max-time 10 http://127.0.0.1:8010/api/payments/capabilities | python3 -c 'import json,sys; assert json.load(sys.stdin)["paymentMode"] == "test"'

# Switch the website atomically.
test "$(readlink -e "$WEB/current")" = "$OLD_WEB"
sudo ln -s "$NEW_WEB" "$WEB/.current-$R"
sudo mv -Tf "$WEB/.current-$R" "$WEB/current"
test "$(readlink -e "$WEB/current")" = "$NEW_WEB"

# Install the new cache headers only after the switch. The old build's files must
# never receive the one-year header, or Cloudflare would keep them.
CACHE=/etc/apache2/conf-available/achuppori-cache-only.conf
if sudo test -e "$CACHE"; then sudo cp -a "$CACHE" "$REC/cache.conf.before"; fi
if sudo test -e /etc/apache2/conf-enabled/achuppori-cache-only.conf; then sudo touch "$REC/cache.was-enabled"; fi
sudo install -m 0644 "$NEW/deploy/apache/achuppori-cache-only.conf" "$CACHE"
sudo a2enconf achuppori-cache-only

# Block hidden paths and sensitive files before reloading Apache.
DENY=/etc/apache2/conf-available/achuppori-deny-sensitive.conf
if sudo test -e "$DENY"; then sudo cp -a "$DENY" "$REC/deny.conf.before"; fi
if sudo test -e /etc/apache2/conf-enabled/achuppori-deny-sensitive.conf; then sudo touch "$REC/deny.was-enabled"; fi
sudo install -m 0644 "$NEW/deploy/apache/achuppori-deny-sensitive.conf" "$DENY"
sudo a2enconf achuppori-deny-sensitive
sudo apache2ctl configtest
sudo systemctl reload apache2

ASSETS=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["asset_directory"])' "$NEW_WEB/deployment.json")
origin -sSI "$SITE/" | grep -iE '^(cache-control|cdn-cache-control|cloudflare-cdn-cache-control):'
origin -sSI "$SITE/$ASSETS/main.dart.js" | grep -i '^cache-control:'
python3.12 "$NEW/scripts/verify_served_release.py" --web "$NEW_WEB" --release "$R" --route origin --payment-mode test
```

The first header check must show `no-store` on all three headers. The second shows `public, max-age=31536000, immutable`. If it shows `no-store`, the vhost's own `/achuppori/` block overrides it. That is still correct, just slower to load.

Next, the public check through Cloudflare. No purge is needed.

```bash
python3.12 "$NEW/scripts/verify_served_release.py" --web "$NEW_WEB" --release "$R" --route public --payment-mode test

# Require an explicit denial at both Apache and Cloudflare. Never print the body.
for route in origin curl; do
  for path in .env .git/HEAD .last_build_id "$ASSETS/.last_build_id" assets/test.sql test.db test.pem test.key test.py; do
    code=$("$route" -sS --max-time 25 -o /dev/null -w '%{http_code}' "$SITE/$path")
    printf '%s %s %s\n' "$route" "$path" "$code"
    if [ "$code" != 403 ]; then echo "Keep writes paused. Check Apache and edge caching."; exit 1; fi
  done
done
```

A `WARNING: Cloudflare still holds an old /achuppori/ page` line is acceptable. Browsers that get the old page move to the new build by themselves. Any `Verification failed` line is not acceptable: keep the write gate on and use the table at the end.

Reopen writes:

```bash
sudo a2disconf achuppori-cutover-write-gate
sudo apache2ctl configtest
sudo systemctl reload apache2
test "$(origin -sS -D "$HANDOFF/open.headers" -o /dev/null -w '%{http_code}' -X POST "$SITE/api/_deployment_gate")" = 404
if grep -qi '^X-Achuppori-Maintenance:' "$HANDOFF/open.headers"; then echo 'Write gate still active'; exit 1; fi
sudo cmp "$NEW/deploy/apache/achuppori-maintenance.conf" "$GATE"
sudo unlink "$GATE"
```

## 8. After the update

1. Sign in at `https://nec.edu.in/achuppori/#/admin` with an existing account. Check pricing, agents, departments, printer queues and heartbeats. Keep existing Pi registrations. Do not run a fresh installation.
2. Install the student APK from the website over 1.0.9. Verify 1.0.10, student sign-in, upload, scan and checkout. Admin pages are web-only.
3. Make a one-page **test** purchase on the web and another in the APK. Confirm both captures and webhook delivery in the Razorpay **test** dashboard. Verify email, release at the intended station, one physical copy each and rejection of the used codes.
4. Refund another unprinted test order from the test dashboard. Confirm cancellation and rejection of its code. Open Admin > Reconciliation and sync. Do not use test data to certify bank deposits.
5. Keep this deployment limited to testing. Before returning to live mode, finish all test jobs and refunds and use a separate planned cutover. Keep historical payment mode settings. Do not restore a pre-test database snapshot over new activity.

## If a check fails

Keep the same shell and resume at the failed check when possible. If it closed, restore the variable and helper definitions from step 1 and return to the existing extracted handoff. Do not recreate release directories or overwrite the snapshot. If the edit in step 3 must be abandoned, restore the saved environment before restarting the previous containers. Rollback below applies only while writes have stayed paused. Once new orders exist, reconcile them first.


| Observation | What to do |
| --- | --- |
| Preflight fails | Read the setting name it prints. `rzp_test_` is required for `--payment-mode test`. Keep the old services running until it passes. |
| `/health/live` passes but `/health` is 503 | `new ps`, `new logs --tail=60 worker`, `new exec -T worker python -m app.services.worker_health`. Readiness needs one successful worker pass. |
| Admin sign-in says staff sign-in is unavailable | `STAFF_ACCESS_REQUIRED=false` is missing from `$ENV_FILE`. Add it, then run `new up -d --no-build --pull never --wait api worker`. |
| Origin check fails with a healthy loopback API | `sudo apache2ctl -S`, `new logs --tail=60 api`, `sudo journalctl -u apache2 -n 40`. The vhost proxies `/achuppori/api/` and `/achuppori/health` to `127.0.0.1:8010`. |
| `configtest` fails after installing either Apache file | Keep writes paused. Disable the affected config with `sudo a2disconf achuppori-deny-sensitive` or `sudo a2disconf achuppori-cache-only`. Restore its saved `$REC/deny.conf.before` or `$REC/cache.conf.before` if present and re-enable it if its corresponding `.was-enabled` marker exists. Fix the error, repeat the install and run `configtest` before reloading. |
| Public check reports `HIT` on a fixed-name file | The college zone has a rule that overrides origin headers for that path. Users still get the new app through `?v=`. Ask the Cloudflare administrator to apply [the bypass rule](CLOUDFLARE_CACHE_RULE.md) when they can. |
| Webhook shows failures in Razorpay | The URL must be exactly `https://nec.edu.in/achuppori/api/payments/webhook` in **Test** mode, and `RAZORPAY_WEBHOOK_SECRET` must be the test webhook's secret. Restart the services after fixing `$ENV_FILE`. |

**Before step 5 (no schema change yet).** Restore `$REC/backend.env.before` to `$ENV_FILE` (root, 0600). Run `old up -d --no-build --pull never --wait` and check loopback health. Then disable the write gate, reload Apache and remove the gate file. The website symlink still points at the old release.

**After step 5 started.** Keep writes paused and stop the candidate with `new stop worker api`. Prefer fixing the cause and resuming at the failed step. To go back to the old release: restore the **before-schema** snapshot named in `$REC/before-schema.path` with `sudo "$PY" "$NEW/scripts/restore_production.py" --env-file "$REC/backend.env.before" --storage-dir "$STORE" --backup-dir "$(sudo cat "$REC/before-schema.path")" --confirm`, after a `--dry-run` with the same arguments. Then restore `$REC/backend.env.before` to `$ENV_FILE`, point `$WEB/current` back to `$OLD_WEB` atomically, run `old up -d --no-build --pull never --wait`, and verify before reopening writes. Switching the symlink alone cannot undo database changes.
