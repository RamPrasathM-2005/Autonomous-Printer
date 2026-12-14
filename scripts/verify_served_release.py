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


def verify(web, release, route, payment_mode='test'):
    marker = json.loads((web / 'deployment.json').read_bytes())
    assets = marker['asset_directory']
    if marker['release'] != release or not re.fullmatch(r'flutter-assets-[0-9a-f]{20}', assets):
        raise ValueError('The staged release marker does not identify the requested release.')
    bootstrap = assets + '/flutter_bootstrap.js'
    edge_seen = False
    with tempfile.TemporaryDirectory() as tmp:
        body, headers = Path(tmp) / 'body', Path(tmp) / 'headers'

        def fetch(path, versioned=False, allow_edge_cache=False):
            # versioned: a content-hashed URL, where long-lived caching is safe.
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
            policy = r'\b(no-store|immutable)\b' if versioned else r'\bno-store\b'
            if not re.search(r'^Cache-Control:.*' + policy, lines, re.I | re.M):
                raise ValueError(f'{route}: unexpected Cache-Control on /achuppori/{path}.')
            if route == 'public':
                edge_seen |= bool(re.search(r'^CF-Ray:', lines, re.I | re.M))
                cache = re.search(r'^CF-Cache-Status:\s*([^\s]+)', lines, re.I | re.M)
                if (cache and cache[1].upper() not in {'BYPASS', 'DYNAMIC'}
                        and not versioned and not allow_edge_cache):
                    raise ValueError(f'Cloudflare returned {cache[1]} for /achuppori/{path}. Check the bypass rule.')
            return body

        for name in ('release-info.json', 'deployment.json'):
            if json.loads(fetch(name).read_bytes()) != json.loads((web / name).read_bytes()):
                raise ValueError(f'{route}: {name} differs from the staged release.')
        def loads_bootstrap(path):
            page = EntryPage()
            page.feed(fetch(path, allow_edge_cache=True).read_text(encoding='utf-8'))
            return page.base == '/achuppori/' and bootstrap in page.scripts

        # Stale pages redirect to ?v=<asset directory>, so that URL must be current.
        if not loads_bootstrap('?v=' + assets):
            raise ValueError(f'{route}: /achuppori/?v={assets} does not load the staged Flutter bootstrap.')
        if not loads_bootstrap(''):
            if route == 'origin':
                raise ValueError('origin: the page does not load the staged Flutter bootstrap.')
            print('WARNING: Cloudflare still holds an old /achuppori/ page. Browsers move to the '
                  'new build through ?v= automatically until that copy expires.')
        for name in (bootstrap, assets + '/main.dart.js'):
            if digest(fetch(name, versioned=True)) != digest(web / name):
                raise ValueError(f'{route}: the served bytes differ for {name}.')
        # The app links to the APK with ?v=<release>, a new CDN cache key per release.
        # A first install has no APK until `achuppori apk` publishes one.
        downloads = [name for name in ('downloads/achuppori.apk', 'downloads/achuppori-x86_64.apk')
                     if (web / name).is_file()]
        for name in downloads:
            if digest(fetch(f'{name}?v={release}')) != digest(web / name):
                raise ValueError(f'{route}: the served bytes differ for {name}.')
        health = json.loads(fetch('health').read_bytes())
        if not (health.get('environment') == 'production' and health.get('status') == 'healthy'
                and health.get('worker', {}).get('status') == 'healthy'):
            raise ValueError(f'{route}: production API and worker must both be healthy.')
        if json.loads(fetch('api/payments/capabilities').read_bytes()).get('paymentMode') != payment_mode:
            raise ValueError(f'{route}: Razorpay {payment_mode} mode is required.')
        if downloads and json.loads(fetch('api/downloads/availability').read_bytes()).get('available') is not True:
            raise ValueError(f'{route}: the API cannot see the signed APK.')
    print(f'{route}: {release} verified (web, APK, API, worker, {payment_mode} payment mode).')
    if route == 'public' and not edge_seen:
        print('No Cloudflare edge header on this route. If the hostname is proxied, also check from outside campus.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--web', required=True, type=Path)
    parser.add_argument('--release', required=True)
    parser.add_argument('--route', choices=('origin', 'public'), required=True)
    parser.add_argument('--payment-mode', choices=('test', 'live'), required=True)
    args = parser.parse_args()
    try:
        verify(args.web, args.release, args.route, args.payment_mode)
    except (ValueError, OSError, KeyError) as exc:
        print(f'Verification failed: {exc}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
