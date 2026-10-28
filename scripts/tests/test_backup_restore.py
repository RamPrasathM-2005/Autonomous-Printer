import json
import sqlite3
import tempfile
from pathlib import Path
import pytest

from scripts.backup_production import perform_backup
from scripts.restore_production import perform_restore, compute_sha256


def test_backup_and_restore_cycle(tmp_path: Path):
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
    assert (backup_folder / "manifest.json").exists()

    with open(backup_folder / "manifest.json", "r", encoding="utf-8") as f:
        manifest = json.load(f)

    db_dump = backup_folder / manifest["database_dump"]["filename"]
    assert db_dump.exists()
    assert compute_sha256(db_dump) == manifest["database_dump"]["sha256"]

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
