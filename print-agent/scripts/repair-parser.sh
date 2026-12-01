#!/usr/bin/env bash
# Repair the known missing-Landlock compatibility issue without altering station credentials or queues.
set -euo pipefail
[[ $EUID == 0 ]] || { echo 'Run this script with sudo.'; exit 1; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALLED="$(systemctl show print-agent.service -p WorkingDirectory --value)"
[[ "$ROOT" == "$INSTALLED" && "$ROOT" =~ ^/[a-zA-Z0-9_./-]+$ && -x "$ROOT/venv/bin/python" ]] || {
    echo 'Run from the existing installed print-agent checkout.'; exit 1;
}
[[ -z "$(lpstat -W not-completed -o)" ]] || { echo 'Queued CUPS jobs exist. Drain them before repair.'; exit 1; }
apt-get update
apt-get install -y --no-install-recommends bubblewrap libseccomp2
install -d -m 755 /etc/systemd/system/print-agent.service.d
printf '[Service]\nExecStartPre=\nExecStartPre=%s/venv/bin/python -m app.services.parser_selftest\n' "$ROOT" > /etc/systemd/system/print-agent.service.d/20-parser-preflight.conf
systemctl daemon-reload
systemctl restart print-agent.service || {
    journalctl -u print-agent.service -n 35 --no-pager
    echo 'Sandbox self-test or startup failed. No document protection was bypassed.'
    exit 1
}
for attempt in {1..20}; do
    if curl -fsS --max-time 2 http://127.0.0.1:5001/health; then
        echo
        echo 'Agent repaired and healthy. No printer queues, credentials or payment records were changed.'
        exit 0
    fi
    sleep 1
done
journalctl -u print-agent.service -n 35 --no-pager
exit 1
