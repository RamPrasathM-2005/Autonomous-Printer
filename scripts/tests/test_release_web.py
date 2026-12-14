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
