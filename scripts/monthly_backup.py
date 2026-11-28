"""Publish one database-only snapshot per calendar month on the NEC server."""
import argparse
import json
import os
from datetime import datetime
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import urlparse
from zoneinfo import ZoneInfo

from backup_production import compute_sha256, dump_mysql_cli, dump_sqlite
from production_config import load_configuration


def snapshot(url, root, day):
    try:
        from .backup_crypto import load_key, encrypt
    except ImportError:
        from backup_crypto import load_key, encrypt
    load_key()
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    month = day.strftime("%Y-%m")
    existing = sorted(root.glob(f"{month}-*/manifest.json"))
    if existing:
        manifest_path = existing[0]
        manifest = json.loads(manifest_path.read_text())
        filename = manifest.get("file")
        if filename not in ("database.sql.gz.aes", "database.sqlite.gz.aes"):
            raise RuntimeError("Existing monthly backup has an invalid manifest")
        archive = manifest_path.parent / filename
        if not archive.is_file() or compute_sha256(archive) != manifest.get("sha256"):
            raise RuntimeError("Existing monthly backup failed integrity verification")
        return manifest_path.parent
    destination = root / day.strftime("%Y-%m-%d-%B")
    with TemporaryDirectory(dir=root, prefix=".snapshot-") as tmp:
        stage = Path(tmp)
        parsed = urlparse(url)
        if parsed.scheme.startswith("mysql"):
            filename = "database.sql.gz"
            if not dump_mysql_cli(parsed, stage / filename):
                raise RuntimeError("MySQL database backup failed")
        elif parsed.scheme == "sqlite":
            database = Path(url.removeprefix("sqlite:///"))
            if not database.is_file():
                raise FileNotFoundError(database)
            filename = "database.sqlite.gz"
            dump_sqlite(database, stage / filename)
        else:
            raise ValueError("Unsupported database")
        encrypt(stage / filename, stage / (filename + '.aes'))
        (stage / filename).unlink()
        filename += '.aes'
        manifest = {"date": day.isoformat(), "file": filename, "sha256": compute_sha256(stage / filename)}
        (stage / "manifest.json").write_text(json.dumps(manifest, indent=2))
        stage.rename(destination)
    return destination


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--env-file", required=True)
    parser.add_argument("--destination", required=True, type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    url, _ = load_configuration(args.env_file, storage_dir="/var/lib/achuppori/storage")
    print(snapshot(url, args.destination, datetime.now(ZoneInfo("Asia/Kolkata")).date()))
