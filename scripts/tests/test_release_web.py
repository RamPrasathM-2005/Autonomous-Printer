"""The server-side web release step: versioned assets, retired-build stubs, APK carry-over."""
import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

from scripts import release_web

ROOT = Path(__file__).resolve().parents[2]
COMMIT = 'a' * 40


def build(web, extra=None):
    files = {
        'index.html': '<base href="/achuppori/"><link rel="icon" href="favicon.png?v=3">'
                      '<link rel="canonical" href="https://example.test/"><script src="flutter_bootstrap.js"></script>',
        'flutter_bootstrap.js': 'bootstrap', 'main.dart.js': 'application', 'favicon.png': 'icon',
        'canvaskit/canvaskit.wasm': 'wasm', '.last_build_id': 'x', **(extra or {}),
    }
    for name, data in files.items():
        path = web / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(data, encoding='utf-8')
    return web


def test_versioned_assets_and_markers(tmp_path):
    web = build(tmp_path / 'web', {'assets/.env': 'SECRET=1'})
    prefix = release_web.assemble(web, '20261214-1200-abcdef0', COMMIT)
    html = (web / 'index.html').read_text()
    assert f'src="{prefix}/flutter_bootstrap.js"' in html and f'href="{prefix}/favicon.png"' in html
    assert 'href="https://example.test/"' in html
    assert (web / prefix / 'canvaskit/canvaskit.wasm').read_text() == 'wasm'
    assert not (web / '.last_build_id').exists() and not list(web.rglob('.env'))
    marker = json.loads((web / 'deployment.json').read_text())
    assert marker == {'release': '20261214-1200-abcdef0', 'source_commit': COMMIT,
                      'includes_local_changes': False, 'asset_directory': prefix}
    assert json.loads((web / 'release-info.json').read_text())['public_url'] == 'https://nec.edu.in/achuppori'
    assert json.loads((web / 'env.json').read_text()) == {'BACKEND_URL': 'https://nec.edu.in/achuppori'}
    assert (web / 'downloads').is_dir()


def test_previous_assets_become_redirect_stubs_and_apks_carry_over(tmp_path):
    previous = tmp_path / 'live'
    for name in ('flutter-assets-0123456789abcdef0123', 'flutter-assets-fedcba9876543210fedc'):
        (previous / name).mkdir(parents=True)
        (previous / name / 'main.dart.js').write_text('old application')
    (previous / 'downloads').mkdir()
    (previous / 'downloads/achuppori.apk').write_bytes(b'PK\x03\x04signed')
    (previous / 'not-assets').mkdir()
    web = build(tmp_path / 'web')
    prefix = release_web.assemble(web, 'r2', COMMIT, previous)
    stub = (ROOT / 'deploy/web/retired-bootstrap.js').read_bytes()
    for name in ('flutter-assets-0123456789abcdef0123', 'flutter-assets-fedcba9876543210fedc'):
        assert (web / name / 'flutter_bootstrap.js').read_bytes() == stub
        assert not (web / name / 'main.dart.js').exists()
    assert not (web / 'not-assets').exists()
    assert (web / 'downloads/achuppori.apk').read_bytes() == b'PK\x03\x04signed'
    assert (web / prefix / 'main.dart.js').read_text() == 'application'


@pytest.mark.parametrize('name', ['assets/backup.sql', 'debug.log', 'tool.py', 'keys/a.pem'])
def test_sensitive_files_are_never_published(tmp_path, name):
    web = build(tmp_path / 'web', {name: 'secret'})
    with pytest.raises(ValueError):
        release_web.assemble(web, 'r1', COMMIT)


def test_rejects_wrong_base_path_and_names(tmp_path):
    web = build(tmp_path / 'web', {'index.html': '<base href="/">'})
    with pytest.raises(ValueError, match='base path'):
        release_web.assemble(web, 'r1', COMMIT)
    with pytest.raises(ValueError):
        release_web.assemble(build(tmp_path / 'w2'), '../evil', COMMIT)


def test_apk_check(tmp_path):
    apk = tmp_path / 'achuppori.apk'
    apk.write_bytes(b'PK\x03\x04' + b'0' * 10)
    assert release_web.check_apk(apk) == apk
    for data in (b'', b'<html>'):
        apk.write_bytes(data)
        with pytest.raises(ValueError):
            release_web.check_apk(apk)


def bash():
    path = shutil.which('bash') if os.name != 'nt' else str(Path(os.environ['ProgramFiles']) / 'Git/bin/bash.exe')
    if not path or not Path(path).is_file():
        pytest.skip('Bash is required for the server commands')
    return path


@pytest.mark.parametrize('script', ['deploy/server/achuppori', 'print-agent/achuppori-agent'])
def test_commands_parse_and_print_help(script):
    result = subprocess.run([bash(), str(ROOT / script), 'help'], capture_output=True, text=True)
    assert result.returncode == 0, result.stderr
    assert 'setup' in result.stdout and 'update' in result.stdout
    assert subprocess.run([bash(), '-n', str(ROOT / script)]).returncode == 0
    unknown = subprocess.run([bash(), str(ROOT / script), 'bogus'], capture_output=True, text=True)
    assert unknown.returncode == 1 and 'unknown command' in unknown.stderr


def test_server_export_excludes_station_and_private_handoffs(tmp_path):
    if not (ROOT / '.git').exists():
        pytest.skip('Export requires a Git checkout')
    # Exercise the actual archive command without running setup or Docker.
    source = (ROOT / 'deploy/server/achuppori').read_text().split('COMMAND=${1:-help}')[0]
    source += '\nSRC="$PWD"\nexport_server HEAD "$1"\n'
    subprocess.run([bash(), '-s', '--', tmp_path.as_posix()], input=source.encode(),
                   cwd=ROOT, check=True)
    assert {p.name for p in tmp_path.iterdir()} == {'backend', 'frontend', 'deploy', 'scripts'}
    for path in ('backend/Dockerfile', 'frontend/pubspec.lock', 'deploy/docker/compose.yaml',
                 'deploy/server/web.Dockerfile', 'deploy/web/retired-bootstrap.js',
                 'scripts/release_web.py', 'scripts/verify_served_release.py'):
        assert (tmp_path / path).is_file()


@pytest.fixture
def installation(tmp_path, monkeypatch):
    site = tmp_path / 'www'
    old = build(site / 'releases' / 'old')
    release_web.assemble(old, 'old', COMMIT)
    for apk in release_web.APKS:
        (old / 'downloads' / apk).write_bytes(b'PK\x03\x04signed')
    if os.name == 'nt':
        # Windows cannot replace an existing directory symlink atomically.
        # Only unlink in this temporary fixture. Linux exercises the real swap.
        switch = release_web.switch

        def windows_switch(link, destination):
            if link.is_symlink():
                link.unlink()
            switch(link, destination)

        monkeypatch.setattr(release_web, 'switch', windows_switch)
    try:
        release_web.switch(site / 'current', old)
    except OSError as exc:
        if getattr(exc, 'winerror', None) == 1314:
            pytest.skip('Windows symlink privilege required')
        raise
    backend = tmp_path / 'backend'
    (backend / 'deploy/web').mkdir(parents=True)
    shutil.copyfile(ROOT / 'deploy/web/retired-bootstrap.js', backend / 'deploy/web/retired-bootstrap.js')
    shutil.copyfile(old / 'release-info.json', backend / 'release.json')
    folder = tmp_path / 'transfer'
    release_web.assemble(build(folder / 'web', {'main.dart.js': 'updated'}), 'web-next', 'b' * 40)
    (folder / 'backend-commit').write_text(COMMIT)
    monkeypatch.setattr(release_web, 'SITE', site)
    monkeypatch.setattr(subprocess, 'check_output', lambda args: b'{"paymentMode":"test"}')
    return backend, folder, site, old


@pytest.mark.parametrize('mode', ['test', 'live'])
def test_web_only_switch_preserves_downloads_and_undoes_failed_verification(installation, monkeypatch, mode):
    backend, folder, site, old = installation
    monkeypatch.setattr(subprocess, 'check_output', lambda args: json.dumps({'paymentMode': mode}))
    routes = []

    def verify(args, check):
        assert args[-2:] == ['--payment-mode', mode]
        routes.append(args[-3])
        if len(routes) == 2:
            raise subprocess.CalledProcessError(1, args)

    monkeypatch.setattr(subprocess, 'run', verify)
    checksum = release_web.digest_tree(folder)
    with pytest.raises(subprocess.CalledProcessError):
        release_web.publish(backend, folder, checksum)
    assert (site / 'current').resolve() == old
    release_web.publish(backend, folder, checksum)
    current = (site / 'current').resolve()
    assert current.name == 'web-next'
    for apk in release_web.APKS:
        assert (current / 'downloads' / apk).read_bytes() == b'PK\x03\x04signed'
    assets = release_web.read_marker(old)['asset_directory']
    assert (current / assets / 'flutter_bootstrap.js').read_bytes() == (ROOT / 'deploy/web/retired-bootstrap.js').read_bytes()
    release_web.publish(backend)
    assert (site / 'current').resolve() == old
    assert routes == ['origin', 'public'] * 3


def test_web_rejects_wrong_base_or_modified_files(installation):
    backend, folder, site, old = installation
    checksum = release_web.digest_tree(folder)
    (folder / 'backend-commit').write_text('f' * 40)
    with pytest.raises(ValueError, match='checksum'):
        release_web.publish(backend, folder, checksum)
    with pytest.raises(ValueError, match='backend version'):
        release_web.publish(backend, folder, release_web.digest_tree(folder))
    assert (site / 'current').resolve() == old


@pytest.mark.parametrize('mode', ['unavailable', ''])
def test_unconfigured_payments_stop_before_switch(installation, monkeypatch, mode):
    backend, folder, site, old = installation
    monkeypatch.setattr(subprocess, 'check_output', lambda args: json.dumps({'paymentMode': mode}))
    with pytest.raises(ValueError, match='not configured'):
        release_web.publish(backend, folder, release_web.digest_tree(folder))
    assert (site / 'current').resolve() == old


@pytest.mark.parametrize('command,server,frontend,expected', [
    ('web', 1, 1, 'not a website-only update'),
    ('update', 0, 0, 'No server or website changes'),
    ('update', 0, 1, 'Website only.'),
    ('web', 0, 1, 'Website only.'),
    ('update', 1, 1, 'Full update including backend'),
])
def test_git_update_selection(tmp_path, command, server, frontend, expected):
    # Run the real decision through the confirmation prompt, without host services.
    source = (ROOT / 'deploy/server/achuppori').read_text().split('COMMAND=${1:-help}')[0]
    source = source.replace('/run/lock/achuppori-update.lock', 'test.lock')
    (tmp_path / 'deployment.json').write_text(json.dumps({'source_commit': COMMIT}))
    (tmp_path / 'release.json').write_text(json.dumps({'source_commit': COMMIT}))
    source += """
need_root() { :; }
flock() { :; }
release_dir() { echo "$PWD"; }
readlink() { echo "$PWD"; }
web_matches_backend() { :; }
json_field() { echo baseline; }
confirm() { exit 0; }
git() {
    case "$3" in
        rev-parse) echo target ;;
        diff) if [[ ${!#} == frontend ]]; then return "$FRONTEND"; else return "$SERVER"; fi ;;
    esac
}
cmd_update
"""
    (tmp_path / 'command.sh').write_text(source, encoding='utf-8', newline='\n')
    result = subprocess.run([bash(), 'command.sh'], cwd=tmp_path, capture_output=True, text=True,
                            env={**os.environ, 'COMMAND': command, 'SERVER': str(server), 'FRONTEND': str(frontend)})
    assert expected in result.stdout + result.stderr
    assert result.returncode == int(command == 'web' and server == 1)


@pytest.mark.parametrize('mode,busy,answer,reached', [
    ('test', 0, 'n', True),
    ('live', 0, 'n', True),
    ('live', 2, 'y', True),
    ('live', 2, 'n', False),
    ('', 0, 'y', False),
])
def test_full_update_runs_in_either_payment_mode(tmp_path, mode, busy, answer, reached):
    # Run the real update up to the write gate. Only host commands are replaced.
    source = (ROOT / 'deploy/server/achuppori').read_text(encoding='utf-8').split('COMMAND=${1:-help}')[0]
    for old, new in (('/run/lock/achuppori-update.lock', 'test.lock'), ('APP=/opt/achuppori', 'APP=$PWD/app'),
                     ('WEB=/var/www/html/nec.edu.in/achuppori', 'WEB=$PWD/www')):
        assert old in source
        source = source.replace(old, new)
    source += """
mkdir -p app/releases www old
for f in release.json deployment.json; do echo '{}' > old/$f; done
need_root() { :; }
flock() { :; }
release_dir() { echo "$PWD/old"; }
readlink() { echo "$PWD/old"; }
web_matches_backend() { :; }
json_field() { echo baseline; }
chown() { :; }
sleep() { :; }
git() { case "$3" in rev-parse) echo 1234567890abcdef ;; diff) return 1 ;; esac; }
docker() { :; }
export_server() { mkdir -p "$2/backend" "$2/frontend"; }
build_site() { mkdir -p "$TMP/web"; echo '{}' > "$TMP/web/release-info.json"; }
host_requirements() { :; }
python3() {
    [[ $2 == venv ]] || return 0
    mkdir -p "$3/bin"; printf '#!/bin/sh\\n' > "$3/bin/pip"; chmod +x "$3/bin/pip"
}
compose() {
    case "$*" in
        *RAZORPAY_KEY_ID*) echo "$MODE" ;;
        *PrintJobStatus*) echo "$BUSY" ;;
        *) echo "compose ${*:2}" ;;
    esac
}
confirm() { [[ $1 == Build* || $ANSWER == y ]]; }
gate() { echo "REACHED GATE $mode"; trap - EXIT; exit 0; }
cmd_update
"""
    (tmp_path / 'command.sh').write_text(source, encoding='utf-8', newline='\n')
    result = subprocess.run([bash(), 'command.sh'], cwd=tmp_path, capture_output=True, text=True,
                            env={**os.environ, 'COMMAND': 'update', 'MODE': mode, 'BUSY': str(busy), 'ANSWER': answer})
    output = result.stdout + result.stderr
    assert (f'REACHED GATE {mode}' in result.stdout) == reached, output
    assert result.returncode == int(not reached), output
    assert 'python deployment_check.py' in output and '--payment-mode test' not in output
    if not reached:
        # Nothing was switched and the unfinished build was removed.
        assert 'The site was not changed' in output
        assert not list((tmp_path / 'app/releases').iterdir())


@pytest.mark.parametrize('args,expected,code', [
    ('', 'exec -T api python -c', 0),
    ('staff@example.com', '--email staff@example.com', 0),
    ('staff@example.com --keep-password', '--email staff@example.com --keep-password', 0),
    ('--email staff@example.com', 'usage:', 1),
    ('staff@example.com --yes', 'usage:', 1),
    ('not-an-email', 'usage:', 1),
])
def test_super_admin_command(tmp_path, args, expected, code):
    source = (ROOT / 'deploy/server/achuppori').read_text(encoding='utf-8').split('COMMAND=${1:-help}')[0]
    source = source.replace('SRC=$APP/source', 'SRC=.')
    source += """
need_root() { :; }
current() { echo release; }
compose() { shift; echo "$@"; }
cmd_super_admin "$@"
"""
    (tmp_path / 'scripts').mkdir()
    (tmp_path / 'scripts/provision_super_admin.py').write_text('print("provision")')
    (tmp_path / 'command.sh').write_text(source, encoding='utf-8', newline='\n')
    result = subprocess.run([bash(), 'command.sh', *args.split()], cwd=tmp_path, capture_output=True, text=True)
    assert expected in result.stdout + result.stderr
    assert result.returncode == code
    assert ('print("provision")' in result.stdout) == (code == 0 and bool(args))


def test_bundle_reproduces_the_checked_folder(tmp_path, monkeypatch):
    import hashlib
    import zipfile
    release = 'web-' + 'c' * 12
    folder = tmp_path / release
    release_web.assemble(build(folder / 'web'), release, 'c' * 40)
    (folder / 'backend-commit').write_text(COMMIT)
    (folder / 'release_web.py').write_text('stale installer')
    record = tmp_path / 'verification.txt'
    record.write_text('10 passed')
    monkeypatch.setattr(release_web, 'ROOT', tmp_path / 'repo')
    for name in ('MANUAL_PRODUCTION_DEPLOYMENT.md', 'CLOUDFLARE_CACHE_RULE.md'):
        (tmp_path / 'repo/docs').mkdir(parents=True, exist_ok=True)
        (tmp_path / 'repo/docs' / name).write_text(name)
    release_web.bundle(folder, record)
    [out] = (tmp_path / 'repo/release-artifacts').iterdir()
    path = out / f'achuppori-web-bundle-{release}.zip'
    expected = hashlib.sha256(path.read_bytes()).hexdigest()
    assert (out / (path.name[:-4] + '.zip.sha256')).read_text() == f'{expected}  {path.name}\n'
    with zipfile.ZipFile(path) as outer:
        outer.extractall(tmp_path / 'handoff')
    handoff = tmp_path / 'handoff'
    for line in (handoff / 'SHA256SUMS').read_text().splitlines():
        digest, name = line.split('  ')
        assert hashlib.sha256((handoff / name).read_bytes()).hexdigest() == digest
    assert (handoff / 'MANUAL_DEPLOYMENT.md').read_text() == 'MANUAL_PRODUCTION_DEPLOYMENT.md'
    with zipfile.ZipFile(handoff / f'achuppori-web-{release}.zip') as inner:
        inner.extractall(tmp_path / 'stage')
    stage = tmp_path / 'stage'
    for line in (stage / 'SHA256SUMS').read_text().splitlines():
        digest, name = line.split('  ')
        assert hashlib.sha256((stage / name).read_bytes()).hexdigest() == digest
    assert (stage / 'release_web.py').read_bytes() == Path(release_web.__file__).read_bytes()
    assert (handoff / f'achuppori-web-{release}.digest').read_text().strip() == release_web.digest_tree(stage)
    with pytest.raises(ValueError, match='Already bundled'):
        release_web.bundle(folder, record)
    (folder / 'extra.txt').write_text('x')
    with pytest.raises(ValueError, match='Unexpected files'):
        release_web.bundle(folder, record)
