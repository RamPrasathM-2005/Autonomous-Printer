"""Turn a Flutter web build into a publishable Achuppori release folder.

Run by `achuppori update` on the server. Every build gets a content-hashed
asset folder, so Cloudflare and browsers never mix files from two releases.
Asset folders of earlier releases become redirect stubs that move stale pages
to the live build.
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PUBLIC_URL = 'https://nec.edu.in/achuppori'
ASSETS = re.compile(r'flutter-assets-[0-9a-f]{20}')
SENSITIVE = re.compile(r'(?i)(?:^|/)(?:\.|[^/]+\.(?:env|sql|db|sqlite3?|pem|key|py|pyc|log|bak)(?:[./]|$))')
APKS = ('achuppori.apk', 'achuppori-x86_64.apk')
SITE = Path('/var/www/html/nec.edu.in/achuppori')
RELEASES = Path('/opt/achuppori/releases')


def assemble(web, release, commit, previous=None):
    """Finish the build in place. previous is the live web folder, if any."""
    if __package__:
        from .package_deployment import version_web_assets
    else:
        from package_deployment import version_web_assets
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,63}', release) or not re.fullmatch(r'[0-9a-f]{40}', commit):
        raise ValueError('Invalid release name or commit.')
    if '<base href="/achuppori/">' not in (web / 'index.html').read_text(encoding='utf-8'):
        raise ValueError('The web build does not use the /achuppori/ base path.')
    if any(path.is_symlink() for path in web.rglob('*')):
        raise ValueError('Web build contains a symlink')
    for path in list(web.rglob('*')):
        if any(part.startswith('.') for part in path.relative_to(web).parts) and path.exists():
            shutil.rmtree(path) if path.is_dir() else path.unlink()
    asset_directory = version_web_assets(web)
    (web / 'env.json').write_text(json.dumps({'BACKEND_URL': PUBLIC_URL}) + '\n', encoding='utf-8')

    downloads = web / 'downloads'
    downloads.mkdir(exist_ok=True)
    if previous:
        # The signed APK is built and uploaded separately; keep the live one.
        for name in APKS:
            if (previous / 'downloads' / name).is_file() and not (downloads / name).exists():
                shutil.copyfile(previous / 'downloads' / name, downloads / name)
        stub = (ROOT / 'deploy/web/retired-bootstrap.js').read_bytes()
        for old in previous.iterdir():
            if old.is_dir() and ASSETS.fullmatch(old.name) and old.name != asset_directory:
                (web / old.name).mkdir()
                (web / old.name / 'flutter_bootstrap.js').write_bytes(stub)

    marker = {'release': release, 'source_commit': commit, 'includes_local_changes': False}
    (web / 'release-info.json').write_text(json.dumps({**marker, 'public_url': PUBLIC_URL}, indent=2) + '\n',
                                           encoding='utf-8')
    (web / 'deployment.json').write_text(json.dumps({**marker, 'asset_directory': asset_directory}) + '\n',
                                         encoding='utf-8')
    for path in web.rglob('*'):
        name = path.relative_to(web).as_posix()
        if path.is_symlink() or (path.is_file() and SENSITIVE.search(name)):
            raise ValueError(f'Refusing to publish {name}')
    return asset_directory


def check_apk(path):
    if __package__:
        from .package_deployment import MAX_APK_BYTES
    else:
        from package_deployment import MAX_APK_BYTES
    path = Path(path)
    if path.suffix.lower() != '.apk' or not path.is_file() or not 0 < path.stat().st_size <= MAX_APK_BYTES:
        raise ValueError(f'{path.name}: supply a signed APK up to {MAX_APK_BYTES:,} bytes.')
    if path.read_bytes()[:4] != b'PK\x03\x04':
        raise ValueError(f'{path.name} is not an APK.')
    return path


def digest_tree(folder):
    """Hash names and contents, including unexpected extra files after transfer."""
    digest = hashlib.sha256()
    for path in sorted(folder.rglob('*'), key=lambda p: p.relative_to(folder).as_posix()):
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            raise ValueError('Unexpected file type in handoff')
        if path.is_file():
            digest.update(path.relative_to(folder).as_posix().encode() + b'\0')
            with path.open('rb') as stream:
                digest.update(hashlib.file_digest(stream, 'sha256').digest())
    return digest.hexdigest()


def build_web(base):
    def git(*args):
        return subprocess.check_output(['git', *args], cwd=ROOT, text=True).strip()

    commit = git('rev-parse', 'HEAD')
    base = git('rev-parse', '--verify', '--end-of-options', base + '^{commit}')
    if git('status', '--porcelain', '--', 'frontend'):
        raise ValueError('Commit frontend changes before building a release.')
    if git('diff', '--name-only', base, commit, '--', 'backend', 'deploy/docker', 'deploy/apache'):
        raise ValueError('Server changes require the full release procedure.')
    release = 'web-' + commit[:12]
    out = ROOT / 'release-artifacts' / release
    if out.exists():
        raise ValueError(f'Already built: {out}')
    flutter = shutil.which('flutter')
    if not flutter:
        raise ValueError('Flutter is required on the build workstation.')
    out.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        stage = Path(tmp) / 'handoff'
        web = stage / 'web'
        stage.mkdir()
        subprocess.run([flutter, 'pub', 'get', '--enforce-lockfile'], cwd=ROOT / 'frontend', check=True)
        subprocess.run([flutter, 'build', 'web', '--release', '--no-pub', '--output', str(web),
                        '--base-href', '/achuppori/', f'--dart-define=BACKEND_URL={PUBLIC_URL}',
                        f'--dart-define=APP_RELEASE={release}', '--no-web-resources-cdn', '--no-wasm-dry-run'],
                       cwd=ROOT / 'frontend', check=True)
        if git('rev-parse', 'HEAD') != commit or git('status', '--porcelain', '--', 'frontend'):
            raise ValueError('Source changed during the build.')
        assemble(web, release, commit)
        (stage / 'backend-commit').write_text(base, encoding='ascii')
        shutil.copyfile(__file__, stage / 'release_web.py')
        stage.rename(out)
    print(out)


def bundle(folder, verification):
    """Pack a built web folder for transfer, in the December handoff layout.

    Inner ZIP: the folder plus SHA256SUMS, unzipped by root on the server.
    Outer ZIP: inner ZIP, its folder digest for `publish`, the manual and test record.
    """
    import datetime
    import zipfile
    folder = Path(folder).resolve()
    release = read_marker(folder / 'web')['release']
    if folder.name != release or not re.fullmatch(r'web-[0-9a-f]{12}', release):
        raise ValueError('Expected a folder made by the build command')
    expected = {'release_web.py', 'backend-commit', 'web'}
    if {path.name for path in folder.iterdir()} != expected:
        raise ValueError('Unexpected files in the web folder')
    if not re.fullmatch(r'[0-9a-f]{40}', (folder / 'backend-commit').read_text(encoding='ascii')):
        raise ValueError('Invalid backend commit')
    if not Path(verification).is_file():
        raise ValueError(f'Missing test record: {verification}')
    built = datetime.date.fromtimestamp((folder / 'web' / 'deployment.json').stat().st_mtime)
    out = ROOT / 'release-artifacts' / built.isoformat()
    out.mkdir(parents=True, exist_ok=True)
    inner_name = f'achuppori-web-{release}.zip'
    bundle_path = out / f'achuppori-web-bundle-{release}.zip'
    if bundle_path.exists() or bundle_path.with_suffix('.zip.sha256').exists():
        raise ValueError(f'Already bundled: {bundle_path}')

    def sha256(path):
        with path.open('rb') as stream:
            return hashlib.file_digest(stream, 'sha256').hexdigest()

    with tempfile.TemporaryDirectory(prefix='.handoff-', dir=out) as tmp:
        stage = Path(tmp) / 'site'
        shutil.copytree(folder, stage)
        shutil.copyfile(__file__, stage / 'release_web.py')  # Ship the current installer.
        files = sorted((p for p in stage.rglob('*') if p.is_file()), key=lambda p: p.relative_to(stage).as_posix())
        lines = []
        for path in files:
            name = path.relative_to(stage).as_posix()
            if not re.fullmatch(r'[A-Za-z0-9_./+@-]+', name):
                raise ValueError(f'Unsupported file name: {name}')
            lines.append(f'{sha256(path)}  {name}\n')
        (stage / 'SHA256SUMS').write_text(''.join(lines), encoding='ascii', newline='\n')
        digest = digest_tree(stage)
        inner = Path(tmp) / inner_name
        with zipfile.ZipFile(inner, 'x', zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
            for path in sorted(p for p in stage.rglob('*') if p.is_file()):
                archive.write(path, path.relative_to(stage).as_posix())
        # Prove the archive reproduces exactly the folder that publish will check.
        check = Path(tmp) / 'check'
        with zipfile.ZipFile(inner) as archive:
            archive.extractall(check)
        if digest_tree(check) != digest:
            raise ValueError('Archive does not reproduce the web folder')
        inner_sum = f'{sha256(inner)}  {inner_name}\n'
        digest_name = f'achuppori-web-{release}.digest'
        staged = Path(tmp) / bundle_path.name
        with zipfile.ZipFile(staged, 'x', zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
            archive.write(inner, inner_name)
            archive.writestr(inner_name + '.sha256', inner_sum)
            archive.writestr(digest_name, digest + '\n')
            archive.writestr('SHA256SUMS', inner_sum + f'{hashlib.sha256((digest + chr(10)).encode()).hexdigest()}  {digest_name}\n')
            archive.write(ROOT / 'docs/MANUAL_PRODUCTION_DEPLOYMENT.md', 'MANUAL_DEPLOYMENT.md')
            archive.write(ROOT / 'docs/CLOUDFLARE_CACHE_RULE.md', 'CLOUDFLARE_CACHE_RULE.md')
            archive.write(verification, 'RELEASE-VERIFICATION.txt')
        checksum = staged.with_suffix('.zip.sha256')
        checksum.write_text(f'{sha256(staged)}  {bundle_path.name}\n', encoding='ascii', newline='\n')
        os.link(staged, bundle_path)  # Exclusive publication on the same filesystem.
        os.replace(checksum, bundle_path.with_suffix('.zip.sha256'))
    print(bundle_path)
    print('SHA256:', sha256(bundle_path))


def switch(link, destination):
    # Use a sibling symlink so replacement is atomic even on a separate web volume.
    with tempfile.TemporaryDirectory(dir=link.parent) as tmp:
        candidate = Path(tmp) / 'link'
        candidate.symlink_to(destination, target_is_directory=True)
        candidate.replace(link)


def read_marker(folder):
    marker = json.loads((folder / 'deployment.json').read_bytes())
    if (not re.fullmatch(r'[A-Za-z0-9_-]+', marker['release'])
            or not ASSETS.fullmatch(marker['asset_directory']) or marker['includes_local_changes'] is not False):
        raise ValueError('Unexpected web release marker')
    return marker


def publish(backend, folder=None, checksum=None):
    current = SITE / 'current'
    old = current.resolve(strict=True)
    previous = backend / 'previous-web'
    if not current.is_symlink() or old.parent != SITE / 'releases' or read_marker(old)['release'] != old.name:
        raise ValueError('Unexpected current website')
    mode = json.loads(subprocess.check_output(['curl', '-fsS', '--noproxy', '*', '--max-time', '10',
                                               'http://127.0.0.1:8010/api/payments/capabilities']))['paymentMode']
    if mode not in ('test', 'live'):
        raise ValueError('Razorpay is not configured on the running backend')
    if folder is None:
        new = previous.resolve(strict=True)
        if not previous.is_symlink() or new.parent != old.parent or read_marker(new)['release'] != new.name:
            raise ValueError('Invalid previous website')
    else:
        if checksum != digest_tree(folder):
            raise ValueError('Transfer checksum mismatch')
        base = json.loads((backend / 'release.json').read_bytes())
        if (base['includes_local_changes'] is not False or
                (folder / 'backend-commit').read_text() != base['source_commit']):
            raise ValueError('Unexpected backend version')
        web = folder / 'web'
        marker = read_marker(web)
        new = old.parent / marker['release']
        if new == old:
            raise ValueError('Already installed')
        if (web / 'downloads').exists() and any((web / 'downloads').iterdir()):
            raise ValueError('A web update cannot replace APKs')
        with tempfile.TemporaryDirectory(dir=old.parent) as tmp:
            stage = Path(tmp) / 'site'
            shutil.copytree(web, stage)
            if digest_tree(stage) != digest_tree(web):
                raise ValueError('Web copy mismatch')
            (stage / 'downloads').mkdir(exist_ok=True)
            for name in APKS:
                shutil.copyfile(old / 'downloads' / name, stage / 'downloads' / name)
            for path in old.iterdir():
                if ASSETS.fullmatch(path.name) and path.name != marker['asset_directory']:
                    (stage / path.name).mkdir()
                    shutil.copyfile(backend / 'deploy/web/retired-bootstrap.js', stage / path.name / 'flutter_bootstrap.js')
            for path in [stage, *stage.rglob('*')]:
                path.chmod(0o755 if path.is_dir() else 0o644)
            if new.exists():
                if new.is_symlink() or digest_tree(stage) != digest_tree(new):
                    raise ValueError('A different build already uses this release name')
            else:
                stage.rename(new)
    switch(previous, old)
    try:
        switch(current, new)
        for route in ('origin', 'public'):
            subprocess.run([sys.executable, str(backend / 'scripts/verify_served_release.py'), '--web', str(new),
                            '--release', new.name, '--route', route, '--payment-mode', mode], check=True)
    except BaseException:
        switch(current, old)
        if folder is None:
            switch(previous, new)
        raise
    print('Website active:', new.name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    sub.add_parser('build').add_argument('--base', required=True, help='Deployed backend Git commit')
    pack = sub.add_parser('bundle')
    pack.add_argument('folder', type=Path)
    pack.add_argument('--verification', type=Path, required=True)
    sub.add_parser('publish').add_argument('checksum')
    sub.add_parser('rollback')
    build = sub.add_parser('assemble')
    build.add_argument('--web', type=Path, required=True)
    build.add_argument('--release', required=True)
    build.add_argument('--commit', required=True)
    build.add_argument('--previous', type=Path)
    apk = sub.add_parser('check-apk')
    apk.add_argument('path')
    args = parser.parse_args()
    try:
        if args.command == 'build':
            build_web(args.base)
        elif args.command == 'bundle':
            bundle(args.folder, args.verification)
        elif args.command in ('publish', 'rollback'):
            import fcntl
            if os.geteuid() != 0:
                raise ValueError('Run this command with sudo on the server')
            with open('/run/lock/achuppori-update.lock', 'a') as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                config = subprocess.check_output(['docker', 'inspect', '-f',
                    '{{index .Config.Labels "com.docker.compose.project.config_files"}}', 'achuppori-api-1'], text=True)
                backend = Path(config.strip()).resolve(strict=True).parents[2]
                if backend.parent != RELEASES:
                    raise ValueError('Unexpected backend release path')
                if args.command == 'publish':
                    publish(backend, Path(__file__).resolve().parent, args.checksum)
                else:
                    publish(backend)
        elif args.command == 'assemble':
            print(assemble(args.web, args.release, args.commit, args.previous))
        else:
            check_apk(args.path)
    except (ValueError, OSError, KeyError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f'{exc}\n')


if __name__ == '__main__':
    main()
