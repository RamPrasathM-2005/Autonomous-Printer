"""Ensure packaging never carries development secrets or persistent data."""
import importlib.util
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    'package_deployment', Path(__file__).resolve().parents[1] / 'package_deployment.py')
packager = importlib.util.module_from_spec(spec)
spec.loader.exec_module(packager)


class DeploymentPackageTests(unittest.TestCase):
    def test_copy_excludes_private_files_and_preserves_template(self):
        with tempfile.TemporaryDirectory() as folder:
            source, target = Path(folder) / 'source', Path(folder) / 'target'
            for name in ('app/main.py', '.env', '.env.production', 'backend.env',
                         'backend.env.example', 'storage/private.pdf', 'state/jobs.json',
                         'logs/request.log', 'venv/credentials.txt', 'app/local.db',
                         'app/__pycache__/main.pyc', 'scripts/install.sh', 'deploy/docker/achuppori'):
                path = source / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b'example\r\n')
            packager.copy_tree(source, target)
            result = {p.relative_to(target).as_posix() for p in target.rglob('*') if p.is_file()}
            self.assertEqual(result, {'app/main.py', 'backend.env.example', 'scripts/install.sh', 'deploy/docker/achuppori'})
            self.assertEqual((target / 'scripts/install.sh').read_bytes(), b'example\n')
            self.assertEqual((target / 'deploy/docker/achuppori').read_bytes(), b'example\n')


if __name__ == '__main__':
    unittest.main()
