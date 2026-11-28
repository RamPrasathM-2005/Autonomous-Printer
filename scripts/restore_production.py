#!/usr/bin/env python3
"""
Achuppori Production Restore Utility.
Restores database dumps and document storage archives with cryptographic SHA-256 verification.
Enforces administrative safety confirmation to prevent accidental overwrites.
"""

import os
import sys
import json
import gzip
import shutil
import tarfile
import hashlib
import argparse
import subprocess
import tempfile
from pathlib import Path
from typing import Dict, Any
from urllib.parse import urlparse, unquote

# Set repository root in sys.path
REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))


def compute_sha256(filepath: Path) -> str:
    """Computes SHA-256 checksum of a file in streaming chunks."""
    hasher = hashlib.sha256()
    with open(filepath, "rb") as f:
        while chunk := f.read(65536):
            hasher.update(chunk)
    return hasher.hexdigest()


def restore_sqlite(gz_path: Path, target_db: Path) -> None:
    """Restores SQLite database from a compressed dump."""
    target_db.parent.mkdir(parents=True, exist_ok=True)
    temp_target = target_db.with_suffix(".restoring.tmp")
    try:
        with gzip.open(gz_path, "rb") as f_in, open(temp_target, "wb") as f_out:
            shutil.copyfileobj(f_in, f_out)
        if target_db.exists():
            target_db.unlink()
        temp_target.rename(target_db)
    finally:
        if temp_target.exists():
            temp_target.unlink(missing_ok=True)


def restore_mysql_cli(gz_path: Path, parsed_url) -> bool:
    """Restores MySQL database using mysql CLI binary if available."""
    mysql_bin = shutil.which("mysql")
    if not mysql_bin:
        return False

    host = parsed_url.hostname or "127.0.0.1"
    port = str(parsed_url.port or 3306)
    user = unquote(parsed_url.username or "root")
    password = unquote(parsed_url.password or "")
    db_name = parsed_url.path.lstrip("/").split("?")[0]

    cmd = [
        mysql_bin,
        f"--host={host}",
        f"--port={port}",
        f"--user={user}",
        db_name,
    ]
    env = os.environ.copy()
    if password:
        env["MYSQL_PWD"] = password

    try:
        # A GzipFile fileno refers to compressed bytes. Feed decompressed SQL.
        with tempfile.TemporaryFile() as sql_input:
            with gzip.open(gz_path, "rb") as f_in:
                shutil.copyfileobj(f_in, sql_input)
            sql_input.seek(0)
            proc = subprocess.Popen(cmd, stdin=sql_input, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
            _, stderr = proc.communicate()
            if proc.returncode != 0:
                sys.stderr.write('mysql restore failed; inspect private server logs.\n')
                return False
        return True
    except Exception as e:
        sys.stderr.write(f"Failed to execute mysql CLI restore: {e}\n")
        return False


def restore_storage(tar_gz_path: Path, target_storage: Path) -> None:
    """Restores storage directory from tarball."""
    target_storage.mkdir(parents=True, exist_ok=True)
    with tarfile.open(tar_gz_path, "r:gz") as tar:
        if hasattr(tarfile, "data_filter"):
            tar.extractall(path=target_storage, filter="data")
        else:
            raise RuntimeError("Safe extraction requires Python with tarfile.data_filter support.")


def validate_storage_archive(archive: Path, target_storage: Path):
    with tarfile.open(archive, 'r:gz') as tar:
        for member in tar:
            if not member.isdir() and not member.isfile():
                raise ValueError('Storage backup contains a link or special file.')
            candidate = (target_storage / member.name).resolve()
            if not candidate.is_relative_to(target_storage.resolve()):
                raise ValueError('Storage backup contains an unsafe path.')


def _perform_plain_restore(
    backup_dir: Path,
    database_url: str,
    target_storage: Path,
    confirm: bool = False,
    dry_run: bool = False,
) -> Dict[str, Any]:
    """Orchestrates verified database and storage restoration."""
    if not backup_dir.exists():
        raise FileNotFoundError(f"Backup directory does not exist: {backup_dir}")

    manifest_file = backup_dir / "manifest.json"
    if not manifest_file.exists():
        raise FileNotFoundError(f"Missing manifest.json in backup directory: {backup_dir}")

    with open(manifest_file, "r", encoding="utf-8") as f:
        manifest = json.load(f)

    db_info = manifest["database_dump"]
    storage_info = manifest["storage_archive"]

    for info in (db_info, storage_info):
        if Path(info['filename']).name != info['filename']:
            raise ValueError('Backup manifest filenames must be local basenames.')
    db_file = backup_dir / db_info["filename"]
    storage_file = backup_dir / storage_info["filename"]

    if not db_file.exists():
        raise FileNotFoundError(f"Database dump file missing: {db_file}")
    if not storage_file.exists():
        raise FileNotFoundError(f"Storage archive file missing: {storage_file}")

    # 1. Cryptographic Verification
    actual_db_sha = compute_sha256(db_file)
    if actual_db_sha != db_info["sha256"]:
        raise ValueError(
            f"Database checksum mismatch! Expected {db_info['sha256']}, got {actual_db_sha}"
        )

    actual_storage_sha = compute_sha256(storage_file)
    if actual_storage_sha != storage_info["sha256"]:
        raise ValueError(
            f"Storage archive checksum mismatch! Expected {storage_info['sha256']}, got {actual_storage_sha}"
        )

    validate_storage_archive(storage_file, target_storage)
    target_scheme = urlparse(database_url).scheme.lower()
    expected_type = 'mysql' if 'mysql' in target_scheme else 'sqlite' if 'sqlite' in target_scheme else None
    if not expected_type or manifest.get('database_type') != expected_type:
        raise ValueError('Backup database type does not match the restore target.')

    if dry_run:
        return {
            "status": "dry_run",
            "message": "Manifest and checksums verified successfully. Ready to restore.",
            "backup_dir": str(backup_dir),
            "database_type": manifest.get("database_type"),
            "target_storage": str(target_storage),
        }

    if not confirm:
        raise ValueError(
            "Destructive operation: Restoring will overwrite existing data. Pass --confirm to proceed."
        )

    # 2. Database Restore
    parsed = urlparse(database_url)
    scheme = parsed.scheme.lower()

    if "sqlite" in scheme:
        path_str = database_url.replace("sqlite:///", "").replace("sqlite://", "")
        db_path = Path(path_str).resolve()
        restore_sqlite(db_file, db_path)
    elif "mysql" in scheme:
        success = restore_mysql_cli(db_file, parsed)
        if not success:
            raise RuntimeError(f"Failed to restore MySQL database from {db_file}")
    else:
        raise ValueError(f"Unsupported database scheme: {scheme}")

    # 3. Storage Restore
    restore_storage(storage_file, target_storage)

    return {
        "status": "success",
        "message": "System successfully restored from backup.",
        "restored_from": str(backup_dir),
        "manifest": manifest,
    }


def perform_restore(backup_dir, database_url, target_storage, confirm=False, dry_run=False, allow_legacy=False):
    try:
        from .backup_crypto import decrypt
    except ImportError:
        from backup_crypto import decrypt
    backup_dir = Path(backup_dir)
    if not (backup_dir / 'sealed.json').is_file():
        if not allow_legacy:
            raise ValueError('Legacy plaintext backup requires --allow-legacy after a retention review.')
        return _perform_plain_restore(backup_dir, database_url, target_storage, confirm, dry_run)
    with tempfile.TemporaryDirectory(prefix='.private-restore-', dir=backup_dir.parent) as folder:
        stage = Path(folder)
        archive = stage / 'snapshot.tar'
        decrypt(backup_dir / 'backup.aes', archive)
        extracted = stage / 'snapshot'
        extracted.mkdir(mode=0o700)
        with tarfile.open(archive, 'r') as bundle:
            members = bundle.getmembers()
            if len(members) > 10 or any(not m.isfile() or Path(m.name).name != m.name for m in members):
                raise ValueError('Invalid encrypted backup contents.')
            bundle.extractall(extracted, members=members, filter='data')
        return _perform_plain_restore(extracted, database_url, target_storage, confirm, dry_run)


def main():
    parser = argparse.ArgumentParser(description="Achuppori Production Restore Utility")
    parser.add_argument("--backup-dir", required=True, help="Path to backup directory containing manifest.json")
    parser.add_argument("--database-url", help="Database connection URL", default=None)
    parser.add_argument("--storage-dir", help="Path to target storage directory", default=None)
    parser.add_argument("--confirm", action="store_true", help="Confirm destructive overwrite of existing data")
    parser.add_argument("--dry-run", action="store_true", help="Verify integrity without modifying data")

    parser.add_argument("--env-file", help="Private production dotenv file", default=None)
    parser.add_argument('--allow-legacy', action='store_true', help='Permit a reviewed historical plaintext backup')
    args = parser.parse_args()

    db_url = args.database_url
    storage_dir = args.storage_dir

    from production_config import load_configuration
    db_url, storage_dir = load_configuration(args.env_file, db_url, storage_dir)

    backup_path = Path(args.backup_dir).resolve()
    storage_path = Path(storage_dir).resolve()

    try:
        result = perform_restore(
            backup_dir=backup_path,
            database_url=db_url,
            target_storage=storage_path,
            confirm=args.confirm,
            dry_run=args.dry_run,
            allow_legacy=args.allow_legacy,
        )
        print(json.dumps(result, indent=2))
        sys.exit(0)
    except Exception as e:
        sys.stderr.write(f"Restore failed: {e}\n")
        sys.exit(1)


if __name__ == "__main__":
    main()
