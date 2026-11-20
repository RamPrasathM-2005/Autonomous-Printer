# Achuppori update | 21 November 2026

Use the numbered steps in order. Steps 1 and 5 run on your Windows laptop, steps 2–4 on the college Ubuntu web server, and steps 6–7 on the printer terminal. Keep each SSH session open while using its variables. Stop at a failed command and read its output.

## 1. Laptop | transfer the server release

**Purpose.** The server ZIP contains the compiled website, both signed phone downloads, backend source, the Linux/amd64 Docker image, Compose and update tools. The Pi receives its own smaller ZIP in step 5.

Open PowerShell. Have IT give you the SSH login for the Ubuntu web server and confirm its host-key fingerprint on first connection. Use the college LAN or VPN. If the server uses AnyDesk, copy the same two server files to the operator's home directory and open an Ubuntu terminal there.

~~~powershell
cd D:\COLLEGE_OWN\Autonomous-Printer\release-artifacts\release-20261121-r1
$serverLogin = Read-Host 'Ubuntu server user@host'
scp server-update.zip server-update.zip.sha256 "${serverLogin}:~/"
ssh $serverLogin
~~~

## 2. Ubuntu server | identify the running installation

**Purpose.** Identify the release that must be saved for rollback. The earlier deployment used release-001. Read the running container's label because the server may already have received another update.

~~~bash
set -euo pipefail
cd "$HOME"
test "$(uname -m)" = x86_64
df -h "$HOME" /opt /var
sudo docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}'
api=$(sudo docker ps -q --filter label=com.docker.compose.project=achuppori --filter label=com.docker.compose.service=api)
test "$(printf '%s\n' "$api" | grep -c .)" = 1
cfg=$(sudo docker inspect -f '{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$api")
[[ "$cfg" =~ ^/opt/achuppori/releases/[^/]+/deploy/docker/compose\.yaml$ ]]
old=${cfg%/deploy/docker/compose.yaml}
webbase=/var/www/html/nec.edu.in/achuppori
test -L "$webbase/current"
oldweb=$(readlink -e "$webbase/current")
test -f "$old/release.env"
sudo test -f /etc/achuppori/backend.env
printf 'Running backend %s\nRunning website %s\n' "$old" "$oldweb"
curl -fsS http://127.0.0.1:8010/health
curl -fsS https://nec.edu.in/achuppori/health
sudo apache2ctl configtest
~~~

Expect healthy JSON at both addresses and Apache Syntax OK. Confirm free space for the package, image, website and a complete database/document backup. If the labels, paths, architecture or web link differ, record the output and have IT identify the active installation before cutover.

## 3. Ubuntu server | verify and stage the replacement

**Purpose.** Detect a damaged transfer, load the prebuilt image and test the candidate before touching the running services. Compare the outer SHA-256 with the laptop copy over a trusted channel. These checksums verify integrity. The Android APKs also have their own release signatures.

~~~bash
cd "$HOME"
sha256sum -c server-update.zip.sha256
new=/opt/achuppori/releases/release-20261121-r1
sudo mkdir "$new"
sudo unzip -q "$HOME/server-update.zip" -d "$new"
cd "$new"
sha256sum --quiet -c SHA256SUMS
sudo docker load -i backend-amd64.tar
sudo python3 scripts/verify_docker_release.py --image achuppori-backend:release-20261121-r1
sudo bash deploy/docker/achuppori config --quiet
sudo bash deploy/docker/achuppori run --rm --no-deps api python deployment_check.py
command -v rsync
command -v mysqldump
sudo /opt/achuppori/tools-venv/bin/python -c 'import dotenv'
sudo bash deploy/docker/achuppori backup --dry-run
~~~

Expect PASS from the isolated smoke test and successful preflight. If unzip, rsync or backup tools are missing, install the missing tools with IT before continuing. The original procedure uses apt packages unzip, rsync, python3-venv and a matching MySQL client. If the tools venv is absent, run `sudo python3 -m venv /opt/achuppori/tools-venv` then `sudo /opt/achuppori/tools-venv/bin/pip install 'python-dotenv>=1.0,<2'`. Repeat the failed check. A pre-existing new release directory requires inspection before retrying extraction.

## 4. Ubuntu server | activate and verify

**Purpose.** Switch the Docker API, worker and Apache-served web files together while retaining the database, documents and credentials. Arrange a short maintenance window, pause new orders and wait for physical printing to finish. Keep the old image and directories on the server. The first-install SQL, Docker installer and prepare-server script are unnecessary here.

~~~bash
cd "$new"
sudo bash deploy/docker/upgrade.sh "$old"
sudo bash deploy/docker/achuppori ps
sudo bash deploy/docker/achuppori logs --tail=40 api worker
readlink -f "$webbase/current"
curl -fsS https://nec.edu.in/achuppori/health
curl -fsS https://nec.edu.in/achuppori/env.json
for apk in achuppori.apk achuppori-arm32.apk; do
  curl -fsS "https://nec.edu.in/achuppori/downloads/$apk" | cmp - "web/downloads/$apk"
done
~~~

The upgrade script stops the old services, backs up production data, starts the new services on port 8010 and switches the website link. Record its printed backup path. Expect healthy JSON, the college URL in env.json, the new web release path and successful APK comparisons. Hard refresh the site and sign in to the web admin. For verified Android links, IT can merge the included deploy/android/assetlinks.json entry with the existing associations at the HTTPS domain root. See ANDROID_SECURITY_RELEASE.md inside the ZIP.

## 5. Laptop | send the print-agent update over SSH

**Purpose.** Transfer only the code needed by the printer terminal. The project records 172.17.1.183 as the last Pi address and 172.17.3.8 as the printer address. Confirm both locally. SSH goes to the Pi. CUPS on the Pi contacts the printer.

~~~powershell
cd D:\COLLEGE_OWN\Autonomous-Printer\release-artifacts\release-20261121-r1
$piLogin = Read-Host 'Pi station user@IP (previously achuppori@172.17.1.183)'
scp print-agent-update.zip print-agent-update.zip.sha256 "${piLogin}:~/"
ssh $piLogin
~~~

## 6. Pi terminal | check identity, preserve state and update code

**Purpose.** Keep the registered agent, private token, print journal and installed queue. Run as the existing station service user. Confirm SSH host identity on first connection. The installer requires access to the configured apt and Python package repositories.

~~~bash
set -euo pipefail
cd "$HOME"
sha256sum -c print-agent-update.zip.sha256
stage=$(mktemp -d "$HOME/agent-update.XXXXXX")
unzip -q print-agent-update.zip -d "$stage"
(cd "$stage" && sha256sum --quiet -c SHA256SUMS)
station=$(systemctl show print-agent -p User --value)
agent=$(systemctl show print-agent -p WorkingDirectory --value)
test "$station" = "$(id -un)"
test -f "$agent/.env"
printf 'Station user %s, installation %s\n' "$station" "$agent"
ip -brief address
lpstat -v
lpstat -o
grep -E '^(AGENT_ID|BACKEND_URL|KIOSK_WEB_URL|MOCK_CUPS|CUPS_SERVER|PRINTER_NAME)=' "$agent/.env"
~~~

Confirm no active jobs in CUPS or the web admin. Confirm enough backup space with `df -h "$HOME"`. Then run:

~~~bash
cd "$agent"
umask 077
backup=$(mktemp -d "$HOME/agent-backup.XXXXXX")
printf 'Pi rollback directory %s\n' "$backup"
sudo systemctl stop print-agent
sudo tar -czf "$backup/agent.tar.gz" -C "$agent" .
sudo cp -p /etc/systemd/system/print-agent.service "$backup/"
sudo tar -tzf "$backup/agent.tar.gz" >/dev/null
sudo cp -a "$stage/app" "$stage/deploy" "$stage/scripts" "$stage/requirements.txt" "$agent/"
~~~

If the backup fails before copying, start the existing service again. Keep the backup private. Use `sudoedit "$agent/.env"` only if a value actually differs. Preserve other existing settings.

| Setting | Value or check |
| --- | --- |
| AGENT_ID and AGENT_TOKEN | Keep the existing matched pair. The previous CSE registration was AGENT-CSE-47F265. Confirm it in web admin. |
| BACKEND_URL | https://nec.edu.in/achuppori/api |
| KIOSK_WEB_URL | https://nec.edu.in/achuppori/ |
| MOCK_CUPS and CUPS_SERVER | false and localhost |
| HOST and PORT | 127.0.0.1 and 5001 |
| PRINTER_NAME | Existing exact CUPS queue if configured. Can stay empty when the assigned job supplies its queue. |

~~~bash
cd "$agent"
sudo bash scripts/deploy.sh "$station"
sudo systemctl is-active print-agent
curl -fsS http://127.0.0.1:5001/health
lpstat -p -d
lpstat -v
~~~

## 7. Admin website and Pi | confirm the names, IP and physical output

**Purpose.** Prove a student order reaches the intended physical printer.

1. Open https://nec.edu.in/achuppori/#/admin/login and open Printers → Print Agents. Select the existing station by ID, edit its friendly name if needed (for example CSE Print Station) and confirm its department, Pi IP and a fresh heartbeat.
2. On the Pi, read the queue name and device URI from `lpstat -v`. The recorded URI is `ipp://172.17.3.8/ipp/print`. If the printer address changed, confirm its reserved IP and supported IPP URI with IT. For a confirmed driverless IPP printer, update or create the queue with `sudo lpadmin -p QUEUE_NAME -E -v ipp://CONFIRMED_PRINTER_IP/ipp/print -m everywhere`, substituting the real queue and address. Recheck `lpstat -v`. Preserve an existing printer-specific driver if required.
3. In web admin, use **Find Printers** on that station. Verify or edit the existing printer mapping. Use the exact CUPS queue, the physical printer IP and a student-facing display name such as CSE Main Printer. Check the assigned agent and department. A routine software update does not require registering a second agent.
4. Upload one page as a student and make one approved test order. After successful payment, reopen order history, confirm the same paid order and release code, then release it once at the kiosk. Confirm one physical page and a completed order before reopening normal use. If payment status is unclear, reconcile the existing order before retrying.
5. If local health succeeds but the station is offline, inspect `sudo journalctl -u print-agent --since '5 minutes ago' --no-pager`. A 401 requires checking the existing ID/token pair with IT. If the printer alone is offline, recheck its IP, queue and department mapping.

## If activation fails

Keep maintenance in effect. Inspect the API/worker logs and the printed backup directory. A failed backup triggers an attempted restart of the previous backend. If the new backend started migrations or accepted orders, have the DBA confirm schema compatibility and reconcile newer payments before rolling back. Once the DBA confirms application rollback is safe, use the saved old backend and web paths from step 2:

~~~bash
cd "$new"
sudo bash deploy/docker/achuppori stop
sudo bash "$old/deploy/docker/achuppori" up -d --no-build --wait
test -d "$oldweb"
sudo ln -s "$oldweb" "$webbase/current.rollback"
sudo mv -Tf "$webbase/current.rollback" "$webbase/current"
curl -fsS https://nec.edu.in/achuppori/health
~~~

For a Pi-only failure, keep printing paused. Stop the service, retain the failed installation and restore the pre-update copy at the original path. If any job ran after the backup, reconcile the journal with the backend before restoring it to avoid duplicate printing.

~~~bash
cd "$HOME"
sudo systemctl stop print-agent
failed="$agent.failed-$(date +%Y%m%d-%H%M%S)"
sudo mv -T "$agent" "$failed"
sudo mkdir "$agent"
sudo tar -xzf "$backup/agent.tar.gz" -C "$agent"
sudo cp -p "$backup/print-agent.service" /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl start print-agent
curl -fsS http://127.0.0.1:5001/health
~~~
