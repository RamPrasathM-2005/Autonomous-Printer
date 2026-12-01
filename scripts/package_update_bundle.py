"""Combine a verified deployment ZIP, exported image, and signed APK for transfer."""
import argparse
import hashlib
import re
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--release', required=True)
    parser.add_argument('--apk', type=Path, required=True)
    parser.add_argument('--verification', type=Path, required=True)
    args = parser.parse_args()
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,63}', args.release):
        parser.error('Invalid release name')
    out = ROOT / 'release-artifacts'
    source = out / f'achuppori-{args.release}.zip'
    image = out / f'achuppori-backend-{args.release}-linux-amd64.tar'
    bundle = out / f'achuppori-update-bundle-{args.release}.zip'
    for path in (source, image, args.apk, args.verification):
        if not path.is_file():
            parser.error(f'Missing input: {path}')
    if bundle.exists():
        parser.error('Bundle already exists; choose a new release name')
    files = [source, image, args.apk]
    manifest = ''
    with zipfile.ZipFile(bundle, 'x', zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for path in files:
            checksum = f'{digest(path)}  {path.name}\n'
            path.with_name(path.name + '.sha256').write_text(checksum, encoding='ascii')
            archive.write(path, path.name)
            archive.writestr(path.name + '.sha256', checksum)
            manifest += checksum
        archive.writestr('SHA256SUMS', manifest)
        archive.write(ROOT / 'docs/UPGRADE_EXISTING_SERVER.md', 'UPGRADE.md')
        archive.write(ROOT / 'docs/MANUAL_PRODUCTION_DEPLOYMENT.md', 'MANUAL_DEPLOYMENT.md')
        archive.write(ROOT / 'docs/SECURITY_OPERATIONS.md', 'SECURITY_OPERATIONS.md')
        archive.write(ROOT / 'docs/CLOUDFLARE_CACHE_RULE.md', 'CLOUDFLARE_CACHE_RULE.md')
        archive.write(args.verification, 'RELEASE-VERIFICATION.txt')
    bundle.with_name(bundle.name + '.sha256').write_text(
        f'{digest(bundle)}  {bundle.name}\n', encoding='ascii')
    print(bundle)


if __name__ == '__main__':
    main()
