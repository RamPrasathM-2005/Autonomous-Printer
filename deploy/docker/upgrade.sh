#!/usr/bin/env bash
# Activate an already uploaded/built release. Apache routing is unchanged.
set -euo pipefail
[[ $EUID == 0 ]] || { echo 'Run with sudo bash deploy/docker/upgrade.sh /opt/achuppori/releases/PREVIOUS'; exit 1; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OLD="$(realpath -e "${1:?Supply the existing release directory}")"
[[ "$ROOT" == /opt/achuppori/releases/* && "$OLD" == /opt/achuppori/releases/* && "$ROOT" != "$OLD" ]] || { echo 'Use separate new/previous directories under /opt/achuppori/releases/.'; exit 1; }
[[ -f "$OLD/deploy/docker/achuppori" && -f "$ROOT/release.env" ]] || { echo 'Missing release files.'; exit 1; }
exec 9>/run/lock/achuppori-upgrade.lock
flock -n 9 || { echo 'Another upgrade is running.'; exit 1; }
cd "$ROOT"
python3 -c 'import json,re; r=json.load(open("release.json")); assert re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,63}",r["release"]); assert r["public_url"]=="https://nec.edu.in/achuppori"'
RELEASE="$(python3 -c 'import json; print(json.load(open("release.json"))["release"])')"
WEB_BASE=/var/www/html/nec.edu.in/achuppori
WEB="$WEB_BASE/releases/$RELEASE"
[[ -L "$WEB_BASE/current" && ! -e "$WEB" && ! -e "$WEB_BASE/current.next" ]] || { echo 'Review existing frontend link/release directory before upgrading.'; exit 1; }
[[ -x /opt/achuppori/tools-venv/bin/python ]] || { echo 'Install backup tools using the update guide first.'; exit 1; }
command -v mysqldump >/dev/null || { echo 'Install the matching MySQL client first.'; exit 1; }
# Preserve the existing signed APK when this source-only release supplies none.
install -d -m 755 "$ROOT/web/downloads"
if [[ ! -f "$ROOT/web/downloads/achuppori.apk" && -f "$WEB_BASE/current/downloads/achuppori.apk" ]]; then
    cp -- "$WEB_BASE/current/downloads/achuppori.apk" "$ROOT/web/downloads/achuppori.apk"
    chmod 644 "$ROOT/web/downloads/achuppori.apk"
fi
bash deploy/docker/achuppori config --quiet
bash deploy/docker/achuppori run --rm --no-deps api python deployment_check.py
bash deploy/docker/achuppori run --rm --no-deps api python -c 'from app.config.database import SessionLocal; from app.db.models.print_job import PrintJob,PrintJobStatus; db=SessionLocal(); count=db.query(PrintJob).filter(PrintJob.status.in_([PrintJobStatus.RELEASED,PrintJobStatus.PRINTING])).count(); db.close(); assert count == 0, "Finish released/printing jobs before upgrading"'
curl -fsS --max-time 10 http://127.0.0.1:8010/health >/dev/null
install -d -m 700 /var/backups/achuppori
BACKUP="/var/backups/achuppori/upgrade-$(date +%Y%m%d-%H%M%S)"
install -d -m 700 "$BACKUP"
# Keep encryption keys in the separate operator recovery store, not beside data backups.
/opt/achuppori/tools-venv/bin/python -c 'from pathlib import Path; import sys; from scripts.backup_crypto import encrypt; encrypt(Path("/etc/achuppori/backend.env"), Path(sys.argv[1]))' "$BACKUP/backend.env.aes"
cp "$OLD/release.env" "$BACKUP/previous-release.env"
readlink -f "$WEB_BASE/current" > "$BACKUP/previous-web.txt"
printf '%s\n' "$OLD" > "$BACKUP/previous-release.txt"
echo 'Stop new orders and finish all physical print jobs before running this script.'
# The caller schedules maintenance and drains active jobs before this point.
bash "$OLD/deploy/docker/achuppori" stop
if ! bash deploy/docker/achuppori backup > "$BACKUP/backup-result.json"; then
    echo 'Backup failed; restarting the previous release.'
    bash "$OLD/deploy/docker/achuppori" up -d --no-build --wait
    exit 1
fi
echo "Backup saved: $BACKUP"
if ! bash deploy/docker/achuppori up -d --no-build --wait --wait-timeout 180; then
    echo 'New backend failed. Frontend link is unchanged. Inspect logs and follow the rollback guide.'
    exit 1
fi
install -d -m 755 "$WEB"
rsync -a "$ROOT/web/" "$WEB/"
chown -R root:root "$WEB"
find "$WEB" -type d -exec chmod 755 {} \;
find "$WEB" -type f -exec chmod 644 {} \;
ln -s "$WEB" "$WEB_BASE/current.next"
mv -Tf "$WEB_BASE/current.next" "$WEB_BASE/current"
echo "ACTIVATED: backend and frontend release $RELEASE are now selected. Previous release: $OLD"
if ! curl -fsS --max-time 15 https://nec.edu.in/achuppori/health | python3 -c 'import json,sys; assert json.load(sys.stdin)["status"] == "healthy"'; then
    echo 'ACTIVATED BUT PUBLIC VERIFICATION FAILED. The new release remains selected; do not rerun this upgrade.' >&2
    echo 'Keep payments paused. Inspect local /health, the current symlink, Apache and Cloudflare access before following the rollback guide.' >&2
    exit 2
fi
echo 'Backend and frontend updated. Complete the admin/payment/agent/physical-print checks in the guide.'
