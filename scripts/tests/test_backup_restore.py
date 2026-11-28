import json
import sqlite3
import tempfile
from pathlib import Path
import pytest

from scripts.backup_production import perform_backup
from scripts.restore_production import perform_restore, compute_sha256


def test_backup_and_restore_cycle(tmp_path: Path, monkeypatch):
    from cryptography.fernet import Fernet
    key = tmp_path / "backup.key"
    key.write_bytes(Fernet.generate_key())
    key.chmod(0o600)
    monkeypatch.setenv("ACHUPPORI_BACKUP_KEY_FILE", str(key))
    # Setup mock SQLite DB
    db_file = tmp_path / "test.db"
    conn = sqlite3.connect(str(db_file))
    with conn:
        conn.execute("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT);")
        conn.execute("INSERT INTO users (name) VALUES ('Ada Lovelace'), ('Alan Turing');")
    conn.close()

    # Setup mock storage
    storage_dir = tmp_path / "storage"
    storage_dir.mkdir()
    doc1 = storage_dir / "doc1.pdf"
    doc1.write_bytes(b"%PDF-1.4 Mock document bytes")

    backup_dir = tmp_path / "backups"
    backup_dir.mkdir()

    # 1. Perform Backup
    res = perform_backup(
        database_url=f"sqlite:///{db_file}",
        storage_root=storage_dir,
        backup_root=backup_dir,
        retention_days=7,
        dry_run=False,
    )

    assert res["status"] == "success"
    backup_folder = Path(res["backup_path"])
    assert (backup_folder / 'sealed.json').exists()
    assert (backup_folder / 'backup.aes').exists()
    assert not list(backup_folder.glob('*.gz'))
    assert b'Ada Lovelace' not in (backup_folder / 'backup.aes').read_bytes()

    # 2. Dry run restore
    dry_res = perform_restore(
        backup_dir=backup_folder,
        database_url=f"sqlite:///{db_file}",
        target_storage=storage_dir,
        dry_run=True,
    )
    assert dry_res["status"] == "dry_run"

    # 3. Modify DB & storage to simulate data loss or corruption
    conn = sqlite3.connect(str(db_file))
    with conn:
        conn.execute("DELETE FROM users;")
    conn.close()
    doc1.unlink()
    assert not doc1.exists()

    # 4. Attempt restore without confirm -> Should fail
    with pytest.raises(ValueError, match="Destructive operation"):
        perform_restore(
            backup_dir=backup_folder,
            database_url=f"sqlite:///{db_file}",
            target_storage=storage_dir,
            confirm=False,
            dry_run=False,
        )

    # 5. Restore with confirm
    restore_res = perform_restore(
        backup_dir=backup_folder,
        database_url=f"sqlite:///{db_file}",
        target_storage=storage_dir,
        confirm=True,
        dry_run=False,
    )
    assert restore_res["status"] == "success"

    # Verify DB restored
    conn = sqlite3.connect(str(db_file))
    cur = conn.cursor()
    cur.execute("SELECT name FROM users ORDER BY id;")
    rows = [r[0] for r in cur.fetchall()]
    conn.close()
    assert rows == ["Ada Lovelace", "Alan Turing"]

    # Verify storage restored
    assert doc1.exists()
    assert doc1.read_bytes() == b"%PDF-1.4 Mock document bytes"

    # 6. Verify rotation
    old_backup = backup_dir / "achuppori-backup-20200101_000000"
    old_backup.mkdir()
    # Set old mtime (e.g. 10 days ago)
    import os, time
    old_time = time.time() - (10 * 86400)
    os.utime(old_backup, (old_time, old_time))

    res_rotate = perform_backup(
        database_url=f"sqlite:///{db_file}",
        storage_root=storage_dir,
        backup_root=backup_dir,
        retention_days=7,
        dry_run=False,
    )
    assert res_rotate["pruned_old_backups"] >= 1
    assert not old_backup.exists()


def test_mysql_restore_passes_decompressed_sql(tmp_path, monkeypatch):
    import gzip
    from urllib.parse import urlparse
    from scripts import restore_production as restore
    sql = b"CREATE TABLE sample (id INT);\nINSERT INTO sample VALUES (1);\n"
    archive = tmp_path / 'backup.sql.gz'
    with gzip.open(archive, 'wb') as out:
        out.write(sql)
    monkeypatch.setattr(restore.shutil, 'which', lambda name: '/usr/bin/mysql')
    captured = []

    class Process:
        returncode = 0

        def communicate(self):
            return b'', b''

    def start(command, stdin, **kwargs):
        captured.append(stdin.read())
        return Process()

    monkeypatch.setattr(restore.subprocess, 'Popen', start)
    assert restore.restore_mysql_cli(archive, urlparse('mysql://app:secret@127.0.0.1/app'))
    assert captured == [sql]


def test_backup_requires_existing_storage(tmp_path):
    with pytest.raises(FileNotFoundError):
        perform_backup('sqlite:///missing.db', tmp_path / 'missing', tmp_path / 'backups')


def test_restore_checks_archive_paths_before_writing(tmp_path):
    import io
    import tarfile
    from scripts.restore_production import validate_storage_archive
    archive = tmp_path / 'unsafe.tar.gz'
    with tarfile.open(archive, 'w:gz') as tar:
        member = tarfile.TarInfo('../outside.txt')
        member.size = 1
        tar.addfile(member, io.BytesIO(b'x'))
    with pytest.raises(ValueError, match='unsafe path'):
        validate_storage_archive(archive, tmp_path / 'storage')


def test_host_config_does_not_guess_sqlite_or_container_storage(tmp_path, monkeypatch):
    from scripts.production_config import load_configuration
    monkeypatch.delenv('DATABASE_URL', raising=False)
    monkeypatch.delenv('STORAGE_ROOT', raising=False)
    with pytest.raises(ValueError):
        load_configuration(None)
    env = tmp_path / 'server.env'
    env.write_text("DATABASE_URL='mysql+pymysql://app:literal$pass@127.0.0.1/app'\nSTORAGE_ROOT=/data/storage\n")
    with pytest.raises(ValueError, match='storage-dir'):
        load_configuration(env)
    url, storage = load_configuration(env, storage_dir='/var/lib/achuppori/storage')
    assert 'literal$pass' in url
    assert storage == '/var/lib/achuppori/storage'
