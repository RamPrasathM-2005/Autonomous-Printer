"""Smoke-test a release image with isolated temporary SQLite (no production secrets)."""
import argparse
import base64
import json
import subprocess
import time
import urllib.error
import urllib.request
import uuid


def docker(*args, check=True):
    return subprocess.run(['docker', *args], check=check, capture_output=True, text=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--image', default='achuppori-backend:release-001')
    args = parser.parse_args()
    name = 'achuppori-smoke-' + uuid.uuid4().hex[:12]
    try:
        docker('run', '-d', '--name', name, '--read-only', '--cap-drop=ALL',
               '--security-opt=no-new-privileges:true', '--user=10001:10001',
               '--tmpfs', '/tmp:rw,noexec,nosuid,size=256m',
               '-p', '127.0.0.1::8010',
               '-e', 'ENVIRONMENT=production',
               '-e', 'JWT_SECRET_KEY=isolated-smoke-secret-not-a-production-key-12345',
               '-e', 'DATABASE_URL=sqlite:////tmp/smoke.db',
               '-e', 'STORAGE_ROOT=/tmp/storage',
               '-e', 'ADMIN_EMAIL=smoke@example.com',
               '-e', 'ADMIN_PASSWORD=isolated-smoke-password-12345',
               args.image, 'python', '-c',
               "import os,json; from pathlib import Path; from cryptography.fernet import Fernet; "
               "p=Path('/tmp/otp-keys.json'); p.write_text(json.dumps({'active':'smoke','keys':{'smoke':"
               "{'encryption':Fernet.generate_key().decode(),'hmac':Fernet.generate_key().decode()}}})); "
               "p.chmod(0o600); os.environ['OTP_KEYRING_FILE']=str(p); "
               "os.execvp('python',['python','-m','uvicorn','app.main:app','--host','0.0.0.0','--port','8010'])")
        address = docker('port', name, '8010/tcp').stdout.strip()
        base = 'http://' + address
        for attempt in range(60):
            try:
                with urllib.request.urlopen(base + '/health', timeout=2) as response:
                    assert json.load(response)['environment'] == 'production'
                    break
            except (OSError, urllib.error.URLError):
                time.sleep(1)
        else:
            raise RuntimeError('Container did not become healthy: ' + docker('logs', name).stderr[-3000:])
        for path, expected in (('/docs', {404}), ('/api/admin/dashboard', {401, 403})):
            try:
                urllib.request.urlopen(base + path, timeout=5)
                raise AssertionError(f'{path} unexpectedly accessible')
            except urllib.error.HTTPError as exc:
                assert exc.code in expected, (path, exc.code)
        def post(path, data):
            request = urllib.request.Request(base + path, data=json.dumps(data).encode(),
                                             headers={'Content-Type': 'application/json'})
            with urllib.request.urlopen(request, timeout=10) as response:
                return json.load(response)

        tokens = post('/api/auth/admin/login', {'email': 'smoke@example.com',
                                               'password': 'isolated-smoke-password-12345'})
        def claims(token):
            segment = token.split('.')[1]
            return json.loads(base64.urlsafe_b64decode(segment + '=' * (-len(segment) % 4)))
        access = claims(tokens['access_token'])
        assert 0 < access['exp'] - time.time() <= 900
        assert 14380 < access['admin_session_exp'] - time.time() <= 14400
        renewed = post('/api/auth/refresh', {'refresh_token': tokens['refresh_token']})
        assert claims(renewed['access_token'])['admin_session_exp'] == access['admin_session_exp']
        request = urllib.request.Request(base + '/api/auth/admin/me',
                                         headers={'Authorization': 'Bearer ' + renewed['access_token']})
        with urllib.request.urlopen(request, timeout=10) as response:
            assert json.load(response)['role'] in ('ADMIN', 'SUPER_ADMIN')
        docker('exec', name, 'python', '-c',
               "import os; from pathlib import Path; assert os.getuid()==10001; assert not Path('/app/.env').exists(); from app.worker import run_once; run_once(); print('worker passed')")
        rejected = docker('exec', name, 'python', 'deployment_check.py', check=False)
        assert rejected.returncode != 0, 'Preflight accepted incomplete production settings'
        assert 'Configure:' in rejected.stderr, rejected.stderr
        print('PASS: production startup, non-root/read-only runtime, private docs, protected admin, four-hour admin session/refresh, worker pass, preflight rejection.')
        print('Isolated SQLite smoke only; college MySQL/Apache/providers/printer remain deployment checks.')
    finally:
        docker('rm', '-f', name, check=False)


if __name__ == '__main__':
    main()
