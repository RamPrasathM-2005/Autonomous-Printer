#!/usr/bin/env bash
# Update the installed agent code only; keep station credentials, journal and CUPS.
set -euo pipefail
[[ $EUID == 0 && "${1:-}" == --maintenance ]] || { echo 'Run sudo bash print-agent/scripts/update.sh --maintenance after draining/disabling this station.'; exit 1; }
exec 9>/run/lock/achuppori-agent-update.lock
flock -n 9 || { echo 'An agent update is already running.'; exit 1; }
apt-get update
apt-get install -y --no-install-recommends bubblewrap libseccomp2
SOURCE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="$(systemctl show print-agent.service --property=WorkingDirectory --value)"
OWNER="$(systemctl show print-agent.service --property=User --value)"
[[ "$TARGET" =~ ^/(home|opt)/[a-zA-Z0-9_./-]+$ && "$TARGET" != *'/../'* && -d "$TARGET" && -n "$OWNER" && "$OWNER" != root ]] || { echo 'Nonstandard service installation: run deployment_doctor.py pi before updating.'; exit 1; }
TARGET="$(realpath -e "$TARGET")"
[[ "$SOURCE" != "$TARGET" && -f "$TARGET/.env" && -d "$TARGET/app" && -e "$TARGET/venv/bin/python" ]] || { echo 'Extract the new release separately; do not overwrite the installed agent.'; exit 1; }
START="$(systemctl show print-agent.service --property=ExecStart --value)"
[[ "$START" == *"path=$TARGET/venv/bin/python ;"* && "$START" == *'app/main.py'* ]] || { echo 'Custom ExecStart: review the unit before updating.'; exit 1; }
JOBS="$(lpstat -o)"
[[ -z "$JOBS" ]] || { echo 'Finish queued CUPS jobs before updating.'; exit 1; }
STAMP="$(date +%Y%m%d-%H%M%S)"
STAGE="$TARGET/.updates/$STAMP"
[[ ! -e "$STAGE" ]] || { echo 'Update directory already exists.'; exit 1; }
install -d -m 700 -o "$OWNER" -g "$(id -gn "$OWNER")" "$TARGET/.updates" "$STAGE"
cp -a "$SOURCE/app" "$STAGE/app-new"
cp "$SOURCE/requirements.txt" "$STAGE/requirements-new.txt"
chown -R "$OWNER:$(id -gn "$OWNER")" "$STAGE"
sudo -u "$OWNER" python3 -m venv "$STAGE/venv-new"
sudo -u "$OWNER" "$STAGE/venv-new/bin/python" -m pip install -r "$STAGE/requirements-new.txt"
sudo -u "$OWNER" "$STAGE/venv-new/bin/python" -m compileall -q "$STAGE/app-new"
sudo -u "$OWNER" "$STAGE/venv-new/bin/python" -m pip check
# All dependency work is complete before stopping the working daemon.
systemctl stop print-agent.service
rollback() {
    trap - ERR
    systemctl stop print-agent.service || true
    if [[ -d "$STAGE/app-old" ]]; then
        [[ ! -e "$TARGET/app" ]] || mv "$TARGET/app" "$STAGE/app-failed"
        mv "$STAGE/app-old" "$TARGET/app"
    fi
    if [[ -e "$STAGE/venv-old" || -L "$STAGE/venv-old" ]]; then
        [[ ! -L "$TARGET/venv" ]] || unlink "$TARGET/venv"
        mv "$STAGE/venv-old" "$TARGET/venv"
    fi
    systemctl start print-agent.service
    echo "Agent update failed; previous code restored. Review $STAGE privately. Keep station disabled until heartbeat/printing checks pass."
    exit 1
}
trap rollback ERR
mv "$TARGET/app" "$STAGE/app-old"
mv "$TARGET/venv" "$STAGE/venv-old"
mv "$STAGE/app-new" "$TARGET/app"
ln -s "$STAGE/venv-new" "$TARGET/venv"
systemctl start print-agent.service
for attempt in {1..30}; do
    if curl -fsS --max-time 2 http://127.0.0.1:5001/health | "$TARGET/venv/bin/python" -c 'import json,sys; assert json.load(sys.stdin).get("status") == "healthy"' 2>/dev/null; then
        trap - ERR
        echo "Agent updated. Credentials, journal, queues and kiosk launcher preserved. Rollback code: $STAGE"
        echo 'Check admin heartbeat and a physical test print before re-enabling student use.'
        exit 0
    fi
    sleep 1
done
rollback
