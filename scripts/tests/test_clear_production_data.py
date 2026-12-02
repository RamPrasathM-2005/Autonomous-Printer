import sqlite3
from contextlib import closing

import pytest

from scripts import clear_production_data as cleanup


@pytest.fixture
def database(tmp_path):
    path = tmp_path / "prelaunch.db"
    with closing(sqlite3.connect(path)) as db, db:
        db.execute("PRAGMA foreign_keys = ON")
        db.execute("CREATE TABLE security_migrations (name TEXT PRIMARY KEY)")
        references = {
            "orders": "documents", "payments": "orders", "refunds": "payments",
            "print_jobs": "orders", "printers": "print_servers",
            "discovered_printers": "print_servers", "otps": "orders",
            "printer_release_codes": "orders",
        }
        # Create parents first, then populate every table with one row.
        names = cleanup.PRESERVED_TABLES + tuple(reversed(cleanup.CLEAR_TABLES))
        for name in names:
            extra = f", parent_id INTEGER REFERENCES {references[name]}(id)" if name in references else ""
            db.execute(f"CREATE TABLE {name} (id INTEGER PRIMARY KEY{extra})")
        for name in cleanup.PRESERVED_TABLES + (
                "print_servers", "printers", "discovered_printers", "orders", "payments",
                "refunds", "print_jobs", "otps", "printer_release_codes", "idempotency_keys",
                "email_notifications"):
            values = "1, 1" if name in references else "1"
            db.execute(f"INSERT INTO {name} VALUES ({values})")
    storage = tmp_path / "storage"
    storage.mkdir()
    (storage / "document.pdf").write_bytes(b"preserved file")
    return path, storage


def test_preview_does_not_write_or_require_backup(database, monkeypatch):
    path, storage = database
    monkeypatch.setattr(cleanup, "perform_backup", lambda *a, **kw: pytest.fail("preview made a backup"))
    result = cleanup.clear_production_data(f"sqlite:///{path}", storage)
    assert result["status"] == "preview"
    assert all(count == 1 for count in result["delete_rows"].values())
    with closing(sqlite3.connect(path)) as db, db:
        assert db.execute("SELECT COUNT(*) FROM orders").fetchone()[0] == 1


def test_apply_requires_confirmation_and_stopped_services(database):
    path, storage = database
    with pytest.raises(ValueError, match="requires"):
        cleanup.clear_production_data(f"sqlite:///{path}", storage, apply=True)


def test_backup_failure_prevents_any_deletion(database, monkeypatch):
    path, storage = database
    def unavailable(*args, **kwargs):
        raise RuntimeError("backup failed")
    monkeypatch.setattr(cleanup, "perform_backup", unavailable)
    with pytest.raises(RuntimeError, match="backup failed"):
        cleanup.clear_production_data(f"sqlite:///{path}", storage, path.parent / "backups",
            apply=True, services_stopped=True, confirmation=cleanup.CONFIRMATION)
    with closing(sqlite3.connect(path)) as db, db:
        assert db.execute("SELECT COUNT(*) FROM orders").fetchone()[0] == 1


def test_failed_backup_verification_prevents_deletion(database, monkeypatch):
    path, storage = database
    monkeypatch.setattr(cleanup, "perform_backup", lambda *a, **kw: {"backup_path": str(path.parent)})
    def invalid_backup(*args, **kwargs):
        raise ValueError("checksum mismatch")
    monkeypatch.setattr(cleanup, "perform_restore", invalid_backup)
    with pytest.raises(ValueError, match="checksum mismatch"):
        cleanup.clear_production_data(f"sqlite:///{path}", storage, path.parent / "backups",
            apply=True, services_stopped=True, confirmation=cleanup.CONFIRMATION)
    with closing(sqlite3.connect(path)) as db, db:
        assert db.execute("SELECT COUNT(*) FROM orders").fetchone()[0] == 1


def test_missing_migrations_are_rejected(database):
    path, storage = database
    with closing(sqlite3.connect(path)) as db, db:
        db.execute("DROP TABLE email_notifications")
    with pytest.raises(ValueError, match="Run current database migrations first"):
        cleanup.clear_production_data(f"sqlite:///{path}", storage)


def test_verified_backup_and_cleanup_preserve_documents_accounts_logs(database, monkeypatch):
    from cryptography.fernet import Fernet
    from scripts.restore_production import perform_restore
    path, storage = database
    key = path.parent / "backup.key"
    key.write_bytes(Fernet.generate_key())
    key.chmod(0o600)
    monkeypatch.setenv("ACHUPPORI_BACKUP_KEY_FILE", str(key))
    result = cleanup.clear_production_data(f"sqlite:///{path}", storage, path.parent / "backups",
        apply=True, services_stopped=True, confirmation=cleanup.CONFIRMATION)
    assert result["status"] == "cleared"
    with closing(sqlite3.connect(path)) as db, db:
        for name in cleanup.CLEAR_TABLES:
            assert db.execute(f"SELECT COUNT(*) FROM {name}").fetchone()[0] == 0
        for name in cleanup.PRESERVED_TABLES:
            assert db.execute(f"SELECT COUNT(*) FROM {name}").fetchone()[0] == 1
        assert db.execute("PRAGMA foreign_key_check").fetchall() == []
    assert (storage / "document.pdf").read_bytes() == b"preserved file"
    assert result["cutover_completed"]
    with closing(sqlite3.connect(path)) as db, db:
        db.execute("INSERT INTO orders VALUES (2, 1)")
    with pytest.raises(ValueError, match="already ran"):
        cleanup.clear_production_data(f"sqlite:///{path}", storage, path.parent / "backups",
            apply=True, services_stopped=True, confirmation=cleanup.CONFIRMATION)
    with closing(sqlite3.connect(path)) as db, db:
        assert db.execute("SELECT COUNT(*) FROM orders WHERE id=2").fetchone()[0] == 1
    perform_restore(result["backup_path"], f"sqlite:///{path}", storage, confirm=True)
    with closing(sqlite3.connect(path)) as db, db:
        assert db.execute("SELECT COUNT(*) FROM orders").fetchone()[0] == 1


def test_unreviewed_cascade_is_refused(database):
    path, storage = database
    with closing(sqlite3.connect(path)) as db, db:
        db.execute("CREATE TABLE custom_history (id INTEGER, order_id INTEGER REFERENCES orders(id) ON DELETE CASCADE)")
    with pytest.raises(ValueError, match="Preserved table custom_history"):
        cleanup.clear_production_data(f"sqlite:///{path}", storage)


def test_delete_failure_rolls_back_prior_deletions(database, monkeypatch):
    path, storage = database
    with closing(sqlite3.connect(path)) as db, db:
        db.execute("CREATE TRIGGER reject_orders BEFORE DELETE ON orders BEGIN SELECT RAISE(ABORT, 'test refusal'); END")
    monkeypatch.setattr(cleanup, "perform_backup", lambda *a, **kw: {"backup_path": str(path.parent)})
    monkeypatch.setattr(cleanup, "perform_restore", lambda *a, **kw: {"status": "dry_run"})
    with pytest.raises(Exception, match="test refusal"):
        cleanup.clear_production_data(f"sqlite:///{path}", storage, path.parent / "backups",
            apply=True, services_stopped=True, confirmation=cleanup.CONFIRMATION)
    with closing(sqlite3.connect(path)) as db, db:
        for name in cleanup.CLEAR_TABLES:
            assert db.execute(f"SELECT COUNT(*) FROM {name}").fetchone()[0] == 1


def test_writes_during_backup_refuse_cleanup(database, monkeypatch):
    path, storage = database
    def concurrent_write(*args, **kwargs):
        with closing(sqlite3.connect(path)) as db, db:
            db.execute("INSERT INTO orders VALUES (2, 1)")
        return {"backup_path": str(path.parent)}
    monkeypatch.setattr(cleanup, "perform_backup", concurrent_write)
    monkeypatch.setattr(cleanup, "perform_restore", lambda *a, **kw: {"status": "dry_run"})
    with pytest.raises(ValueError, match="row counts changed"):
        cleanup.clear_production_data(f"sqlite:///{path}", storage, path.parent / "backups",
            apply=True, services_stopped=True, confirmation=cleanup.CONFIRMATION)
    with closing(sqlite3.connect(path)) as db, db:
        assert db.execute("SELECT COUNT(*) FROM orders").fetchone()[0] == 2
        assert db.execute("SELECT COUNT(*) FROM payments").fetchone()[0] == 1


def test_cli_does_not_expose_driver_error_secrets(monkeypatch, capsys):
    import sys
    monkeypatch.setattr(sys, "argv", ["clear", "--env-file", "private.env",
        "--storage-dir", "/storage", "--scope", cleanup.SCOPE])
    monkeypatch.setattr(cleanup, "load_configuration", lambda *a, **kw: ("private-db", "/storage"))
    def connection_failure(*args, **kwargs):
        raise RuntimeError("database password synthetic-secret-123")
    monkeypatch.setattr(cleanup, "clear_production_data", connection_failure)
    assert cleanup.main() == 1
    captured = capsys.readouterr()
    assert "synthetic-secret-123" not in captured.out + captured.err
    assert "Keep services stopped" in captured.err
