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
        with gzip.open(gz_path, "rb") as f_in:
            proc = subprocess.Popen(cmd, stdin=f_in, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
            _, stderr = proc.communicate()
            if proc.returncode != 0:
                sys.stderr.write(f"mysql restore error: {stderr.decode('utf-8', errors='replace')}\n")
                return False
        return True
    except Exception as e:
        sys.stderr.write(f"Failed to execute mysql CLI restore: {e}\n")
        return False


def restore_mysql_python(gz_path: Path, parsed_url) -> bool:
    """Restores MySQL database via pymysql fallback."""
    try:
        import pymysql
    except ImportError:
        sys.stderr.write("pymysql is required for python-based MySQL restore.\n")
        return False

    host = parsed_url.hostname or "127.0.0.1"
    port = parsed_url.port or 3306
    user = unquote(parsed_url.username or "root")
    password = unquote(parsed_url.password or "")
    db_name = parsed_url.path.lstrip("/").split("?")[0]

    conn = pymysql.connect(
        host=host,
        port=port,
        user=user,
        password=password,
        database=db_name,
        charset="utf8mb4",
        autocommit=True,
    )

    try:
        with gzip.open(gz_path, "rt", encoding="utf-8") as f_in, conn.cursor() as cur:
            statements = []
            current_stmt = []
            for line in f_in:
                stripped = line.strip()
                if not stripped or stripped.startswith("--") or stripped.startswith("/*"):
                    continue
                current_stmt.append(line)
                if stripped.endswith(";"):
                    sql = "".join(current_stmt).strip()
                    if sql:
                        cur.execute(sql)
                    current_stmt = []
        return True
    finally:
        conn.close()


def restore_storage(tar_gz_path: Path, target_storage: Path) -> None:
    """Restores storage directory from tarball."""
    target_storage.mkdir(parents=True, exist_ok=True)
    with tarfile.open(tar_gz_path, "r:gz") as tar:
        if hasattr(tarfile, "data_filter"):
            tar.extractall(path=target_storage, filter="data")
        else:
            tar.extractall(path=target_storage)


def perform_restore(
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
            success = restore_mysql_python(db_file, parsed)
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


def main():
    parser = argparse.ArgumentParser(description="Achuppori Production Restore Utility")
    parser.add_argument("--backup-dir", required=True, help="Path to backup directory containing manifest.json")
    parser.add_argument("--database-url", help="Database connection URL", default=None)
    parser.add_argument("--storage-dir", help="Path to target storage directory", default=None)
    parser.add_argument("--confirm", action="store_true", help="Confirm destructive overwrite of existing data")
    parser.add_argument("--dry-run", action="store_true", help="Verify integrity without modifying data")

    args = parser.parse_args()

    db_url = args.database_url
    storage_dir = args.storage_dir

    if not db_url or not storage_dir:
        try:
            from backend.app.config.settings import settings
            db_url = db_url or settings.DATABASE_URL
            storage_dir = storage_dir or settings.STORAGE_ROOT
        except Exception:
            db_url = db_url or os.getenv("DATABASE_URL", "sqlite:///./print_platform.db")
            storage_dir = storage_dir or os.getenv("STORAGE_ROOT", "./storage")

    backup_path = Path(args.backup_dir).resolve()
    storage_path = Path(storage_dir).resolve()

    try:
        result = perform_restore(
            backup_dir=backup_path,
            database_url=db_url,
            target_storage=storage_path,
            confirm=args.confirm,
            dry_run=args.dry_run,
        )
        print(json.dumps(result, indent=2))
        sys.exit(0)
    except Exception as e:
        sys.stderr.write(f"Restore failed: {e}\n")
        sys.exit(1)


if __name__ == "__main__":
    main()
