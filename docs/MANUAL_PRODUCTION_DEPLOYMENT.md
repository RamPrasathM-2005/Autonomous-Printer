# NEC server-room deployment for `web-9d977cc2afe2`

> **Record only.** This ZIP release was installed on 22 December 2026. Use [DEPLOYMENT.md](DEPLOYMENT.md) now.

Update only the website on top of `release-20261214-r1`. **Razorpay stays in Test Mode. Email, accounts, database and physical printing remain in production.** Test payments can release real paper without collecting money. Restrict this window to authorized testers and keep staff at the printers.

The laptop prepares the ZIP. The server needs no Git, source checkout, Flutter, image load or package installation. The API, worker, database, uploads, keys, settings, APKs and Apache configuration stay as they are. No backend, Docker or Apache file changed since the running release (`d66f393`), so this update has no write gate, backup or migration. The installer refuses to run against any other backend.

| Item | Value on `web-ProLiant-DL380-Gen9` |
| --- | --- |
| Public URL | `https://nec.edu.in/achuppori/` (Cloudflare, then Apache vhost `/etc/apache2/sites-enabled/nec.edu.in.conf`) |
| Frontend | `/var/www/html/nec.edu.in/achuppori/current` → `releases/<release>` (Apache `Alias /achuppori/`) |
| Backend | Docker Compose project `achuppori`, containers `achuppori-api-1` and `achuppori-worker-1`, `127.0.0.1:8010` |
| Backend release files | `/opt/achuppori/releases/release-20261214-r1/` (unchanged by this update) |
| Incoming handoffs | `/opt/achuppori/incoming/<release>/` (root only) |
| Private settings | `/etc/achuppori/backend.env` (root, 0600), keys in `/etc/achuppori/keys/` |
| Uploads | `/var/lib/achuppori/storage` (owner 10001), mounted at `/data/storage` |
| Database | Not used by this update |
| Previous website | `release-20261214-r1` |

## How the Cloudflare cache problem is handled

Nobody needs to purge Cloudflare. The December release already ships the cache rules.

- All Flutter code, fonts, icons, the scanner and the PDF worker live in `flutter-assets-<content hash>/`. Every build gets a new folder name, so Cloudflare treats it as a new file.
- Fixed-name files (`index.html`, `deployment.json`, `env.json`, APKs, API) are sent with `no-store`.
- If Cloudflare still hands out an old `index.html`, the app checks `deployment.json` and reloads once as `/achuppori/?v=<new folder>`.
- Old asset folders are replaced by a small redirect script. A page from the previous build lands on the new one.

## 0. On the packaging laptop (Windows PowerShell)

Run from the repository root with a clean `frontend` folder. Flutter 3.47.5 must be on `PATH`. The supplied ZIP is ready. Skip to step 1 on the server.

```powershell
$base = 'd66f393'
$out = 'release-artifacts'
git pull --ff-only origin main
if ($LASTEXITCODE -ne 0) { throw 'Git update failed' }
$r = 'web-' + (git rev-parse HEAD).Substring(0, 12)
if ($LASTEXITCODE -ne 0) { throw 'Cannot read the commit' }
Push-Location frontend; flutter test 2>&1 | Out-File -Encoding utf8 "..\$out\RELEASE-VERIFICATION-$r.txt"; $flutterResult=$LASTEXITCODE; Pop-Location
if ($flutterResult -ne 0) { throw 'Flutter tests failed' }
.venv\Scripts\python.exe -m pytest -q scripts/tests 2>&1 | Out-File -Append -Encoding utf8 "$out\RELEASE-VERIFICATION-$r.txt"
if ($LASTEXITCODE -ne 0) { throw 'Script tests failed' }
Get-Content "$out\RELEASE-VERIFICATION-$r.txt" | Select-String 'passed|failed'
.\.venv\Scripts\python.exe scripts/release_web.py build --base $base
if ($LASTEXITCODE -ne 0) { throw 'Web build failed' }
.\.venv\Scripts\python.exe scripts/release_web.py bundle "$out/$r" --verification "$out/RELEASE-VERIFICATION-$r.txt"
if ($LASTEXITCODE -ne 0) { throw 'Handoff packaging failed' }
Get-Content "$out/*/achuppori-web-bundle-$r.zip.sha256"
```

Stop if any test failed. The build refuses backend, Docker or Apache changes since `$base`. Copy `achuppori-web-bundle-web-9d977cc2afe2.zip` and its `.zip.sha256` to `~/Downloads` on the server. Keep the printed SHA-256 to compare on site.

## 1. Verify the handoff and the running release

Start here on the server. Compare the bundle digest with the independently supplied SHA-256 before extracting the ZIP.

Open one Bash shell on the server and run every block below in it, in order. If a command fails, the shell stops. Find the cause before resuming. If the shell closes, paste block 1's variable lines again, then set `HANDOFF` to the folder from block 2 (`ls -d ~/achuppori-handoff.*`) and `DIGEST` as in step 2.

```bash
set -euo pipefail
umask 077
R=web-9d977cc2afe2
PREV=release-20261214-r1
BASE=d66f393c088beb706fef15394d7eb14d244ab1d4
APP=/opt/achuppori
OLD="$APP/releases/$PREV"
WEB=/var/www/html/nec.edu.in/achuppori
OLD_WEB="$WEB/releases/$PREV"
NEW_WEB="$WEB/releases/$R"
STAGE="$APP/incoming/$R"
ENV_FILE=/etc/achuppori/backend.env
STORE=/var/lib/achuppori/storage
BUNDLE="achuppori-web-bundle-$R.zip"
SITE=https://nec.edu.in/achuppori
old() { sudo docker compose -p achuppori --env-file "$OLD/release.env" -f "$OLD/deploy/docker/compose.yaml" "$@"; }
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
test "$(python3.12 -c 'import json,sys; m = json.load(open(sys.argv[1])); print(m["source_commit"], m["includes_local_changes"])' "$OLD/release.json")" = "$BASE False"
sudo test -f "$ENV_FILE"
test "$(sudo stat -c '%u:%a' "$ENV_FILE")" = '0:600'
sudo test -d "$STORE"
sudo apache2ctl configtest
curl -fsS --max-time 15 http://127.0.0.1:8010/health
curl -fsS --max-time 10 http://127.0.0.1:8010/api/payments/capabilities | python3 -c 'import json,sys; assert json.load(sys.stdin)["paymentMode"] == "test"'
origin -fsS "$SITE/release-info.json" | python3 -c 'import json,sys; assert json.load(sys.stdin)["release"] == sys.argv[1]' "$PREV"
for apk in achuppori.apk achuppori-x86_64.apk; do test -s "$OLD_WEB/downloads/$apk"; done
old ps
df -h "$APP" "$WEB"
```

The `AH00558` warning next to `Syntax OK` is harmless. A failed payment-mode check means the server is not in Razorpay Test Mode. Stop and confirm the payment setting with the owner. Do not change keys during this window.

## 2. Stage the website while the old one keeps serving

```bash
for dir in "$NEW_WEB" "$STAGE"; do sudo test ! -e "$dir"; sudo test ! -L "$dir"; done
sudo test -d "$APP/incoming" || sudo install -d -o root -g root -m 0755 "$APP/incoming"
sudo install -d -o root -g root -m 0700 "$STAGE"
sudo unzip -q "$HANDOFF/achuppori-web-$R.zip" -d "$STAGE"
sudo bash -c 'cd "$1" && sha256sum --quiet -c SHA256SUMS' _ "$STAGE"
sudo find "$STAGE" -mindepth 1 -type d -exec chmod 0755 {} +
sudo find "$STAGE" -type f -exec chmod 0644 {} +
test "$(sudo cat "$STAGE/backend-commit")" = "$BASE"
sudo python3.12 -c 'import json,sys; m = json.load(open(sys.argv[1])); assert m["release"] == sys.argv[2] and m["includes_local_changes"] is False' "$STAGE/web/deployment.json" "$R"
sudo test ! -e "$STAGE/web/downloads"
DIGEST=$(cat "$HANDOFF/achuppori-web-$R.digest")
[[ $DIGEST =~ ^[0-9a-f]{64}$ ]]
echo "Rollback command: sudo python3.12 -I $STAGE/release_web.py rollback"
```

Record the rollback command.

## 3. Switch, verify

The installer checks Test Mode, the backend release and the folder digest again. It copies the site next to the old one, carries over both live APKs and adds redirect stubs for every older asset folder. It then switches `current` atomically and runs `verify_served_release.py` with `--route origin`, then `--route public`. If either check fails, it points `current` back to the old site.

```bash
sudo python3.12 -I "$STAGE/release_web.py" publish "$DIGEST"
test "$(readlink -e "$WEB/current")" = "$NEW_WEB"
ASSETS=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["asset_directory"])' "$NEW_WEB/deployment.json")
origin -sSI "$SITE/" | grep -iE '^(cache-control|cdn-cache-control|cloudflare-cdn-cache-control):'
origin -sSI "$SITE/$ASSETS/main.dart.js" | grep -i '^cache-control:'
```

Expect `origin: web-9d977cc2afe2 verified`, `public: web-9d977cc2afe2 verified` and `Website active: web-9d977cc2afe2`. The first header check must show `no-store` on all three headers. The second shows `public, max-age=31536000, immutable`, or `no-store` if the vhost's own `/achuppori/` block overrides it.

Require an explicit denial at both Apache and Cloudflare. Never print the body.

```bash
for route in origin curl; do
  for path in .env .git/HEAD .last_build_id "$ASSETS/.last_build_id" assets/test.sql test.db test.pem test.key test.py; do
    code=$("$route" -sS --max-time 25 -o /dev/null -w '%{http_code}' "$SITE/$path")
    printf '%s %s %s\n' "$route" "$path" "$code"
    if [ "$code" != 403 ]; then echo "Run the rollback command and check Apache and edge caching."; exit 1; fi
  done
done
```

A `WARNING: Cloudflare still holds an old /achuppori/ page` line is acceptable. Browsers that get the old page move to the new build by themselves. Any `Verification failed` line is not acceptable: use the table at the end.

## 4. After the update

1. From outside campus, open `https://nec.edu.in/achuppori/` in a fresh tab and in an existing session. Check the About page and sign-in.
2. Sign in at `https://nec.edu.in/achuppori/#/admin` with an existing account. Check pricing, agents, printer queues and heartbeats. Keep existing Pi registrations.
3. Download the APK from the website and confirm it is still 1.0.10.
4. Make a one-page **test** purchase on the web. Confirm the capture in the Razorpay **test** dashboard, release at the intended station and one physical copy.
5. Keep this deployment limited to testing. Remove `$HANDOFF` once the update is accepted. Keep `$STAGE`; the rollback command uses it.

## If a check fails

| Observation | What to do |
| --- | --- |
| `sha256sum -c` fails | Copy the bundle again. Compare with the independently supplied SHA-256. Never run an unverified installer. |
| Container image, compose file or `release.json` check fails | The server no longer runs `release-20261214-r1`. Stop. A new web build is needed with that backend's commit as `--base`. |
| Payment-mode check fails | Stop. Confirm the payment setting with the owner. Do not change keys to pass the check. |
| `Unexpected backend version` or `Unexpected current website` | The backend or the active website differs from this manual. Stop and report the printed values of `$OLD/release.json` and `readlink -e "$WEB/current"`. |
| `Transfer checksum mismatch` | Remove `$STAGE` with `sudo rm -rf -- "$STAGE"` and repeat step 2. |
| `Resource temporarily unavailable` | Another update holds the lock. Wait for it to finish. |
| `Verification failed` from the installer | The installer restored the old site. Read the failing route and file. For the origin route, check `sudo apache2ctl -S` and `sudo journalctl -u apache2 -n 40`. Fix the cause, then run the publish command again. |
| Public check reports `HIT` on a fixed-name file | The college zone has a rule that overrides origin headers for that path. Users still get the new app through `?v=`. Ask the Cloudflare administrator to apply [the bypass rule](CLOUDFLARE_CACHE_RULE.md) when they can. |
| A sensitive path does not return 403 | Run the rollback command. Report the path and the route. |

**Rollback after success.** Run the recorded command once: `sudo python3.12 -I "$STAGE/release_web.py" rollback`. It switches `current` back to `$OLD_WEB` and verifies both routes. If the installer cannot run, switch atomically by hand:

```bash
test "$(readlink -e "$WEB/current")" = "$NEW_WEB"
sudo ln -s "$OLD_WEB" "$WEB/.current-rollback"
sudo mv -Tf "$WEB/.current-rollback" "$WEB/current"
test "$(readlink -e "$WEB/current")" = "$OLD_WEB"
python3.12 "$OLD/scripts/verify_served_release.py" --web "$OLD_WEB" --release "$PREV" --route origin --payment-mode test
```

This update never touches the API, worker, database or APKs. Do not restore a database snapshot for a website problem.
