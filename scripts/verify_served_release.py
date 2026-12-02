"""Compare the installed NEC release with the Apache origin or public HTTPS route."""
import argparse
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from html.parser import HTMLParser
from pathlib import Path


BASE = 'https://nec.edu.in/achuppori/'


class EntryPage(HTMLParser):
    def __init__(self):
        super().__init__()
        self.base = None
        self.scripts = []

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == 'base':
            self.base = attrs.get('href')
        elif tag == 'script':
            self.scripts.append(attrs.get('src'))


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').digest()


def verify(web, release, route):
    marker = json.loads((web / 'deployment.json').read_bytes())
    assets = marker['asset_directory']
    if marker['release'] != release or not re.fullmatch(r'flutter-assets-[0-9a-f]{20}', assets):
        raise ValueError('The staged release marker does not identify the requested release.')
    bootstrap = assets + '/flutter_bootstrap.js'
    edge_seen = False
    with tempfile.TemporaryDirectory() as tmp:
        body, headers = Path(tmp) / 'body', Path(tmp) / 'headers'

        def fetch(path):
            nonlocal edge_seen
            args = ['curl', '--silent', '--show-error', '--fail', '--compressed',
                    '--connect-timeout', '10', '--max-time', '120', '--proto', '=https',
                    '--output', str(body), '--dump-header', str(headers)]
            if route == 'origin':
                args.extend(['--noproxy', '*', '--resolve', 'nec.edu.in:443:127.0.0.1'])
            result = subprocess.run([*args, BASE + path])
            if result.returncode:
                raise ValueError(f'{route}: GET /achuppori/{path} failed (curl {result.returncode}).')
            lines = headers.read_text(encoding='iso-8859-1').strip().split('\n\n')[-1]
            if not re.search(r'^HTTP/[\d.]+ 200\b', lines):
                raise ValueError(f'{route}: unexpected HTTP response for /achuppori/{path}.')
            if not re.search(r'^Cache-Control:.*\bno-store\b', lines, re.I | re.M):
                raise ValueError(f'{route}: missing Cache-Control: no-store on /achuppori/{path}.')
            if route == 'public':
                edge_seen |= bool(re.search(r'^CF-Ray:', lines, re.I | re.M))
                cache = re.search(r'^CF-Cache-Status:\s*([^\s]+)', lines, re.I | re.M)
                if cache and cache[1].upper() not in {'BYPASS', 'DYNAMIC'}:
                    raise ValueError(f'Cloudflare returned {cache[1]} for /achuppori/{path}. Check the bypass rule.')
            return body

        for name in ('release-info.json', 'deployment.json'):
            if json.loads(fetch(name).read_bytes()) != json.loads((web / name).read_bytes()):
                raise ValueError(f'{route}: {name} differs from the staged release.')
        page = EntryPage()
        page.feed(fetch('').read_text(encoding='utf-8'))
        if page.base != '/achuppori/' or bootstrap not in page.scripts:
            raise ValueError(f'{route}: the page does not load the staged Flutter bootstrap.')
        downloads = ['downloads/achuppori.apk']
        if (web / 'downloads/achuppori-x86_64.apk').is_file():
            downloads.append('downloads/achuppori-x86_64.apk')
        for name in (bootstrap, assets + '/main.dart.js', *downloads):
            if digest(fetch(name)) != digest(web / name):
                raise ValueError(f'{route}: the served bytes differ for {name}.')
        health = json.loads(fetch('health').read_bytes())
        if not (health.get('environment') == 'production' and health.get('status') == 'healthy'
                and health.get('worker', {}).get('status') == 'healthy'):
            raise ValueError(f'{route}: production API and worker must both be healthy.')
        if json.loads(fetch('api/payments/capabilities').read_bytes()).get('paymentMode') != 'test':
            raise ValueError(f'{route}: Razorpay test mode is required.')
        if json.loads(fetch('api/downloads/availability').read_bytes()).get('available') is not True:
            raise ValueError(f'{route}: the API cannot see the signed APK.')
    print(f'{route}: {release} verified (web, APK, API, worker, test payment mode).')
    if route == 'public' and not edge_seen:
        print('No Cloudflare edge header on this route. If the hostname is proxied, also check from outside campus.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--web', required=True, type=Path)
    parser.add_argument('--release', required=True)
    parser.add_argument('--route', choices=('origin', 'public'), required=True)
    args = parser.parse_args()
    try:
        verify(args.web, args.release, args.route)
    except (ValueError, OSError, KeyError) as exc:
        print(f'Verification failed: {exc}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
