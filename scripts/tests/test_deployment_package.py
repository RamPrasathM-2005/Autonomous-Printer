"""Ensure packaging never carries development secrets or persistent data."""
import argparse
import importlib.util
import tempfile
import unittest
import zipfile
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    'package_deployment', Path(__file__).resolve().parents[1] / 'package_deployment.py')
packager = importlib.util.module_from_spec(spec)
spec.loader.exec_module(packager)


class DeploymentPackageTests(unittest.TestCase):
    def test_web_copy_skips_hidden_components_only_in_build(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / '.build'
            for name in ('.last_build_id', '.env', 'assets/.cache/data', 'assets/.env.example', 'assets/icon.png'):
                path = source / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b'test')
            stage = root / 'stage'
            packager.copy_tree(source, stage / 'web', skip_hidden=True)
            for name in ('web/env.json', 'backend/main.py', 'print-agent/.env.example'):
                path = stage / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b'test')
            archive = root / 'release.zip'
            packager.write_release_zip(stage, archive)
            with zipfile.ZipFile(archive) as z:
                self.assertCountEqual(z.namelist(), [
                    'web/assets/icon.png', 'web/env.json', 'backend/main.py', 'print-agent/.env.example'])

    def test_sensitive_staged_files_never_publish_archive(self):
        for name in ('.env', '.git/HEAD', 'backend.env', 'dump.SQL.gz', 'data.db', 'a.pem',
                     'a.KEY', 'server.py', 'data.sqlite3', 'config.bak', 'debug.log'):
            with self.subTest(name=name), tempfile.TemporaryDirectory() as folder:
                root = Path(folder)
                path = root / 'stage/web/flutter-assets-test/assets' / name
                path.parent.mkdir(parents=True)
                path.write_bytes(b'test')
                with self.assertRaisesRegex(ValueError, 'Sensitive file'):
                    packager.write_release_zip(root / 'stage', root / 'release.zip')
                self.assertEqual(list(root.iterdir()), [root / 'stage'])

    def test_apk_size_limit_uses_decimal_megabytes(self):
        with tempfile.TemporaryDirectory() as folder:
            apk = Path(folder) / 'achuppori.apk'
            for size in (0, 25_000_000, 25_000_001):
                with self.subTest(size=size):
                    with apk.open('wb') as stream:
                        stream.truncate(size)
                    if size == 25_000_000:
                        self.assertEqual(packager.release_apk(str(apk)), apk)
                    else:
                        with self.assertRaises(argparse.ArgumentTypeError):
                            packager.release_apk(str(apk))

    def test_versioned_assets_include_bootstrap_engine_and_pdf_worker(self):
        with tempfile.TemporaryDirectory() as folder:
            web = Path(folder)
            content = {
                'index.html': '<base href="/achuppori/"><script src="flutter_bootstrap.js"></script><script src="pdf_preview_renderer.js"></script>',
                'flutter_bootstrap.js': 'bootstrap', 'main.dart.js': 'application',
                'assets/FontManifest.json': '[]', 'canvaskit/canvaskit.wasm': 'wasm',
                'vendor/pdfjs/pdf.worker.min.mjs': 'worker',
                'pdf_preview_renderer.js': (packager.ROOT / 'frontend/web/pdf_preview_renderer.js').read_text(encoding='utf-8'),
                'vendor/pdfjs/bootstrap.mjs': 'bootstrap',
            }
            for name, data in content.items():
                path = web / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(data, encoding='utf-8')
            prefix = packager.version_web_assets(web)
            self.assertRegex(prefix, r'^flutter-assets-[0-9a-f]{20}$')
            self.assertIn(f'src="{prefix}/flutter_bootstrap.js"', (web/'index.html').read_text())
            self.assertIn('<base href="/achuppori/">', (web/'index.html').read_text())
            for name in ('main.dart.js', 'assets/FontManifest.json', 'canvaskit/canvaskit.wasm'):
                self.assertEqual((web/prefix/name).read_text(), content[name])
            self.assertTrue((web/prefix/'vendor/pdfjs/pdf.worker.min.mjs').is_file())
            self.assertTrue((web/prefix/'vendor/pdfjs/bootstrap.mjs').is_file())
            renderer = (web/prefix/'pdf_preview_renderer.js').read_text()
            self.assertIn('document.currentScript.src', renderer)
            for module in ('bootstrap.mjs', 'pdf.worker.min.mjs'):
                self.assertIn(f"new URL('vendor/pdfjs/{module}', assetRoot)", renderer)

    def test_icon_and_manifest_links_use_versioned_folder(self):
        with tempfile.TemporaryDirectory() as folder:
            web = Path(folder)
            (web / 'icons').mkdir()
            (web / 'index.html').write_text(
                '<link rel="canonical" href="https://example.test/">'
                '<link rel="icon" href="favicon.png?v=3"><link rel="manifest" href="manifest.json">'
                '<link rel="apple-touch-icon" href="icons/Icon-192.png"><link rel="preload" href="missing.css">',
                encoding='utf-8')
            for name in ('favicon.png', 'manifest.json', 'icons/Icon-192.png'):
                (web / name).write_text(name, encoding='utf-8')
            prefix = packager.version_web_assets(web)
            html = (web / 'index.html').read_text()
            for name in ('favicon.png', 'manifest.json', 'icons/Icon-192.png'):
                self.assertIn(f'href="{prefix}/{name}"', html)
            # Absolute URLs and files outside the build stay untouched.
            self.assertIn('href="https://example.test/"', html)
            self.assertIn('href="missing.css"', html)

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
