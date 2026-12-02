"""Combine the deployment ZIP, exported image, and optional signed APK for transfer."""
import argparse
import hashlib
import os
import re
import zipfile
from tempfile import TemporaryDirectory
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--release', required=True)
    parser.add_argument('--apk', type=Path, help='Optional newly signed APK; otherwise preserve server APK')
    parser.add_argument('--verification', type=Path, required=True)
    args = parser.parse_args()
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,63}', args.release):
        parser.error('Invalid release name')
    out = ROOT / 'release-artifacts'
    source = out / f'achuppori-{args.release}.zip'
    image = out / f'achuppori-backend-{args.release}-linux-amd64.tar'
    bundle = out / f'achuppori-update-bundle-{args.release}.zip'
    for path in (source, image, args.verification, *([args.apk] if args.apk else [])):
        if not path.is_file():
            parser.error(f'Missing input: {path}')
    if bundle.exists():
        parser.error('Bundle already exists; choose a new release name')
    files = [source, image, *([args.apk] if args.apk else [])]
    manifest = ''
    # Only expose the transfer filename after the ZIP directory and digest are complete.
    with TemporaryDirectory(prefix='.handoff-', dir=out) as staging:
        staged_bundle = Path(staging) / bundle.name
        with zipfile.ZipFile(staged_bundle, 'x', zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
            for path in files:
                checksum = f'{digest(path)}  {path.name}\n'
                path.with_name(path.name + '.sha256').write_text(checksum, encoding='ascii', newline='\n')
                archive.write(path, path.name)
                archive.writestr(path.name + '.sha256', checksum)
                manifest += checksum
            archive.writestr('SHA256SUMS', manifest)
            archive.writestr('UPGRADE.md', '# Existing NEC server update\n\nUse [MANUAL_DEPLOYMENT.md](MANUAL_DEPLOYMENT.md).\n')
            archive.write(ROOT / 'docs/MANUAL_PRODUCTION_DEPLOYMENT.md', 'MANUAL_DEPLOYMENT.md')
            archive.write(ROOT / 'docs/SECURITY_OPERATIONS.md', 'SECURITY_OPERATIONS.md')
            archive.write(ROOT / 'docs/CLOUDFLARE_CACHE_RULE.md', 'CLOUDFLARE_CACHE_RULE.md')
            archive.write(args.verification, 'RELEASE-VERIFICATION.txt')
        checksum_file = staged_bundle.with_suffix('.zip.sha256')
        checksum_file.write_text(
            f'{digest(staged_bundle)}  {bundle.name}\n', encoding='ascii', newline='\n')
        os.link(staged_bundle, bundle)  # Exclusive publication on the same filesystem.
        os.replace(checksum_file, bundle.with_suffix('.zip.sha256'))
    print(bundle)


if __name__ == '__main__':
    main()
