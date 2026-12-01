"""Disposable parser launcher with a private workspace and a bounded result channel."""
import json
import os
import shutil
import subprocess
import sys
import stat
import tempfile
import threading
from functools import lru_cache
from pathlib import Path

_slots = threading.BoundedSemaphore(2)
MAX_OUTPUT = 100 * 1024 * 1024


@lru_cache(maxsize=1)
def landlock_available():
    if sys.platform != 'linux':
        return True  # Windows development path retains its existing behavior.
    import ctypes
    import platform
    if platform.machine().lower() not in ('aarch64', 'arm64', 'x86_64'):
        return False
    libc = ctypes.CDLL(None, use_errno=True)
    return libc.syscall(ctypes.c_long(444), ctypes.c_void_p(0),
                        ctypes.c_size_t(0), ctypes.c_uint(1)) >= 1


def parser_command(workspace, manifest):
    worker = Path(__file__).with_name('document_inspector.py').resolve()
    command = [sys.executable, '-I', str(worker), str(manifest)]
    if landlock_available():
        return command
    bwrap = shutil.which('bwrap')
    if not bwrap:
        raise ValueError('Document sandbox unavailable: install bubblewrap and libseccomp2 on the Pi.')
    # Empty filesystem, private network/process namespaces, no project credentials.
    args = [bwrap, '--unshare-all', '--die-with-parent', '--new-session',
            '--uid', str(os.getuid()), '--gid', str(os.getgid()), '--cap-drop', 'ALL']
    roots = {Path('/usr'), Path('/lib'), Path('/lib64'),
             Path(sys.prefix), Path(sys.prefix).resolve(), Path(sys.base_prefix).resolve()}
    for root in sorted(roots, key=lambda path: (len(path.parts), str(path))):
        if root.exists():
            args += ['--ro-bind', str(root), str(root)]
    for path in ('/etc/ld.so.cache', '/etc/fonts'):
        if Path(path).exists():
            args += ['--ro-bind', path, path]
    args += ['--ro-bind', str(worker), '/document_inspector.py',
             '--bind', str(workspace), str(workspace),
             '--proc', '/proc', '--dev', '/dev', '--tmpfs', '/run',
             '--chdir', str(workspace), '--clearenv',
             '--setenv', 'LANG', 'C.UTF-8', '--setenv', 'PATH', '/usr/bin:/bin',
             '--', sys.executable, '-I', '/document_inspector.py', str(manifest),
             '--filesystem-isolated']
    return args


def run_parser(payload, output=None):
    if not _slots.acquire(blocking=False):
        raise ValueError('Document processors are busy.')
    try:
        with tempfile.TemporaryDirectory(prefix='achuppori-parser-') as folder:
            workspace = Path(folder)
            staged_bytes = 0
            def stage(value):
                nonlocal staged_bytes
                if isinstance(value, Path):
                    staged_bytes += value.stat().st_size
                    if staged_bytes > MAX_OUTPUT:
                        raise ValueError("Combined document inputs exceed the 100 MB processing limit.")
                    target = workspace / ('input_' + str(len(list(workspace.iterdir()))) + value.suffix)
                    shutil.copyfile(value, target)
                    return str(target)
                if isinstance(value, dict):
                    return {k: stage(v) for k, v in value.items()}
                if isinstance(value, list):
                    return [stage(v) for v in value]
                return value
            request = stage(payload)
            request['output'] = str(workspace / 'output.pdf')
            manifest = workspace / 'request.json'
            manifest.write_text(json.dumps(request), encoding='utf-8')
            env = {k: v for k, v in os.environ.items() if k.upper() in {'SYSTEMROOT', 'PATH', 'TEMP', 'TMP', 'LANG'}}
            try:
                result = subprocess.run(parser_command(workspace, manifest), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                    timeout=30, env=env)
            except subprocess.TimeoutExpired:
                raise ValueError("Document processing timed out.")
            response = workspace / 'result.json'
            if (result.returncode or not response.exists() or response.is_symlink()
                    or not stat.S_ISREG(response.lstat().st_mode) or response.lstat().st_nlink != 1
                    or response.stat().st_size > 4096):
                detail = 'Document processing failed or exceeded its limits.'
                if response.is_file() and not response.is_symlink() and response.stat().st_size <= 4096:
                    error = json.loads(response.read_text()).get('error')
                    if error in ('SANDBOX_UNAVAILABLE', 'DEPENDENCY_MISSING', 'DOCUMENT_INVALID'):
                        detail += ' Diagnostic: ' + error
                raise ValueError(detail)
            data = json.loads(response.read_text())
            if output is not None:
                produced = workspace / 'output.pdf'
                if (not produced.is_file() or produced.is_symlink()
                        or produced.lstat().st_nlink != 1 or produced.stat().st_size > MAX_OUTPUT):
                    raise ValueError('Document output exceeds its limit.')
                shutil.copyfile(produced, output)
            return data
    finally:
        _slots.release()
