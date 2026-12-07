import json
from pathlib import Path
import runpy
import sys
from unittest.mock import Mock
import pytest
from scripts import project


def test_port_selection_skips_windows_reserved_range_on_listener_host(monkeypatch):
    sock = Mock()
    sock.__enter__ = Mock(return_value=sock)
    sock.__exit__ = Mock(return_value=False)
    sock.bind.side_effect = [PermissionError(10013, 'Reserved port')] * 58 + [None]
    monkeypatch.setattr(project.socket, 'socket', Mock(return_value=sock))

    assert project.find_available_port(3000, 1000, host='0.0.0.0') == 3058
    assert all(call.args[0][0] == '0.0.0.0' for call in sock.bind.call_args_list)


def test_explicit_blocked_frontend_port_fails_before_build(monkeypatch):
    monkeypatch.setattr(project, 'PYTHON', Path(sys.executable))
    monkeypatch.setattr(project, 'sync_dependencies', Mock())
    sock = Mock()
    sock.__enter__ = Mock(return_value=sock)
    sock.__exit__ = Mock(return_value=False)
    sock.bind.side_effect = PermissionError(10013, 'Reserved port')
    monkeypatch.setattr(project.socket, 'socket', Mock(return_value=sock))
    build = Mock()
    monkeypatch.setattr(project, 'build', build)

    with pytest.raises(RuntimeError, match='Frontend port 3000.*blocked'):
        project.serve(port=3000, with_agent=False)
    build.assert_not_called()


@pytest.mark.parametrize("entry,args,server,with_agent", [
    ("run-local.py", [], False, True),
    ("run-local.py", ["run", "--no-agent"], False, False),
    ("run-server.py", ["run"], True, False),
])
def test_launcher_starts_requested_services(monkeypatch, entry, args, server, with_agent):
    # Run the actual entry point and parser, stopping at the service boundary.
    monkeypatch.setattr(project, "PYTHON", Path(sys.executable))
    monkeypatch.setattr(sys, "argv", [entry, *args, "--port", "3002", "--hot", "--build"])
    serve = Mock()
    monkeypatch.setattr(project, "serve", serve)
    runpy.run_path(str(project.ROOT / entry), run_name="__main__")
    serve.assert_called_once_with(hot=True, force=True, with_agent=with_agent, server=server, port=3002)


def test_launcher_forwards_arguments_and_exit_status_to_project_python(monkeypatch):
    entry = project.ROOT / "run-server.py"
    monkeypatch.setattr(project, "PYTHON", Path(sys.executable))
    monkeypatch.setattr(sys, "executable", "other-python")
    monkeypatch.setattr(sys, "argv", [str(entry), "run", "--port", "3002"])
    launch = Mock(return_value=23)
    monkeypatch.setattr(project.subprocess, "call", launch)
    with pytest.raises(SystemExit) as result:
        runpy.run_path(str(entry), run_name="__main__")
    assert result.value.code == 23
    launch.assert_called_once_with([str(project.PYTHON), str(entry), "run", "--port", "3002"])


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
