"""Exercise the post-activation health check without touching a release or public URL."""
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import zipfile

import pytest

from scripts import package_update_bundle


def test_offline_nec_manual_preserves_payments_and_checks_test_mode():
    guide = (Path(__file__).parents[2] / 'docs/MANUAL_PRODUCTION_DEPLOYMENT_release-20261214-r1.md').read_text(encoding='utf-8')
    blocks = re.findall(r'```bash\n(.*?)\n```', guide, re.S)
    commands = '\n'.join(blocks)
    assert commands.startswith('set -euo pipefail\numask 077')
    assert not re.search(r'(?m)^\s*(?:sudo )?git\s|clear_production_data|create-super-admin|--payment-mode live', commands)
    assert commands.count('--payment-mode test') == 3
    assert 'RAZORPAY_LEGACY_MODE=live' in commands
    steps = ['sha256sum -c "$BUNDLE.sha256"', 'docker load', 'deployment_check.py',
             'old stop worker api', 'backup_production.py', 'restore_production.py',
             'app.db.migrate --schema-only', 'app.db.migrate\n', 'counts.before")',
             'new up -d', '== "test"', 'sudo mv -Tf', '--route origin', '--route public',
             'a2disconf achuppori-cutover-write-gate']
    positions = [commands.index(step) for step in steps]
    assert positions == sorted(positions)
    bash = shutil.which('bash') if os.name != 'nt' else str(Path(os.environ['ProgramFiles']) / 'Git/bin/bash.exe')
    if bash and Path(bash).is_file():
        for block in blocks:
            subprocess.run([bash, '-n'], input=block.encode(), check=True)



def test_web_manual_follows_the_december_handoff():
    root = Path(__file__).parents[2]
    guide = (root / 'docs/MANUAL_PRODUCTION_DEPLOYMENT.md').read_text(encoding='utf-8')
    blocks = re.findall(r'```bash\n(.*?)\n```', guide, re.S)
    commands = '\n'.join(blocks)
    assert commands.startswith('set -euo pipefail\numask 077')
    # Website only: no Git, data changes, image load, write gate, migration or live mode.
    assert not re.search(r'(?m)^\s*(?:sudo )?git\s|clear_production_data|create-super-admin|--payment-mode live|'
                         r'docker load|app\.db\.migrate|backup_production|a2enconf|a2disconf|sudoedit', commands)
    steps = ['sha256sum -c "$BUNDLE.sha256"', 'sha256sum -c SHA256SUMS', 'achuppori-backend:$PREV',
             '"$BASE False"', '["paymentMode"] == "test"', 'sudo unzip -q "$HANDOFF/achuppori-web-$R.zip" -d "$STAGE"',
             'sha256sum --quiet -c SHA256SUMS', 'release_web.py" publish "$DIGEST"',
             'test "$(readlink -e "$WEB/current")" = "$NEW_WEB"', 'for route in origin curl']
    positions = [commands.index(step) for step in steps]
    assert positions == sorted(positions)
    # Every installer command and verifier flag in the manual exists.
    from scripts import release_web, verify_served_release
    source = Path(release_web.__file__).read_text(encoding='utf-8')
    for command in re.findall(r'release_web\.py"? (\w[\w-]*)', guide):
        assert f"'{command}'" in source, command
    verifier = Path(verify_served_release.__file__).read_text(encoding='utf-8')
    for flag in set(re.findall(r'--(web|release|route|payment-mode)\b', guide)):
        assert f"'--{flag}'" in verifier
    bash = shutil.which('bash') if os.name != 'nt' else str(Path(os.environ['ProgramFiles']) / 'Git/bin/bash.exe')
    if bash and Path(bash).is_file():
        for block in blocks:
            subprocess.run([bash, '-n'], input=block.encode(), check=True)

def test_public_failure_after_switch_explicitly_reports_activation(tmp_path):
    bash = (shutil.which('bash') if os.name != 'nt' else
            str(Path(os.environ['ProgramFiles']) / 'Git/bin/bash.exe'))
    if not bash or not Path(bash).is_file():
        pytest.skip("Bash required for Linux deployment script")
    script = (Path(__file__).parents[2] / 'deploy/docker/upgrade.sh').read_text()
    tail = script[script.index('echo "ACTIVATED:'):]
    assert script.index('mv -Tf "$WEB_BASE/current.next" "$WEB_BASE/current"') < script.index(tail)
    command = "set -euo pipefail\nRELEASE=new OLD=old\ncurl() { return 22; }\npython3() { return 1; }\n" + tail
    result = subprocess.run([bash, '-c', command], capture_output=True, text=True, cwd=tmp_path)
    assert result.returncode == 2
    assert 'new are now selected' in result.stdout
    assert 'ACTIVATED BUT PUBLIC VERIFICATION FAILED' in result.stderr


def test_handoff_includes_manual_updater_and_verification(tmp_path, monkeypatch):
    root = Path(__file__).parents[2]
    artifacts = tmp_path / 'release-artifacts'
    artifacts.mkdir()
    docs = tmp_path / 'docs'
    docs.mkdir()
    for name in ('UPGRADE_EXISTING_SERVER.md','MANUAL_PRODUCTION_DEPLOYMENT.md','SECURITY_OPERATIONS.md','CLOUDFLARE_CACHE_RULE.md'):
        shutil.copyfile(root / 'docs' / name, docs / name)
    for name in ('achuppori-sample.zip','achuppori-backend-sample-linux-amd64.tar','test.apk','verified.txt'):
        (artifacts / name).write_bytes(b'fixture')
    monkeypatch.setattr(package_update_bundle, 'ROOT', tmp_path)
    monkeypatch.setattr(sys, 'argv', ['package', '--release','sample','--apk',str(artifacts/'test.apk'),
                                     '--verification',str(artifacts/'verified.txt')])
    package_update_bundle.main()
    with zipfile.ZipFile(artifacts/'achuppori-update-bundle-sample.zip') as archive:
        assert archive.read('MANUAL_DEPLOYMENT.md') == (docs/'MANUAL_PRODUCTION_DEPLOYMENT.md').read_bytes()
        assert archive.read('RELEASE-VERIFICATION.txt') == b'fixture'
