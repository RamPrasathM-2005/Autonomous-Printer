#!/usr/bin/env python3
"""
Achuppori Production Backup Utility.
Creates timestamped, compressed database dumps and document storage archives with SHA-256 integrity manifests.
Automatically rotates backups according to configured retention policy.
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
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, Any, Optional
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


def dump_sqlite(db_path: Path, output_gz: Path) -> int:
    """Safely dumps an SQLite database using sqlite3 online backup API."""
    import sqlite3
    temp_raw = output_gz.with_suffix(".tmp")
    try:
        source_conn = sqlite3.connect(str(db_path))
        dest_conn = sqlite3.connect(str(temp_raw))
        with dest_conn:
            source_conn.backup(dest_conn)
        dest_conn.close()
        source_conn.close()

        # Compress to .gz
        with open(temp_raw, "rb") as f_in, gzip.open(output_gz, "wb", compresslevel=9) as f_out:
            shutil.copyfileobj(f_in, f_out)
        return output_gz.stat().st_size
    finally:
        if temp_raw.exists():
            temp_raw.unlink(missing_ok=True)


def dump_mysql_cli(parsed_url, output_gz: Path) -> bool:
    """Attempts to run mysqldump CLI binary if available."""
    mysqldump_bin = shutil.which("mysqldump")
    if not mysqldump_bin:
        return False

    host = parsed_url.hostname or "127.0.0.1"
    port = str(parsed_url.port or 3306)
    user = unquote(parsed_url.username or "root")
    password = unquote(parsed_url.password or "")
    db_name = parsed_url.path.lstrip("/").split("?")[0]

    cmd = [
        mysqldump_bin,
        f"--host={host}",
        f"--port={port}",
        f"--user={user}",
        "--single-transaction",
        "--quick",
        "--routines",
        "--triggers",
        db_name,
    ]
    env = os.environ.copy()
    if password:
        env["MYSQL_PWD"] = password

    try:
        proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
        with gzip.open(output_gz, "wb", compresslevel=9) as f_out:
            shutil.copyfileobj(proc.stdout, f_out)
        _, stderr = proc.communicate()
        if proc.returncode != 0:
            sys.stderr.write(f"mysqldump error: {stderr.decode('utf-8', errors='replace')}\n")
            if output_gz.exists():
                output_gz.unlink(missing_ok=True)
            return False
        return True
    except Exception as e:
        sys.stderr.write(f"Failed to execute mysqldump: {e}\n")
        if output_gz.exists():
            output_gz.unlink(missing_ok=True)
        return False


def dump_mysql_python(parsed_url, output_gz: Path) -> bool:
    """Python fallback to dump MySQL database schemas and rows if mysqldump CLI is missing."""
    try:
        import pymysql
    except ImportError:
        sys.stderr.write("pymysql is required for python-based MySQL dump.\n")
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
        cursorclass=pymysql.cursors.SSCursor,
    )

    try:
        with gzip.open(output_gz, "wt", encoding="utf-8", compresslevel=9) as gz:
            gz.write(f"-- Achuppori MySQL Dump (Python Fallback)\n")
            gz.write(f"-- Database: {db_name}\n")
            gz.write(f"-- Date: {datetime.now(timezone.utc).isoformat()}\n\n")
            gz.write("SET FOREIGN_KEY_CHECKS=0;\n")
            gz.write("SET SQL_MODE='NO_AUTO_VALUE_ON_ZERO';\n\n")

            with conn.cursor() as cur:
                cur.execute("SHOW TABLES")
                tables = [row[0] for row in cur.fetchall()]

                for table in tables:
                    gz.write(f"-- Table structure for table `{table}`\n")
                    gz.write(f"DROP TABLE IF EXISTS `{table}`;\n")
                    with conn.cursor() as table_cur:
                        table_cur.execute(f"SHOW CREATE TABLE `{table}`")
                        create_stmt = table_cur.fetchone()[1]
                        gz.write(f"{create_stmt};\n\n")

                        # Dump data
                        table_cur.execute(f"SELECT * FROM `{table}`")
                        rows = table_cur.fetchall()
                        if rows:
                            gz.write(f"-- Dumping data for table `{table}`\n")
                            for r in rows:
                                values = []
                                for val in r:
                                    if val is None:
                                        values.append("NULL")
                                    elif isinstance(val, (int, float)):
                                        values.append(str(val))
                                    elif isinstance(val, (bytes, bytearray)):
                                        values.append(f"0x{val.hex()}")
                                    else:
                                        escaped = str(val).replace("\\", "\\\\").replace("'", "\\'")
                                        values.append(f"'{escaped}'")
                                gz.write(f"INSERT INTO `{table}` VALUES ({', '.join(values)});\n")
                            gz.write("\n")

            gz.write("SET FOREIGN_KEY_CHECKS=1;\n")
        return True
    finally:
        conn.close()


def archive_storage(storage_dir: Path, output_tar_gz: Path) -> int:
    """Packages document storage into a compressed tarball, ignoring lock and temp files."""
    if not storage_dir.exists():
        storage_dir.mkdir(parents=True, exist_ok=True)

    with tarfile.open(output_tar_gz, "w:gz") as tar:
        for item in storage_dir.iterdir():
            if item.name.startswith((".", "tmp", "lock")) or item.suffix in (".tmp", ".lock"):
                continue
            tar.add(item, arcname=item.name)
    return output_tar_gz.stat().st_size


def rotate_backups(backup_root: Path, retention_days: int) -> int:
    """Prunes backup directories or archives older than retention_days."""
    pruned = 0
    now = datetime.now(timezone.utc).timestamp()
    cutoff_seconds = retention_days * 86400

    for item in backup_root.glob("achuppori-backup-*"):
        try:
            mtime = item.stat().st_mtime
            if (now - mtime) > cutoff_seconds:
                if item.is_dir():
                    shutil.rmtree(item)
                else:
                    item.unlink(missing_ok=True)
                pruned += 1
        except Exception as e:
            sys.stderr.write(f"Failed to prune old backup {item}: {e}\n")
    return pruned


def perform_backup(
    database_url: str,
    storage_root: Path,
    backup_root: Path,
    retention_days: int = 7,
    dry_run: bool = False,
) -> Dict[str, Any]:
    """Orchestrates full database and document storage backup."""
    timestamp = datetime.now(timezone.utc).strftime("%Y%m%d_%H%M%S")
    backup_folder_name = f"achuppori-backup-{timestamp}"
    target_dir = backup_root / backup_folder_name

    if dry_run:
        return {
            "status": "dry_run",
            "target_dir": str(target_dir),
            "database_url": database_url.split("@")[-1] if "@" in database_url else database_url,
            "storage_root": str(storage_root),
            "retention_days": retention_days,
        }

    target_dir.mkdir(parents=True, exist_ok=True)
    if os.name != "nt":
        os.chmod(target_dir, 0o700)

    # 1. Database Dump
    db_dump_file = None
    parsed = urlparse(database_url)
    scheme = parsed.scheme.lower()

    if "sqlite" in scheme:
        # SQLite database
        path_str = database_url.replace("sqlite:///", "").replace("sqlite://", "")
        db_path = Path(path_str).resolve()
        if not db_path.exists():
            raise FileNotFoundError(f"SQLite database file not found at {db_path}")
        db_dump_file = target_dir / f"database-{timestamp}.sqlite.gz"
        dump_sqlite(db_path, db_dump_file)
    elif "mysql" in scheme:
        # MySQL database
        db_dump_file = target_dir / f"database-{timestamp}.sql.gz"
        success = dump_mysql_cli(parsed, db_dump_file)
        if not success:
            success = dump_mysql_python(parsed, db_dump_file)
        if not success:
            raise RuntimeError(f"Failed to generate MySQL dump for {database_url}")
    else:
        raise ValueError(f"Unsupported database scheme: {scheme}")

    # 2. Document Storage Archive
    storage_archive_file = target_dir / f"storage-{timestamp}.tar.gz"
    archive_storage(storage_root, storage_archive_file)

    # 3. Compute Checksums & Manifest
    manifest = {
        "version": "1.0",
        "created_at": datetime.now(timezone.utc).isoformat(),
        "database_type": "sqlite" if "sqlite" in scheme else "mysql",
        "database_dump": {
            "filename": db_dump_file.name,
            "size_bytes": db_dump_file.stat().st_size,
            "sha256": compute_sha256(db_dump_file),
        },
        "storage_archive": {
            "filename": storage_archive_file.name,
            "size_bytes": storage_archive_file.stat().st_size,
            "sha256": compute_sha256(storage_archive_file),
        },
    }

    manifest_file = target_dir / "manifest.json"
    with open(manifest_file, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)

    # 4. Rotate old backups
    pruned_count = rotate_backups(backup_root, retention_days)

    return {
        "status": "success",
        "backup_path": str(target_dir),
        "manifest": manifest,
        "pruned_old_backups": pruned_count,
    }


def main():
    parser = argparse.ArgumentParser(description="Achuppori Production Backup Utility")
    parser.add_argument("--database-url", help="Database connection URL", default=None)
    parser.add_argument("--storage-dir", help="Path to documents storage directory", default=None)
    parser.add_argument("--backup-dir", help="Destination root for backups", default="./backups")
    parser.add_argument("--retention-days", help="Number of days to keep backups", type=int, default=7)
    parser.add_argument("--dry-run", action="store_true", help="Simulate backup without writing files")

    args = parser.parse_args()

    # Load from settings if not passed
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

    storage_path = Path(storage_dir).resolve()
    backup_path = Path(args.backup_dir).resolve()

    try:
        result = perform_backup(
            database_url=db_url,
            storage_root=storage_path,
            backup_root=backup_path,
            retention_days=args.retention_days,
            dry_run=args.dry_run,
        )
        print(json.dumps(result, indent=2))
        sys.exit(0)
    except Exception as e:
        sys.stderr.write(f"Backup failed: {e}\n")
        sys.exit(1)


if __name__ == "__main__":
    main()
