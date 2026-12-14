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
MAX_APK_BYTES = 25_000_000
EXCLUDED = {'.git', '__pycache__', '.venv', 'venv', 'storage', 'logs', 'state', '.pytest_cache'}
HOST_PACKAGES = {'cffi', 'cryptography', 'pycparser', 'pymysql', 'python-dotenv', 'sqlalchemy', 'typing-extensions'}


def safe_file(path):
    return (not path.is_symlink() and not EXCLUDED.intersection(path.parts)
            and ('.env' not in path.name or path.name.endswith('.env.example'))
            and path.suffix not in {'.pyc', '.db', '.sqlite', '.sqlite3', '.log'})


def copy_tree(source, target, *, skip_hidden=False):
    for path in source.rglob('*'):
        if skip_hidden and any(part.startswith('.') for part in path.relative_to(source).parts):
            continue
        if path.is_file() and safe_file(path):
            destination = target / path.relative_to(source)
            destination.parent.mkdir(parents=True, exist_ok=True)
            if path.suffix in {'.sh', '.py', '.yaml', '.conf', '.example'} or path.name == 'achuppori':
                destination.write_text(path.read_text(encoding='utf-8'), encoding='utf-8', newline='\n')
            else:
                shutil.copyfile(path, destination)


def write_release_zip(stage, archive):
    # Only publish the final filename after checking the actual ZIP entries.
    with tempfile.TemporaryDirectory(dir=archive.parent) as tmp:
        candidate = Path(tmp) / archive.name
        with zipfile.ZipFile(candidate, 'w', zipfile.ZIP_DEFLATED) as z:
            for path in sorted(stage.rglob('*')):
                if path.is_file():
                    z.write(path, path.relative_to(stage).as_posix())
        with zipfile.ZipFile(candidate) as z:
            for name in z.namelist():
                # Match nested assets and backup suffixes, but allow public env.json.
                if re.match(r'(?i)^web/(?:[^/]+/)*(?:\.|[^/]+\.(?:env|sql|db|sqlite3?|pem|key|py|pyc|log|bak)(?:[./]|$))', name):
                    raise ValueError(f'Sensitive file in public web archive: {name}')
        candidate.rename(archive)


def stage_host_tools(target, image):
    """Ship the locked Linux CPython 3.12 wheels needed for backup and cleanup."""
    target.mkdir()
    lock = (ROOT / 'backend/requirements.txt').read_text(encoding='utf-8').replace('\\\n', ' ')
    requirements = {line.split('==', 1)[0].lower(): line for line in lock.splitlines()
                    if line.split('==', 1)[0].lower() in HOST_PACKAGES}
    if requirements.keys() != HOST_PACKAGES:
        raise ValueError('Missing host tool dependency in backend lock.')
    (target / 'requirements.txt').write_text('\n'.join(requirements.values()) + '\n',
                                              encoding='utf-8', newline='\n')
    subprocess.run(['docker', 'run', '--rm', '--pull=never', '--platform=linux/amd64',
                    '--mount', f'type=bind,source={target.resolve()},target=/wheels',
                    image, 'python', '-m', 'pip', 'download', '--disable-pip-version-check',
                    '--only-binary=:all:', '--require-hashes', '-r', '/wheels/requirements.txt',
                    '-d', '/wheels'], check=True)


def version_web_assets(web):
    """Give each built asset set a unique URL, including engine, fonts and bridges."""
    files = sorted(p for p in web.rglob('*') if p.is_file())
    hasher = hashlib.sha256()
    for path in files:
        hasher.update(path.relative_to(web).as_posix().encode())
        hasher.update(b'\0')
        hasher.update(path.read_bytes())
    prefix = 'flutter-assets-' + hasher.hexdigest()[:20]
    for path in files:
        relative = path.relative_to(web)
        if relative.parts[0] in {'downloads', 'index.html', 'env.json', 'flutter_service_worker.js'}:
            continue
        target = web / prefix / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(path, target)
    index = web / 'index.html'
    html = index.read_text(encoding='utf-8')
    def replace_script(match):
        source = match.group(2)
        if not (web / prefix / source).is_file():
            raise ValueError(f'Missing packaged script: {source}')
        return match.group(1) + prefix + '/' + source + match.group(3)
    html = re.sub(r'(<script\b[^>]*\bsrc=")([^":]+)(")', replace_script, html)

    # Icons and the web manifest also have fixed names; point them into the hashed
    # folder too. Absolute URLs (canonical, Open Graph) contain ':' and are skipped.
    def replace_link(match):
        source = match.group(2)
        if not (web / prefix / source).is_file():
            return match.group(0)
        return match.group(1) + prefix + '/' + source + match.group(3)
    html = re.sub(r'(<link\b[^>]*\bhref=")([^":?#]+)(?:\?[^"]*)?(")', replace_link, html)
    index.write_text(html, encoding='utf-8', newline='\n')
    return prefix


def release_apk(value):
    path = Path(value)
    if path.suffix.lower() != '.apk' or not path.is_file():
        raise argparse.ArgumentTypeError('Supply an existing signed APK.')
    if not 0 < path.stat().st_size <= MAX_APK_BYTES:
        raise argparse.ArgumentTypeError(f'{path.name} must be between 1 and {MAX_APK_BYTES:,} bytes.')
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--url', default='https://nec.edu.in/achuppori')
    parser.add_argument('--release', default=datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S'))
    parser.add_argument('--apk', type=release_apk, help='Signed phone APK to publish with the website')
    parser.add_argument('--apk-x86-64', type=release_apk, help='Optional signed APK for Intel Android devices')
    parser.add_argument('--existing-nec', action='store_true',
                        help='Package the existing-server runbook and offline host tools (requires the built image)')
    args = parser.parse_args()
    if args.apk_x86_64 and not args.apk:
        parser.error('--apk-x86-64 requires --apk.')
    if args.existing_nec and not (args.apk and args.apk_x86_64):
        parser.error('The existing NEC handoff requires both --apk and --apk-x86-64.')
    url = args.url.rstrip('/')
    if args.existing_nec and url != 'https://nec.edu.in/achuppori':
        parser.error('The existing NEC runbook requires https://nec.edu.in/achuppori.')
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
    # Explicitly allowlist release components; never archive the repository wholesale.
    with (tempfile.TemporaryDirectory(prefix='achuppori-release-') as tmp,
          tempfile.TemporaryDirectory(prefix='achuppori-web-') as web_tmp):
        stage = Path(tmp)
        web = Path(web_tmp)
        for command in ([flutter, 'pub', 'get', '--enforce-lockfile'],
                        [flutter, 'build', 'web', '--release', '--output', str(web), '--base-href', base_href,
                         f'--dart-define=BACKEND_URL={url}', f'--dart-define=APP_RELEASE={args.release}',
                         '--no-web-resources-cdn', '--no-wasm-dry-run']):
            subprocess.run(command, cwd=ROOT / 'frontend', check=True)
        if f'<base href="{base_href}">' not in (web / 'index.html').read_text(encoding='utf-8'):
            raise RuntimeError('Unexpected frontend base path.')
        copy_tree(ROOT / 'backend/app', stage / 'backend/app')
        (stage / 'backend').mkdir(exist_ok=True)
        for name in ('Dockerfile', '.dockerignore', 'requirements.txt', 'deployment_check.py'):
            shutil.copyfile(ROOT / 'backend' / name, stage / 'backend' / name)
        if args.existing_nec:
            for name in ('docker/compose.yaml', 'docker/achuppori', 'docker/agent.env.example',
                         'docker/backend.env.example', 'apache/achuppori-cache-only.conf',
                         'apache/achuppori-maintenance.conf', 'apache/achuppori-deny-sensitive.conf',
                         'web/retired-bootstrap.js'):
                dest = stage / 'deploy' / name
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_text((ROOT / 'deploy' / name).read_text(encoding='utf-8'), encoding='utf-8', newline='\n')
            stage_host_tools(stage / 'host-tools', f'achuppori-backend:{args.release}')
        else:
            copy_tree(ROOT / 'deploy/docker', stage / 'deploy/docker')
            copy_tree(ROOT / 'deploy/apache', stage / 'deploy/apache')
            copy_tree(ROOT / 'deploy/web', stage / 'deploy/web')
            copy_tree(ROOT / 'deploy/sql', stage / 'deploy/sql')
        (stage / 'scripts').mkdir(exist_ok=True)
        copy_tree(ROOT / 'scripts/systemd', stage / 'scripts/systemd')
        for name in ('verify_parser_sandbox.py', 'security_monitor.py', 'backup_crypto.py', 'initialize_security_keys.py', 'monthly_backup.py', 'backup_production.py', 'restore_production.py', 'production_config.py', 'verify_docker_release.py', 'clear_production_data.py', 'verify_served_release.py'):
            # The existing server already has keys and real customer records.
            if args.existing_nec and name in ('clear_production_data.py', 'initialize_security_keys.py'):
                continue
            shutil.copyfile(ROOT / 'scripts' / name, stage / 'scripts' / name)
        for folder in ('app', 'deploy', 'scripts'):
            copy_tree(ROOT / 'print-agent' / folder, stage / 'print-agent' / folder)
        shutil.copyfile(ROOT / 'print-agent/requirements.txt', stage / 'print-agent/requirements.txt')
        shutil.copyfile(ROOT / 'deploy/docker/agent.env.example', stage / 'print-agent/.env.example')
        copy_tree(web, stage / 'web', skip_hidden=True)
        asset_directory = version_web_assets(stage / 'web')
        (stage / 'web/downloads').mkdir(exist_ok=True)
        if args.apk:
            shutil.copyfile(args.apk, stage / 'web/downloads/achuppori.apk')
            if args.apk_x86_64:
                shutil.copyfile(args.apk_x86_64, stage / 'web/downloads/achuppori-x86_64.apk')
            android = stage / 'deploy/android'
            android.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / 'deploy/android/assetlinks.json', android / 'assetlinks.json')
        (stage / 'web/env.json').write_text(json.dumps({'BACKEND_URL': url}) + '\n', encoding='utf-8', newline='\n')
        for template in ('deploy/docker/backend.env.example', 'deploy/docker/agent.env.example',
                         'print-agent/.env.example'):
            path = stage / template
            if path.exists():
                path.write_text(path.read_text(encoding='utf-8').replace('https://nec.edu.in/achuppori', url).replace('https://nec.edu.in', f'{parsed.scheme}://{parsed.netloc}'), encoding='utf-8', newline='\n')
        if args.existing_nec:
            for guide in ('DEPLOYMENT.md', 'UPGRADE.md'):
                (stage / guide).write_text(
                    'Use [MANUAL_DEPLOYMENT.md](MANUAL_DEPLOYMENT.md) for this NEC server release.\n', encoding='utf-8')
        else:
            (stage / 'DEPLOYMENT.md').write_text(
                (ROOT / 'docs/DOCKER_APACHE_DEPLOYMENT.md').read_text(encoding='utf-8').replace(
                    '(UPGRADE_EXISTING_SERVER.md)', '(UPGRADE.md)'), encoding='utf-8')
            shutil.copyfile(ROOT / 'docs/UPGRADE_EXISTING_SERVER.md', stage / 'UPGRADE.md')
            shutil.copyfile(ROOT / 'docs/RELEASE_REVIEW_2026-11-17.md', stage / 'REVIEW.md')
            shutil.copyfile(ROOT / 'docs/SECURITY_REMEDIATION_IMPLEMENTATION_REPORT.md', stage / 'SECURITY_FIXES.md')
        shutil.copyfile(ROOT / 'docs/SECURITY_OPERATIONS.md', stage / 'SECURITY_OPERATIONS.md')
        shutil.copyfile(ROOT / 'docs/MANUAL_PRODUCTION_DEPLOYMENT.md', stage / 'MANUAL_DEPLOYMENT.md')
        shutil.copyfile(ROOT / 'docs/CLOUDFLARE_CACHE_RULE.md', stage / 'CLOUDFLARE_CACHE_RULE.md')
        (stage / 'release.env').write_text(f'ACHUPPORI_IMAGE=achuppori-backend:{args.release}\n',
                                          encoding='utf-8', newline='\n')
        commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
        dirty = bool(subprocess.check_output(['git', 'status', '--porcelain'], cwd=ROOT, text=True).strip())
        (stage / 'release.json').write_text(json.dumps({
            'release': args.release, 'public_url': url,
            'source_commit': commit, 'includes_local_changes': dirty,
        }, indent=2) + '\n', encoding='utf-8', newline='\n')
        (stage / 'web/deployment.json').write_text(json.dumps({
            'release': args.release, 'source_commit': commit,
            'includes_local_changes': dirty,
            'asset_directory': asset_directory,
        }) + '\n', encoding='utf-8', newline='\n')
        shutil.copyfile(stage / 'release.json', stage / 'web/release-info.json')
        files = sorted(path for path in stage.rglob('*') if path.is_file())
        manifest = ''.join(f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.relative_to(stage).as_posix()}\n' for p in files)
        (stage / 'SHA256SUMS').write_text(manifest, encoding='utf-8', newline='\n')
        write_release_zip(stage, archive)
    checksum = hashlib.sha256(archive.read_bytes()).hexdigest()
    archive.with_suffix('.zip.sha256').write_text(f'{checksum}  {archive.name}\n', encoding='ascii', newline='\n')
    print(f'Release: {archive}\nSHA256: {checksum}')


if __name__ == '__main__':
    main()
