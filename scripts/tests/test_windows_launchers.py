"""Exercise cmd.exe control flow without starting application services."""
import os
from pathlib import Path
import subprocess
import sys
import pytest

pytestmark = pytest.mark.skipif(os.name != 'nt', reason='Windows batch launchers')
ROOT = Path(__file__).resolve().parents[2]


@pytest.mark.parametrize('launcher,args,expected', [
    ('start.bat', [], 'run-local.py'),
    ('start.bat', ['--no-agent'], 'run-server.py'),
    ('start.bat', ['--no-agent.'], 'run-server.py'),
    ('start.bat', ['server', '--hot', '--port', '3002'], 'run-server.py'),
    ('start_all.bat', [], 'run-local.py'),
    ('start_without_agent.bat', ['--build'], 'run-server.py'),
])
def test_batch_selects_exactly_one_runner_and_preserves_exit(tmp_path, launcher, args, expected):
    for name in ('start.bat', 'start_all.bat', 'start_without_agent.bat'):
        source = (ROOT / name).read_text().replace('.venv\\Scripts\\python.exe', sys.executable)
        (tmp_path / name).write_text(source)
    for name in ('run-local.py', 'run-server.py'):
        (tmp_path / name).write_text(
            'import sys\nfrom pathlib import Path\n'
            'with Path("calls.txt").open("a") as out: out.write(Path(__file__).name+" "+" ".join(sys.argv[1:])+"\\n")\n'
            'sys.exit(23)\n')
    result = subprocess.run(['cmd.exe', '/d', '/c', launcher, *args], cwd=tmp_path,
                            capture_output=True, text=True, timeout=15)
    assert result.returncode == 23, result.stdout + result.stderr
    calls = (tmp_path / 'calls.txt').read_text().splitlines()
    assert len(calls) == 1
    assert calls[0].startswith(expected + ' run')
    assert '--no-agent' not in calls[0]
    for option in ('--hot', '--build', '3002'):
        if option in args:
            assert option in calls[0]
