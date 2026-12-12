# NEC server-room deployment for `release-20261204-r1`

This release goes live with **real Razorpay payments**. It wipes all pre-launch test data (orders, payments, print jobs, printers, agents, student accounts, uploads). Then it adds one SUPER_ADMIN, with no Cloudflare dashboard access needed.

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
| Previous release | `release-20261124-r2` |

**For new bundles only:** The original December 4 ZIP predates the sensitive-file rule. Use a newly packaged release for the Apache steps below. Do not repeat the pre-launch data reset on a live installation.

## How the Cloudflare cache problem is handled

Cloudflare kept serving files from earlier deployments. This release fixes that in the URLs and headers, so nobody needs to purge Cloudflare.

- All Flutter code, fonts, icons, the scanner and the PDF worker live in `flutter-assets-<content hash>/`. Every build gets a new folder name, so Cloudflare treats it as a new file. These files are cached for a year, which is safe because the name changes whenever the content does.
- Fixed-name files (`index.html`, `deployment.json`, `env.json`, APKs, API) are sent with `Cache-Control`, `CDN-Cache-Control` and `Cloudflare-CDN-Cache-Control: no-store`.
- If Cloudflare still hands out an old `index.html`, the app checks `deployment.json` and reloads once as `/achuppori/?v=<new folder>`. The query string makes it a new cache key, so it reaches the server.
- Old asset folders are replaced by a small redirect script. A page from the previous release lands on the new build instead of running old code against the new API.
- The website's APK link carries `?v=<release>`, so phones download the new APK.

## 0. On the packaging laptop (Windows PowerShell)

Run from the repository root. Docker Desktop must be running with Linux containers. This release ships Android **1.0.9 (15010)**, built and signed with the 1.0.5+ release key as described in [ANDROID_SECURITY_RELEASE.md](ANDROID_SECURITY_RELEASE.md). Phones on 1.0.5 to 1.0.8 update in place.

```powershell
$r = 'release-20261204-r1'
$out = 'release-artifacts'
$apk = "$out/2026-12-04/achuppori-1.0.9+15010.apk"          # artifacts are grouped by build date
$apk86 = "$out/2026-12-04/achuppori-1.0.9+15010-x86_64.apk"
docker buildx build --platform linux/amd64 --load -t "achuppori-backend:$r" backend
if ($LASTEXITCODE -ne 0) { throw 'Backend image build failed' }
python scripts/package_deployment.py --existing-nec --release $r --apk $apk --apk-x86-64 $apk86
if ($LASTEXITCODE -ne 0) { throw 'Release packaging failed' }
docker save -o "$out/achuppori-backend-$r-linux-amd64.tar" "achuppori-backend:$r"
if ($LASTEXITCODE -ne 0) { throw 'Backend image export failed' }
Push-Location backend; ..\.venv\Scripts\python.exe -m pytest -q 2>&1 | Out-File -Encoding utf8 "..\$out\RELEASE-VERIFICATION-$r.txt"; Pop-Location
.venv\Scripts\python.exe -m pytest -q scripts/tests 2>&1 | Out-File -Append -Encoding utf8 "$out\RELEASE-VERIFICATION-$r.txt"
Get-Content "$out\RELEASE-VERIFICATION-$r.txt" | Select-String 'passed|failed'
python scripts/package_update_bundle.py --release $r --verification "$out/RELEASE-VERIFICATION-$r.txt"
if ($LASTEXITCODE -ne 0) { throw 'Handoff packaging failed' }
Get-Content "$out/achuppori-update-bundle-$r.zip.sha256"
```

Stop if any test failed. Copy `achuppori-update-bundle-release-20261204-r1.zip` and its `.zip.sha256` to `~/Downloads` on the server. Keep the printed SHA-256 to compare on site.

Before the window, get these ready:

- Razorpay **Live Mode** (activated account): Key ID `rzp_live_…` and its Key Secret. Create a webhook to `https://nec.edu.in/achuppori/api/payments/webhook` with events `payment.captured` and `order.paid`, and note its secret. Live keys and the live webhook secret differ from Test Mode.
- The email and display name for the new SUPER_ADMIN, and a password of 12 or more characters.
- Someone at the physical printer and its Raspberry Pi.

## 1. Verify the handoff and the running release

Open one Bash shell on the server and run every block below in it, in order. If a command fails, the shell stops. Find the cause before resuming. If the shell closes, paste block 1's variable lines again before continuing.

```bash
set -euo pipefail
umask 077
R=release-20261204-r1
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
sudo apache2ctl configtest
curl -fsS --max-time 15 http://127.0.0.1:8010/health
origin -fsS "$SITE/release-info.json" | python3 -c 'import json,sys; assert json.load(sys.stdin)["release"] == sys.argv[1]' "$PREV"
old ps
df -h "$APP" "$STORE" /var/backups/achuppori
```

Compare the first `sha256sum -c` result with the SHA-256 printed on the laptop. The `AH00558` warning next to `Syntax OK` is harmless.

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

Create the keys only if this server never had them:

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

Keep a separate, encrypted offline copy of both key files. In the editor, keep `DATABASE_URL`, `JWT_SECRET_KEY`, the SMTP settings and `ADMIN_EMAIL`. Then set or add these lines. Type secrets only in the editor, never in chat or on a command line.

```text
ENVIRONMENT=production
ROOT_PATH=/achuppori
STORAGE_ROOT=/data/storage
ALLOWED_ORIGINS='["https://nec.edu.in"]'
EMAIL_PROVIDER=smtp
STAFF_ACCESS_REQUIRED=false
RAZORPAY_KEY_ID=rzp_live_xxxxxxxxxxxx
RAZORPAY_KEY_SECRET=<live key secret>
RAZORPAY_WEBHOOK_SECRET=<live webhook secret>
DEFAULT_PRINT_SERVER_ID=
INTERNAL_AGENT_TOKEN=
```

`STAFF_ACCESS_REQUIRED=false` lets admins sign in with email and password on `/achuppori/#/admin`. Without it, the new backend also demands a Cloudflare Access staff token, which needs the college Cloudflare team. Once the college creates that Access application, fill in `STAFF_ACCESS_TEAM` and `STAFF_ACCESS_AUDIENCE`, set it to `true`, and restart.

Run the preflight against the real settings. It checks the live key format, MySQL, the keyring, storage and the PDF sandbox. It also confirms the old and new images see the same database.

```bash
sudo chmod 0600 "$ENV_FILE"
new config --quiet
new run --rm --no-deps -T --pull never api python deployment_check.py --payment-mode live
dbid='from app.config.database import engine; from sqlalchemy import text; c=engine.connect(); print(c.scalar(text("SELECT CONCAT(@@hostname, CHAR(47), @@port, CHAR(47), DATABASE())"))); c.close()'
OLD_DB=$(old exec -T api python -c "$dbid")
NEW_DB=$(new run --rm --no-deps -T --pull never api python -c "$dbid")
test -n "$OLD_DB" && test "$OLD_DB" = "$NEW_DB" || { echo 'Database identity mismatch'; exit 1; }
DB_NAME=$(old exec -T api python -c 'from app.config.database import engine; from sqlalchemy import text; c=engine.connect(); print(c.scalar(text("SELECT DATABASE()"))); c.close()')
echo "Database: $DB_NAME"
```

The preflight prints a warning about password-only admin sign-in. That warning is expected while `STAFF_ACCESS_REQUIRED=false`.

Check MySQL access for the later SQL steps, and list the admin accounts that will be kept:

```bash
MYSQL=(sudo mysql "$DB_NAME")
"${MYSQL[@]}" -e "SELECT id, email, role, is_active FROM users WHERE role IN ('ADMIN','SUPER_ADMIN')"
```

If `sudo mysql` is refused, use the app account instead: `MYSQL=(mysql -h 127.0.0.1 -u achuppori_app -p "$DB_NAME")`. It asks for the password stored in `DATABASE_URL` in `$ENV_FILE`. Make sure at least one listed account is an admin you can sign in with.

## 4. Pause writes, stop the backend, back up

Finish any print in progress. Confirm with the team that **every** order and payment in this database is test data. The next step deletes all of them.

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
SNAP=$(sudo "$PY" "$NEW/scripts/backup_production.py" --env-file "$ENV_FILE" --storage-dir "$STORE" --backup-dir "$REC/before-schema" | python3 -c 'import json,sys; print(json.load(sys.stdin)["backup_path"])')
printf '%s\n' "$SNAP" | sudo tee "$REC/before-schema.path"
sudo "$PY" "$NEW/scripts/restore_production.py" --env-file "$ENV_FILE" --storage-dir "$STORE" --backup-dir "$SNAP" --dry-run
```

Stop the old Raspberry Pi agents now (`sudo systemctl stop print-agent` on each Pi). Their registrations are deleted in step 5.

## 5. Update the database and wipe the test data

First add the new tables and columns. Then preview the wipe. Nothing starts during these commands.

```bash
new run --rm --no-deps -T --pull never api python -m app.db.migrate --schema-only
reset() { sudo "$PY" "$NEW/scripts/clear_production_data.py" --env-file "$ENV_FILE" --storage-dir "$STORE" --scope full-prelaunch-reset --expect-database "$DB_NAME" "$@"; }
reset
```

Read the preview:

- `delete_rows` covers orders, payments, refunds, print jobs, OTPs and release codes, printers, print servers and agents, and discovered printers. It also covers uploads, sessions, rate-limit counters, audit logs and `users (non-admin)`.
- `preserved_rows` shows `users (admin)` (must be 1 or more), departments and platform settings (pricing).
- `storage_files` counts the upload files that will be removed.

Apply it once:

```bash
test -z "$(sudo docker ps -q --filter label=com.docker.compose.project=achuppori)"
reset --apply --services-stopped --confirm RESET-ALL-EXCEPT-ADMINS --backup-dir "$REC/before-reset"
reset
new run --rm --no-deps -T --pull never api python -m app.db.migrate
```

The apply step makes and checks another encrypted backup, then deletes everything in one database transaction. Any error rolls the whole delete back. After the commit, it empties the upload folders. The second preview must show `0` for every `delete_rows` entry and `cutover_completed: true`. Running the reset again is refused, which protects live data later.

The same thing as plain SQL, to double-check by hand:

```bash
"${MYSQL[@]}" -e "
SELECT 'orders' t, COUNT(*) n FROM orders UNION ALL SELECT 'payments', COUNT(*) FROM payments
UNION ALL SELECT 'print_jobs', COUNT(*) FROM print_jobs UNION ALL SELECT 'printers', COUNT(*) FROM printers
UNION ALL SELECT 'print_servers', COUNT(*) FROM print_servers UNION ALL SELECT 'discovered_printers', COUNT(*) FROM discovered_printers
UNION ALL SELECT 'documents', COUNT(*) FROM documents UNION ALL SELECT 'non_admin_users', COUNT(*) FROM users WHERE role NOT IN ('ADMIN','SUPER_ADMIN')
UNION ALL SELECT 'admin_users', COUNT(*) FROM users WHERE role IN ('ADMIN','SUPER_ADMIN')"
```

Every row except `admin_users` must be `0`.

## 6. Add the SUPER_ADMIN account

The release image makes the Argon2 password hash, so the plain password never reaches MySQL, the shell history or the process list. The SQL is `deploy/sql/create-super-admin.sql`.

```bash
read -rp 'Super admin email: ' SA_EMAIL
read -rp 'Super admin display name: ' SA_NAME
read -rsp 'Super admin password (12+ characters): ' SA_PW; echo
SA_EMAIL=${SA_EMAIL,,}
[[ "$SA_EMAIL" =~ ^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$ ]] || { echo 'Invalid email'; exit 1; }
[[ "$SA_NAME" =~ ^[A-Za-z0-9\ .-]{1,80}$ ]] || { echo 'Use letters, digits, spaces, dots or hyphens'; exit 1; }
(( ${#SA_PW} >= 12 )) || { echo 'Password too short'; exit 1; }
SA_HASH=$(printf '%s' "$SA_PW" | new run --rm --no-deps -T --pull never api python -c 'import sys; from app.config.security import hash_password; print(hash_password(sys.stdin.read()))' | tail -n 1)
unset SA_PW
[[ "$SA_HASH" == '$argon2id$'* ]] || { echo 'Hashing failed'; exit 1; }
{ printf "SET @email='%s', @name='%s', @hash='%s';\n" "$SA_EMAIL" "$SA_NAME" "$SA_HASH"; cat "$NEW/deploy/sql/create-super-admin.sql"; } | "${MYSQL[@]}"
unset SA_HASH
```

The last output lists every admin-console account. It must include the new email with role `SUPER_ADMIN` and the kept `ADMIN`. If the email already belonged to the ADMIN, nothing is inserted. In that case, run the commented `UPDATE` from the SQL file to promote that account.

## 7. Start, switch, verify

```bash
new up -d --no-build --pull never --wait --wait-timeout 240 api worker
new ps
curl -fsS --max-time 10 http://127.0.0.1:8010/health
curl -fsS --max-time 10 http://127.0.0.1:8010/api/payments/capabilities | python3 -c 'import json,sys; assert json.load(sys.stdin)["paymentMode"] == "live"'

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
python3.12 "$NEW/scripts/verify_served_release.py" --web "$NEW_WEB" --release "$R" --route origin --payment-mode live
```

The first header check must show `no-store` on all three headers. The second shows `public, max-age=31536000, immutable`. If it shows `no-store`, the vhost's own `/achuppori/` block overrides it. That is still correct, just slower to load.

Next, the public check through Cloudflare. No purge is needed.

```bash
python3.12 "$NEW/scripts/verify_served_release.py" --web "$NEW_WEB" --release "$R" --route public --payment-mode live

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

## 8. Set up production from zero

1. Open `https://nec.edu.in/achuppori/#/admin` and sign in as the new SUPER_ADMIN. Also check the kept ADMIN signs in.
2. **Admin → Settings → Pricing**: save the black-and-white rate, the colour rate and the base fee. `https://nec.edu.in/achuppori/api/print-servers/pricing` returns all three.
3. **Printers → Agents → Add Agent**: register the station with its department. Save the one-time `AGENT_ID` and `AGENT_TOKEN` privately.
4. On the Pi, use `print-agent/` from this release (`$NEW/print-agent`). In its `.env`, set `ENVIRONMENT=production`, `MOCK_CUPS=false`, `AGENT_ID`, `AGENT_TOKEN`, `BACKEND_URL=https://nec.edu.in/achuppori/api`, `KIOSK_WEB_URL=https://nec.edu.in/achuppori/` and `PORT=5001`.

   For an existing Pi, run these from the newly copied `print-agent` folder:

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

   For a new Pi, put the folder at `~/print-agent` and run `cd ~/print-agent`, `cp -n .env.example .env` and `chmod 600 .env`. Edit the values above, then run `sudo bash scripts/deploy.sh "$(id -un)"`.
5. In Admin, confirm a fresh heartbeat, discover the real CUPS queue and register it under the correct department.
6. Do a **real ₹1–₹2 payment** with a one-page print from the website and from the APK. Check that Razorpay Live shows the capture and that the webhook delivered with a 2xx response. Check that the release code email arrives and that paper comes out. If you want the money back, refund it from the Razorpay dashboard.
7. On a phone, tap the Android download on the website. The installed app must show the new version.

## If a check fails

| Observation | What to do |
| --- | --- |
| Preflight fails | Read the setting name it prints. `rzp_live_` is required for `--payment-mode live`. Keep the old services running until it passes. |
| `/health/live` passes but `/health` is 503 | `new ps`, `new logs --tail=60 worker`, `new exec -T worker python -m app.services.worker_health`. Readiness needs one successful worker pass. |
| Admin sign-in says staff sign-in is unavailable | `STAFF_ACCESS_REQUIRED=false` is missing from `$ENV_FILE`. Add it, then run `new up -d --no-build --pull never --wait api worker`. |
| Origin check fails with a healthy loopback API | `sudo apache2ctl -S`, `new logs --tail=60 api`, `sudo journalctl -u apache2 -n 40`. The vhost proxies `/achuppori/api/` and `/achuppori/health` to `127.0.0.1:8010`. |
| `configtest` fails after installing either Apache file | Keep writes paused. Disable the affected config with `sudo a2disconf achuppori-deny-sensitive` or `sudo a2disconf achuppori-cache-only`. Restore its saved `$REC/deny.conf.before` or `$REC/cache.conf.before` if present and re-enable it if its corresponding `.was-enabled` marker exists. Fix the error, repeat the install and run `configtest` before reloading. |
| Public check reports `HIT` on a fixed-name file | The college zone has a rule that overrides origin headers for that path. Users still get the new app through `?v=`. Ask the Cloudflare administrator to apply [the bypass rule](CLOUDFLARE_CACHE_RULE.md) when they can. |
| Webhook shows failures in Razorpay | The URL must be exactly `https://nec.edu.in/achuppori/api/payments/webhook` in **Live** mode, and `RAZORPAY_WEBHOOK_SECRET` must be the live webhook's secret. Restart the services after fixing `$ENV_FILE`. |

**Before step 5 (no schema change yet).** Restore `$REC/backend.env.before` to `$ENV_FILE` (root, 0600). Run `old up -d --no-build --pull never --wait` and check loopback health. Then disable the write gate, reload Apache and remove the gate file. The website symlink still points at the old release.

**After step 5 started.** Keep writes paused and stop the candidate with `new stop worker api`. Prefer fixing the cause and resuming at the failed step. To go back to the old release: restore the **before-schema** snapshot named in `$REC/before-schema.path` with `sudo "$PY" "$NEW/scripts/restore_production.py" --env-file "$REC/backend.env.before" --storage-dir "$STORE" --backup-dir "$(sudo cat "$REC/before-schema.path")" --confirm`, after a `--dry-run` with the same arguments. Then restore `$REC/backend.env.before` to `$ENV_FILE`, point `$WEB/current` back to `$OLD_WEB` atomically, run `old up -d --no-build --pull never --wait`, and verify before reopening writes. Switching the symlink alone cannot undo database changes.
