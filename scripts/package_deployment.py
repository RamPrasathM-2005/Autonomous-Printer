"""Build Flutter and create a clean, checksummed Ubuntu release (no local secrets)."""
import argparse
import hashlib
import json
import re
import shutil
import subprocess
import tempfile
import zipfile
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
EXCLUDED = {'.git', '__pycache__', '.venv', 'venv', 'storage', 'logs', 'state', '.pytest_cache'}


def safe_file(path):
    return (not path.is_symlink() and not EXCLUDED.intersection(path.parts)
            and ('.env' not in path.name or path.name.endswith('.env.example'))
            and path.suffix not in {'.pyc', '.db', '.sqlite', '.sqlite3', '.log'})


def copy_tree(source, target):
    for path in source.rglob('*'):
        if path.is_file() and safe_file(path):
            destination = target / path.relative_to(source)
            destination.parent.mkdir(parents=True, exist_ok=True)
            if path.suffix in {'.sh', '.py', '.yaml', '.conf', '.example'} or path.name == 'achuppori':
                destination.write_text(path.read_text(encoding='utf-8'), encoding='utf-8', newline='\n')
            else:
                shutil.copyfile(path, destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--url', default='https://nec.edu.in/achuppori')
    parser.add_argument('--release', default=datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S'))
    parser.add_argument('--apk', type=Path, help='Signed release APK to publish with the website')
    args = parser.parse_args()
    if args.apk and (not args.apk.is_file() or args.apk.suffix.lower() != '.apk'):
        parser.error('Supply an existing signed APK.')
    url = args.url.rstrip('/')
    parsed = urlsplit(url)
    if (parsed.scheme != 'https' or parsed.path != '/achuppori' or not parsed.hostname or parsed.username or parsed.password
            or parsed.query or parsed.fragment):
        parser.error('This Apache package requires HTTPS and /achuppori, without credentials/query/fragment.')
    if not re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9_.-]{0,63}', args.release):
        parser.error('Invalid release name.')
    base_href = parsed.path.rstrip('/') + '/' if parsed.path and parsed.path != '/' else '/'
    flutter = shutil.which('flutter')
    if not flutter:
        parser.error('Flutter is required on the packaging machine only.')
    out = ROOT / 'release-artifacts'
    out.mkdir(exist_ok=True)
    archive = out / f'achuppori-{args.release}.zip'
    if archive.exists():
        parser.error('Archive already exists; choose a new release name.')
    for command in ([flutter, 'pub', 'get', '--enforce-lockfile'],
                    [flutter, 'build', 'web', '--release', '--base-href', base_href,
                     f'--dart-define=BACKEND_URL={url}', '--no-web-resources-cdn', '--no-wasm-dry-run']):
        subprocess.run(command, cwd=ROOT / 'frontend', check=True)
    web = ROOT / 'frontend/build/web'
    if f'<base href="{base_href}">' not in (web / 'index.html').read_text(encoding='utf-8'):
        raise RuntimeError('Unexpected frontend base path.')
    # Explicitly allowlist release components; never archive the repository wholesale.
    with tempfile.TemporaryDirectory(prefix='achuppori-release-') as tmp:
        stage = Path(tmp)
        copy_tree(ROOT / 'backend/app', stage / 'backend/app')
        (stage / 'backend').mkdir(exist_ok=True)
        for name in ('Dockerfile', '.dockerignore', 'requirements.txt', 'deployment_check.py'):
            shutil.copyfile(ROOT / 'backend' / name, stage / 'backend' / name)
        copy_tree(ROOT / 'deploy/docker', stage / 'deploy/docker')
        copy_tree(ROOT / 'deploy/apache', stage / 'deploy/apache')
        (stage / 'scripts').mkdir(exist_ok=True)
        copy_tree(ROOT / 'scripts/systemd', stage / 'scripts/systemd')
        for name in ('verify_parser_sandbox.py', 'security_monitor.py', 'backup_crypto.py', 'initialize_security_keys.py', 'monthly_backup.py', 'backup_production.py', 'restore_production.py', 'production_config.py', 'verify_docker_release.py'):
            if (ROOT / 'scripts' / name).exists():
                shutil.copyfile(ROOT / 'scripts' / name, stage / 'scripts' / name)
        for folder in ('app', 'deploy', 'scripts'):
            copy_tree(ROOT / 'print-agent' / folder, stage / 'print-agent' / folder)
        shutil.copyfile(ROOT / 'print-agent/requirements.txt', stage / 'print-agent/requirements.txt')
        shutil.copyfile(ROOT / 'deploy/docker/agent.env.example', stage / 'print-agent/.env.example')
        copy_tree(web, stage / 'web')
        (stage / 'web/downloads').mkdir(exist_ok=True)
        if args.apk:
            (stage / 'web/downloads').mkdir(exist_ok=True)
            shutil.copyfile(args.apk, stage / 'web/downloads/achuppori.apk')
        (stage / 'web/env.json').write_text(json.dumps({'BACKEND_URL': url}) + '\n', encoding='utf-8')
        for template in ('deploy/docker/backend.env.example', 'deploy/docker/agent.env.example',
                         'print-agent/.env.example'):
            path = stage / template
            if path.exists():
                path.write_text(path.read_text(encoding='utf-8').replace('https://nec.edu.in/achuppori', url).replace('https://nec.edu.in', f'{parsed.scheme}://{parsed.netloc}'), encoding='utf-8', newline='\n')
        (stage / 'DEPLOYMENT.md').write_text(
            (ROOT / 'docs/DOCKER_APACHE_DEPLOYMENT.md').read_text(encoding='utf-8').replace('(UPGRADE_EXISTING_SERVER.md)', '(UPGRADE.md)'), encoding='utf-8')
        shutil.copyfile(ROOT / 'docs/UPGRADE_EXISTING_SERVER.md', stage / 'UPGRADE.md')
        shutil.copyfile(ROOT / 'docs/RELEASE_REVIEW_2026-11-17.md', stage / 'REVIEW.md')
        shutil.copyfile(ROOT / 'docs/SECURITY_REMEDIATION_IMPLEMENTATION_REPORT.md', stage / 'SECURITY_FIXES.md')
        shutil.copyfile(ROOT / 'docs/SECURITY_OPERATIONS.md', stage / 'SECURITY_OPERATIONS.md')
        shutil.copyfile(ROOT / 'docs/MANUAL_PRODUCTION_DEPLOYMENT.md', stage / 'MANUAL_DEPLOYMENT.md')
        shutil.copyfile(ROOT / 'docs/CLOUDFLARE_CACHE_RULE.md', stage / 'CLOUDFLARE_CACHE_RULE.md')
        (stage / 'release.env').write_text(f'ACHUPPORI_IMAGE=achuppori-backend:{args.release}\n', encoding='utf-8')
        commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
        dirty = bool(subprocess.check_output(['git', 'status', '--porcelain'], cwd=ROOT, text=True).strip())
        (stage / 'release.json').write_text(json.dumps({
            'release': args.release, 'public_url': url,
            'source_commit': commit, 'includes_local_changes': dirty,
        }, indent=2), encoding='utf-8')
        (stage / 'web/deployment.json').write_text(json.dumps({
            'release': args.release, 'source_commit': commit,
            'includes_local_changes': dirty,
        }) + '\n', encoding='utf-8')
        files = sorted(path for path in stage.rglob('*') if path.is_file())
        manifest = ''.join(f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.relative_to(stage).as_posix()}\n' for p in files)
        (stage / 'SHA256SUMS').write_text(manifest, encoding='utf-8', newline='\n')
        with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED) as z:
            for path in sorted(stage.rglob('*')):
                if path.is_file():
                    z.write(path, path.relative_to(stage).as_posix())
    checksum = hashlib.sha256(archive.read_bytes()).hexdigest()
    archive.with_suffix('.zip.sha256').write_text(f'{checksum}  {archive.name}\n', encoding='ascii')
    print(f'Release: {archive}\nSHA256: {checksum}')


if __name__ == '__main__':
    main()
