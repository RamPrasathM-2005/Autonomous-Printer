"""Portable setup, cached web builds and supervised local services."""
import argparse
import hashlib
import json
import os
import secrets
from pathlib import Path
import shutil
import signal
import socket
import subprocess
import sys
import time
from urllib.request import urlopen
# Also support `python scripts/project.py setup` from the launcher wrappers.
if __package__ in (None, ''):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from scripts.process_utils import stop_process

ROOT = Path(__file__).resolve().parents[1]
FRONTEND = ROOT / "frontend"
RUNTIME = ROOT / ".runtime"
PYTHON = ROOT / ".venv" / ("Scripts/python.exe" if os.name == "nt" else "bin/python")
STAMP = FRONTEND / "build/web/.source-fingerprint"


def flutter():
    executable = shutil.which("flutter")
    if not executable:
        raise RuntimeError("Install Flutter 3.47.5 and add its bin directory to PATH.")
    return executable


def run(args, cwd=ROOT):
    subprocess.run([str(arg) for arg in args], cwd=cwd, check=True)


def fingerprint():
    digest = hashlib.sha256()
    paths = [FRONTEND / "pubspec.yaml", FRONTEND / "pubspec.lock"]
    for directory in ("lib", "web", "assets"):
        paths.extend(p for p in (FRONTEND / directory).rglob("*") if p.is_file())
    for path in sorted(paths):
        digest.update(path.relative_to(FRONTEND).as_posix().encode())
        digest.update(path.read_bytes().replace(b"\r\n", b"\n"))
    digest.update(subprocess.check_output([flutter(), "--version", "--machine"]))
    return digest.hexdigest()


def build(force=False):
    def publish_config():
        (STAMP.parent / "env.json").write_text(json.dumps({"BACKEND_URL": ""}))
        index_file = STAMP.parent / "index.html"
        if index_file.exists():
            content = index_file.read_text(encoding="utf-8")
            if '<base href="/achuppori/">' in content:
                index_file.write_text(content.replace('<base href="/achuppori/">', '<base href="/">'), encoding="utf-8")

    current = fingerprint()
    if not force and STAMP.exists() and STAMP.read_text() == current and (STAMP.parent / "main.dart.js").exists():
        print("Web build is current.", flush=True)
        publish_config()
        return
    run([flutter(), "pub", "get", "--enforce-lockfile"], FRONTEND)
    run([flutter(), "build", "web", "--release", "--base-href=/", "--no-web-resources-cdn", "--no-wasm-dry-run"], FRONTEND)
    STAMP.write_text(fingerprint())
    publish_config()


def setup(with_agent=True):
    if sys.version_info < (3, 12):
        raise RuntimeError("Python 3.12 or newer is required.")
    if not PYTHON.exists():
        run([sys.executable, "-m", "venv", ROOT / ".venv"])
    run([PYTHON, "-m", "pip", "install", "-r", ROOT / "backend/requirements.txt"])
    if with_agent:
        run([PYTHON, "-m", "pip", "install", "-r", ROOT / "print-agent/requirements.txt"])
    # Never overwrite a configured installation.
    created = []
    device_token = secrets.token_urlsafe(32)
    for folder in (("backend", "print-agent", "frontend") if with_agent else ("backend", "frontend")):
        target = ROOT / folder / ".env"
        if not target.exists():
            example = target.parent / ".env.example"
            if example.exists():
                text = example.read_text()
                if folder == "backend":
                    local = {'ENVIRONMENT': 'development', 'ROOT_PATH': '',
                             'DATABASE_URL': 'sqlite:///./print_platform.db',
                             'STORAGE_ROOT': './storage', 'JWT_SECRET_KEY': secrets.token_urlsafe(48)}
                    text = '\n'.join(key + '=' + local[key] if (key := line.split('=', 1)[0]) in local
                                     else line for line in text.splitlines()) + '\n'

                if folder == "print-agent":
                    text = text.replace("/var/lib/printplatform/storage", "./storage")
                    text = text.replace("CHANGE_ME_AGENT_DEVICE_TOKEN", device_token)
                target.write_text(text)
                created.append(folder)
                print(f"Created {folder}/.env for local development.")
    run([flutter(), "pub", "get", "--enforce-lockfile"], FRONTEND)
    print("Setup complete. Configure backend/.env, seed the administrator, then register departments/stations/printers in admin. Local simulation requires MOCK_CUPS=true explicitly.")


def sync_dependencies(with_agent=True):
    backend_req = ROOT / "backend" / "requirements.txt"
    stamp_file = RUNTIME / ".requirements-fingerprint"
    parts = []
    agent_req = ROOT / "print-agent/requirements.txt"
    for path in ([backend_req, agent_req] if with_agent else [backend_req]):
        if path.exists():
            parts.append(hashlib.sha256(path.read_bytes()).hexdigest().upper())
    current_hash = "".join(parts)
    if stamp_file.exists() and stamp_file.read_text().strip().upper() == current_hash:
        return
    print("Synchronizing Python dependencies...", flush=True)
    cmd = [PYTHON, "-m", "pip", "install"]
    if backend_req.exists():
        cmd.extend(["-r", backend_req])
    if with_agent:
        cmd.extend(["-r", agent_req])
    cmd.append("--quiet")
    run(cmd)
    RUNTIME.mkdir(exist_ok=True)
    stamp_file.write_text(current_hash)


def find_available_port(start_port=3000, max_attempts=10, host="127.0.0.1"):
    for p in range(start_port, start_port + max_attempts):
        with socket.socket() as sock:
            try:
                sock.bind((host, p))
            except OSError:
                continue
            return p
    raise RuntimeError(f"No bindable port in {start_port}-{start_port + max_attempts - 1}.")


def local_runtime_environment(values, frontend_port):
    if values.get('ENVIRONMENT', '').lower() in {'production', 'prod'}:
        raise RuntimeError('Local launcher requires ENVIRONMENT=development. Use the deployment scripts for production.')
    key_file = values.get('OTP_KEYRING_FILE')
    if not key_file:
        from scripts.initialize_security_keys import initialize
        identity = hashlib.sha256(str(ROOT).encode()).hexdigest()[:16]
        private = Path.home() / '.achuppori' / identity
        key = private / 'otp-keys.json'
        if not key.exists():
            initialize(private, ROOT / 'backend/.env')
        key_file = str(key)
    if not Path(key_file).is_file():
        raise RuntimeError('Configured OTP keyring file is missing. Restore it before starting the application.')
    return {'OTP_KEYRING_FILE': str(Path(key_file).resolve()), 'ROOT_PATH': '',
            'ALLOWED_ORIGINS': json.dumps([f'http://127.0.0.1:{frontend_port}', f'http://localhost:{frontend_port}'])}


def serve(hot=False, force=False, with_agent=True, server=False, port=None):
    if not PYTHON.exists():
        raise RuntimeError("Run python scripts/project.py setup first.")
    sync_dependencies(with_agent)
    from dotenv import dotenv_values
    agent_values = {**dotenv_values(ROOT / "print-agent/.env"), **os.environ}
    backend_values = {**dotenv_values(ROOT / "backend/.env"), **os.environ}
    agent_port = int(agent_values.get("PORT") or 5001)
    if with_agent and agent_values.get('MOCK_CUPS', 'false').lower() in {'true', '1', 'yes'}:
        if (backend_values.get('ENVIRONMENT', '').lower() in {'production', 'prod'} or
                backend_values.get('RAZORPAY_KEY_ID', '').startswith('rzp_live_')):
            raise RuntimeError('Local simulation requires development mode and Razorpay test keys, never live payments.')

    frontend_port = port or int(os.environ.get("FRONTEND_PORT", 0))
    if frontend_port:
        # Match the frontend's LAN listener, and fail before an expensive build.
        try:
            with socket.socket() as sock:
                sock.bind(("0.0.0.0", frontend_port))
        except OSError as error:
            raise RuntimeError(
                f"Frontend port {frontend_port} is occupied or blocked by Windows. "
                "Choose another --port, or unset FRONTEND_PORT and omit --port "
                "to select an available port automatically."
            ) from error
    else:
        # Windows can reserve whole port ranges, including 3000-3009.
        frontend_port = find_available_port(3000, 1000, host="0.0.0.0")
        if frontend_port != 3000:
            print(f"Port 3000 unavailable; local frontend uses {frontend_port}.", flush=True)
    os.environ["FRONTEND_PORT"] = str(frontend_port)
    local_env = local_runtime_environment(backend_values, frontend_port)

    backend_port = find_available_port(8000, 1000)
    dev_port = find_available_port(39000) if hot else None
    if backend_port != 8000:
        print(f"Port 8000 unavailable; local backend uses {backend_port}.")
    ports_to_check = (backend_port, frontend_port) if not with_agent else (backend_port, agent_port, frontend_port)
    for p in ports_to_check:
        with socket.socket() as sock:
            if sock.connect_ex(("127.0.0.1", p)) == 0:
                raise RuntimeError(f"Port {p} is occupied. Stop its service first.")

    db_url = backend_values.get("DATABASE_URL", "")
    if ("127.0.0.1:3306" in db_url or "localhost:3306" in db_url) and not os.environ.get("PYTEST_CURRENT_TEST"):
        with socket.socket() as sock:
            if sock.connect_ex(("127.0.0.1", 3306)) != 0:
                raise RuntimeError(
                    "Cannot connect to MySQL database on 127.0.0.1:3306. "
                    "The MySQL80 service is stopped. Please start MySQL (e.g., run 'net start MySQL80' as Administrator or via Services) and try again."
                )
    if hot:
        run([flutter(), "pub", "get", "--enforce-lockfile"], FRONTEND)
    else:
        build(force)
    RUNTIME.mkdir(exist_ok=True)
    children = []
    logs = []

    def stop(*_):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, stop)

    def start(name, cwd, args, health=None, timeout=45):
        output = (RUNTIME / f"{name}.out.log").open("w")
        logs.append(output)
        child_env = os.environ.copy()
        if name in ('backend', 'reconciliation'):
            child_env.update(local_env)
        if name == "frontend":
            child_env["BACKEND_PROXY_PORT"] = str(backend_port)
            if dev_port:
                child_env['FRONTEND_DEV_PORT'] = str(dev_port)
        if name == "agent":
            child_env["BACKEND_URL"] = f"http://127.0.0.1:{backend_port}/api"
        process = subprocess.Popen([str(PYTHON), "-u", *args], executable=str(PYTHON), cwd=cwd,
                                   stdout=output, stderr=subprocess.STDOUT, env=child_env)
        children.append(process)
        if not health:
            return
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if process.poll() is not None:
                raise RuntimeError(f"{name} exited. See .runtime/{name}.out.log.")
            try:
                with urlopen(health, timeout=2) as response:
                    if response.status == 200:
                        return
            except (OSError, TimeoutError):
                time.sleep(0.5)
        raise RuntimeError(f"{name} is unhealthy. See .runtime/{name}.out.log.")

    try:
        start("backend", ROOT / "backend", ["-m", "uvicorn", "app.main:app", "--host", "127.0.0.1", "--port", str(backend_port), "--reload", "--no-proxy-headers"], f"http://127.0.0.1:{backend_port}/health")
        start("reconciliation", ROOT / "backend", ["-m", "app.worker"])
        if with_agent:
            start("agent", ROOT / "print-agent", ["-m", "app.main"], f"http://127.0.0.1:{agent_port}/health")
        if hot:
            start('flutter-dev', ROOT, ['scripts/flutter_hot_watcher.py', '--serve', '--port', str(dev_port)],
                  f'http://127.0.0.1:{dev_port}/', 180)
        start("frontend", ROOT, ["scripts/serve_frontend.py", "--port", str(frontend_port)], f"http://127.0.0.1:{frontend_port}/")
        active_services = ["backend", "reconciliation", "frontend"]
        if with_agent:
            active_services.insert(2, "agent")
            print(f"App: http://127.0.0.1:{frontend_port}/ | Keypad: http://127.0.0.1:{agent_port}/kiosk", flush=True)
        else:
            print(f"App: http://127.0.0.1:{frontend_port}/ (Print Agent running on external Raspberry Pi)", flush=True)
        if hot:
            active_services.insert(-1, 'flutter-dev')
        print("Logs: .runtime/ | Ctrl+C to stop", flush=True)
        while True:
            for child, name in zip(children, active_services):
                if child.poll() is not None:
                    raise RuntimeError(f"Service '{name}' exited with code {child.poll()}. See .runtime/{name}.out.log.")
            time.sleep(1)
    except KeyboardInterrupt:
        pass
    finally:
        for child in reversed(children):
            stop_process(child)
        for log in logs:
            log.close()


def main(server=False):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", nargs="?", default="run", choices=["setup", "build", "run"])
    parser.add_argument("--build", action="store_true", help="Force rebuilding the web bundle")
    parser.add_argument("--hot", action="store_true")
    parser.add_argument("--no-agent", action="store_true", help="Do not run local print agent (use when agent runs on external Raspberry Pi)")
    parser.add_argument("--port", type=int, default=int(os.environ.get("FRONTEND_PORT", 0)), help="Port for the frontend web server (default: 3000 or auto-fallback)")
    args = parser.parse_args()
    if args.command != "setup" and PYTHON.exists() and Path(sys.executable).resolve() != PYTHON.resolve():
        entry = ROOT / ("run-server.py" if server else "run-local.py")
        raise SystemExit(subprocess.call([str(PYTHON), str(entry), *sys.argv[1:]]))
    if args.command == "setup":
        setup(with_agent=not server and not args.no_agent)
    elif args.command == "build":
        build(args.build)
    else:
        serve(hot=args.hot, force=args.build, with_agent=not server and not args.no_agent, server=server, port=args.port)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError) as error:
        print(f"Error: {error}", file=sys.stderr)
        sys.exit(1)
