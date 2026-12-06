"""Exercise the Pi fallback and ensure it never runs a parser unconfined."""
import json
import os
import sys
import subprocess
from pathlib import Path
from unittest.mock import Mock
import pytest
from app.services import parser_sandbox as sandbox


def test_prepare_preserves_mixed_orientation_in_merged_order(tmp_path):
    from pypdf import PdfReader, PdfWriter
    from app.services.document_inspector import process

    source = tmp_path / "combined.pdf"
    output = tmp_path / "prepared.pdf"
    writer = PdfWriter()
    writer.add_blank_page(400, 600)
    writer.add_blank_page(600, 400)
    writer.add_blank_page(400, 600).rotate(90)
    writer.write(source)
    process({"operation": "prepare", "path": source, "output": output,
             "settings": {"orientation": "portrait", "items": [{"pages": 1}, {"pages": 2}]}})
    assert [page.rotation for page in PdfReader(output).pages] == [0, 0, 90]


def test_missing_both_sandboxes_fails_closed(monkeypatch, tmp_path):
    monkeypatch.setattr(sandbox, 'landlock_available', lambda: False)
    monkeypatch.setattr(sandbox.shutil, 'which', lambda _: None)
    with pytest.raises(ValueError, match='install bubblewrap'):
        sandbox.parser_command(tmp_path, tmp_path / 'request.json')


def test_fallback_mounts_only_runtime_and_workspace(monkeypatch, tmp_path):
    monkeypatch.setattr(sandbox, 'landlock_available', lambda: False)
    monkeypatch.setattr(sandbox.shutil, 'which', lambda _: '/usr/bin/bwrap')
    monkeypatch.setattr(os, 'getuid', lambda: 1000, raising=False)
    monkeypatch.setattr(os, 'getgid', lambda: 1000, raising=False)
    command = sandbox.parser_command(tmp_path, tmp_path / 'request.json')
    assert command[0] == '/usr/bin/bwrap'
    assert '--unshare-all' in command and '--clearenv' in command
    assert '--cap-drop' in command
    assert command[-1] == '--filesystem-isolated'
    writable = [command[i + 1] for i, arg in enumerate(command) if arg == '--bind']
    assert writable == [str(tmp_path)]
    assert '--ro-bind' in command
    assert str(Path(sandbox.__file__).parent.parent.parent / '.env') not in command


def test_supported_kernel_keeps_landlock_path(monkeypatch, tmp_path):
    monkeypatch.setattr(sandbox, 'landlock_available', lambda: True)
    command = sandbox.parser_command(tmp_path, tmp_path / 'request.json')
    assert command[0] == sys.executable
    assert '--filesystem-isolated' not in command


@pytest.mark.skipif(sys.platform != 'linux', reason='Linux namespace integration')
def test_bubblewrap_prepares_pdf_and_enforces_boundaries(monkeypatch, tmp_path):
    from pypdf import PdfWriter, PdfReader
    monkeypatch.setattr(sandbox, 'landlock_available', lambda: False)
    source = tmp_path / 'input.pdf'
    writer = PdfWriter()
    for _ in range(3):
        writer.add_blank_page(width=595, height=842)
    writer.write(source)
    out = tmp_path / 'prepared.pdf'
    result = sandbox.run_parser({'operation': 'prepare', 'path': source,
                                 'settings': {'pageRange': '1-2', 'orientation': 'portrait'}}, out)
    assert result['pages'] == 2
    assert len(PdfReader(out).pages) == 2
    # Probe the same command and restrictions in a disposable worker.
    probe = tmp_path / 'probe.py'
    inspector = Path(sandbox.__file__).with_name('document_inspector.py')
    probe.write_text(inspector.read_text().split("if __name__ == '__main__':")[0] + """
from pathlib import Path
import socket
restrict(Path(sys.argv[1]).parent, filesystem_isolated=True)
assert not Path('/etc/passwd').exists()
try:
    socket.socket()
except PermissionError:
    pass
else:
    raise AssertionError('network syscall allowed')
try:
    Path(sys.prefix, 'outside-write-test').write_text('forbidden')
except OSError:
    pass
else:
    raise AssertionError('runtime writable')
""")
    command = sandbox.parser_command(tmp_path, tmp_path / 'request.json')
    command[command.index('/document_inspector.py') - 1] = str(probe)
    completed = subprocess.run(command, capture_output=True, text=True, timeout=30)
    assert completed.returncode == 0, completed.stderr
