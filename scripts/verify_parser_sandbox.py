"""Linux-only acceptance probe using synthetic documents, without application data."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def main():
    if sys.platform != 'linux' or os.geteuid() == 0:
        raise SystemExit('Run with a non-root Linux Python environment containing the locked parser dependencies.')
    root = Path(__file__).resolve().parents[1]
    worker = root / 'backend/app/utils/document_inspector.py'
    runner = root / 'backend/app/utils/parser_sandbox.py'
    spec = importlib.util.spec_from_file_location('sandbox', runner)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    with tempfile.TemporaryDirectory(prefix='achuppori-isolation-check-') as directory:
        workspace = Path(directory)
        probe = """
import importlib.util, pathlib, socket, resource, sys
spec=importlib.util.spec_from_file_location('worker',sys.argv[1])
worker=importlib.util.module_from_spec(spec); spec.loader.exec_module(worker)
worker.restrict(pathlib.Path(sys.argv[2]))
for operation in (lambda: pathlib.Path('/etc/passwd').read_bytes(), lambda: socket.socket(),
                  lambda: pathlib.Path('/tmp/achuppori-outside-sandbox').write_text('forbidden')):
    try: operation()
    except PermissionError: pass
    else: raise AssertionError('Isolation boundary failed')
assert resource.getrlimit(resource.RLIMIT_CPU)[0] <= 20
assert resource.getrlimit(resource.RLIMIT_AS)[0] <= 768*1024*1024
assert resource.getrlimit(resource.RLIMIT_FSIZE)[0] <= 100*1024*1024
"""
        subprocess.run([sys.executable, '-I', '-c', probe, str(worker), directory], check=True, timeout=30)
        from pypdf import PdfWriter, PdfReader
        pdf = workspace / 'source.pdf'
        writer = PdfWriter()
        writer.add_blank_page(72, 144)
        writer.add_blank_page(144, 72)
        writer.write(pdf)
        assert module.run_parser({'operation': 'inspect', 'path': pdf, 'mime': 'application/pdf'})['pages'] == 2
        preview = workspace / 'preview.png'
        module.run_parser({'operation': 'preview', 'path': pdf, 'page': 1, 'dpi': 72}, preview)
        assert preview.read_bytes().startswith(b'\x89PNG')
        output = workspace / 'merged.pdf'
        assert module.run_parser({'operation': 'merge', 'items': [
            {'path': pdf, 'is_image': False, 'pages': [2, 1], 'copies': 2,
             'orientation': 'landscape', 'sides': 'two-sided-long-edge'}]}, output)['pages'] == 4
        assert len(PdfReader(output).pages) == 4
        assert module.run_parser({'operation': 'prepare', 'path': pdf,
                                  'settings': {'pageRange': 'even', 'orientation': 'portrait'}}, output)['pages'] == 1
        # Even a compromised worker cannot make its parent follow an output symlink.
        from unittest.mock import patch
        from types import SimpleNamespace
        secret = workspace / 'parent-only.txt'
        secret.write_text('must not be copied')
        def compromised(command, **kwargs):
            private = Path(command[-1]).parent
            (private / 'result.json').write_text('{"pages": 1}')
            (private / 'output.pdf').symlink_to(secret)
            return SimpleNamespace(returncode=0)
        with patch.object(module.subprocess, 'run', compromised):
            try:
                module.run_parser({'operation': 'inspect', 'path': pdf, 'mime': 'application/pdf'}, output)
            except ValueError:
                pass
            else:
                raise AssertionError('Worker output symlink was accepted')
    print(json.dumps({'isolation': 'passed', 'inspect_preview_merge_prepare': 'passed',
                      'kernel': os.uname().release, 'python': sys.version.split()[0]}))


if __name__ == '__main__':
    main()
