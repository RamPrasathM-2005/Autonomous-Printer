"""Smoke-test a release image with isolated temporary SQLite (no production secrets)."""
import argparse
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
               '-e', 'OTP_KEYRING_FILE=/tmp/otp-keys.json',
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
                with urllib.request.urlopen(base + '/health/live', timeout=2) as response:
                    assert json.load(response)['status'] == 'alive'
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
        # Readiness deliberately fails until the reconciliation worker has made
        # progress. Exercise both states with the exact image under test.
        try:
            urllib.request.urlopen(base + '/health', timeout=5)
            raise AssertionError('Production readiness accepted a missing worker')
        except urllib.error.HTTPError as exc:
            assert exc.code == 503
        docker('exec', name, 'python', '-c',
               "import os; from pathlib import Path; assert os.getuid()==10001; "
               "assert not Path('/app/.env').exists(); from app.worker import run_once; "
               "assert run_once(); print('worker passed')")
        with urllib.request.urlopen(base + '/health', timeout=5) as response:
            ready = json.load(response)
            assert ready['environment'] == 'production' and ready['worker']['status'] == 'healthy'

        def post(path, data, headers=None):
            request = urllib.request.Request(base + path, data=json.dumps(data).encode(),
                                             headers={'Content-Type': 'application/json', **(headers or {})})
            with urllib.request.urlopen(request, timeout=10) as response:
                return json.load(response)

        try:
            post('/api/auth/admin/login', {'email': 'smoke@example.com',
                                           'password': 'isolated-smoke-password-12345'})
            raise AssertionError('Production staff login accepted missing Access configuration')
        except urllib.error.HTTPError as exc:
            assert exc.code == 503
            assert json.load(exc)['error'] == 'STAFF_SIGN_IN_UNAVAILABLE'
        try:
            post('/api/agent/heartbeat', {}, {'X-Print-Simulation': 'true'})
            raise AssertionError('Production accepted a simulated agent')
        except urllib.error.HTTPError as exc:
            assert exc.code == 403
            assert json.load(exc)['error'] == 'SIMULATION_FORBIDDEN'
        docker('exec', name, 'python', '-m', 'app.utils.parser_selftest')
        rejected = docker('exec', name, 'python', 'deployment_check.py', check=False)
        assert rejected.returncode != 0, 'Preflight accepted incomplete production settings'
        assert 'Configure:' in rejected.stderr, rejected.stderr
        print('PASS: production startup, non-root/read-only runtime, private docs, staff Access enforcement, '
              'simulation rejection, worker readiness, Linux PDF sandbox, preflight rejection.')
        print('Isolated SQLite smoke only; college MySQL/Apache/providers/printer remain deployment checks.')
    finally:
        docker('rm', '-f', name, check=False)


if __name__ == '__main__':
    main()
