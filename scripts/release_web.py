"""Turn a Flutter web build into a publishable Achuppori release folder.

Run by `achuppori update` on the server. Every build gets a content-hashed
asset folder, so Cloudflare and browsers never mix files from two releases.
Asset folders of earlier releases become redirect stubs that move stale pages
to the live build.
"""
import argparse
import json
import re
import shutil
from pathlib import Path

try:
    from .package_deployment import MAX_APK_BYTES, version_web_assets
except ImportError:
    from package_deployment import MAX_APK_BYTES, version_web_assets

ROOT = Path(__file__).resolve().parents[1]
PUBLIC_URL = 'https://nec.edu.in/achuppori'
ASSETS = re.compile(r'flutter-assets-[0-9a-f]{20}')
SENSITIVE = re.compile(r'(?i)(?:^|/)(?:\.|[^/]+\.(?:env|sql|db|sqlite3?|pem|key|py|pyc|log|bak)(?:[./]|$))')
APKS = ('achuppori.apk', 'achuppori-x86_64.apk')


def assemble(web, release, commit, previous=None):
    """Finish the build in place. previous is the live web folder, if any."""
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,63}', release) or not re.fullmatch(r'[0-9a-f]{40}', commit):
        raise ValueError('Invalid release name or commit.')
    if '<base href="/achuppori/">' not in (web / 'index.html').read_text(encoding='utf-8'):
        raise ValueError('The web build does not use the /achuppori/ base path.')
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
    path = Path(path)
    if path.suffix.lower() != '.apk' or not path.is_file() or not 0 < path.stat().st_size <= MAX_APK_BYTES:
        raise ValueError(f'{path.name}: supply a signed APK up to {MAX_APK_BYTES:,} bytes.')
    if path.read_bytes()[:4] != b'PK\x03\x04':
        raise ValueError(f'{path.name} is not an APK.')
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    build = sub.add_parser('assemble')
    build.add_argument('--web', type=Path, required=True)
    build.add_argument('--release', required=True)
    build.add_argument('--commit', required=True)
    build.add_argument('--previous', type=Path)
    apk = sub.add_parser('check-apk')
    apk.add_argument('path')
    args = parser.parse_args()
    try:
        if args.command == 'assemble':
            print(assemble(args.web, args.release, args.commit, args.previous))
        else:
            check_apk(args.path)
    except (ValueError, OSError) as exc:
        parser.exit(1, f'{exc}\n')


if __name__ == '__main__':
    main()
