import json
from pathlib import Path
import pytest
from scripts import project


def test_local_environment_preserves_keys_and_scopes_cookies(tmp_path, monkeypatch):
    monkeypatch.setattr(Path, 'home', lambda: tmp_path)
    root = tmp_path / 'repo'
    (root / 'backend').mkdir(parents=True)
    (root / 'backend/.env').write_text('JWT_SECRET_KEY=local-test-secret\n')
    monkeypatch.setattr(project, 'ROOT', root)
    env = project.local_runtime_environment({'ENVIRONMENT': 'development'}, 3001)
    key = Path(env['OTP_KEYRING_FILE'])
    contents = key.read_bytes()
    assert not key.is_relative_to(root)
    assert env['ROOT_PATH'] == ''
    assert 'http://127.0.0.1:3001' in json.loads(env['ALLOWED_ORIGINS'])
    assert project.local_runtime_environment({}, 3002)['OTP_KEYRING_FILE'] == str(key)
    assert key.read_bytes() == contents


def test_local_launcher_rejects_production_and_missing_configured_key():
    with pytest.raises(RuntimeError, match='development'):
        project.local_runtime_environment({'ENVIRONMENT': 'production'}, 3000)
    with pytest.raises(RuntimeError, match='missing'):
        project.local_runtime_environment({'OTP_KEYRING_FILE': '/missing/otp.json'}, 3000)


def test_hot_frontend_proxy_keeps_api_and_assets_separate(monkeypatch):
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    from threading import Thread
    from urllib.request import urlopen
    from scripts import serve_frontend
    class Upstream(BaseHTTPRequestHandler):
        def do_GET(self):
            data = self.server.label
            self.send_response(200)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        def log_message(self, *args):
            pass
    servers = []
    try:
        for label in (b'backend', b'flutter'):
            server = ThreadingHTTPServer(('127.0.0.1', 0), Upstream)
            server.label = label
            Thread(target=server.serve_forever, daemon=True).start()
            servers.append(server)
        monkeypatch.setattr(serve_frontend, 'BACKEND_PROXY_PORT', servers[0].server_port)
        monkeypatch.setattr(serve_frontend, 'FRONTEND_DEV_PORT', servers[1].server_port)
        proxy = ThreadingHTTPServer(('127.0.0.1', 0), serve_frontend.Handler)
        Thread(target=proxy.serve_forever, daemon=True).start()
        servers.append(proxy)
        for path, expected in [('/api/orders', b'backend'), ('/health', b'backend'), ('/main.dart.js', b'flutter')]:
            with urlopen(f'http://127.0.0.1:{proxy.server_port}{path}', timeout=3) as response:
                assert response.read() == expected
    finally:
        for server in reversed(servers):
            server.shutdown()
            server.server_close()
