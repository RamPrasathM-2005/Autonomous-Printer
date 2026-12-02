#!/usr/bin/env python3
"""Preview or clear pre-launch transactions and printer/agent mappings.

Run on the server host after migrations, with the API and worker stopped.
Accounts, departments, settings, documents/files and audit logs are preserved.
Every apply creates and verifies a new encrypted database/storage backup first.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from sqlalchemy import MetaData, create_engine, event, func, inspect, select, text

try:
    from .backup_production import perform_backup
    from .production_config import load_configuration
    from .restore_production import perform_restore
except ImportError:
    from backup_production import perform_backup
    from production_config import load_configuration
    from restore_production import perform_restore


SCOPE = "transactions-and-mappings"
CONFIRMATION = "CLEAR-TRANSACTIONS-AND-MAPPINGS"
CUTOVER_MARKER = "nec_20261202_prelaunch_cleanup"
# Child rows first; never disable foreign keys or use TRUNCATE / DROP.
CLEAR_TABLES = (
    "refunds", "printer_release_codes", "otps", "print_jobs", "payments",
    "orders", "discovered_printers", "printers", "print_servers",
    "idempotency_keys", "email_notifications",
)
PRESERVED_TABLES = ("users", "departments", "platform_settings", "documents", "audit_logs")


def database_engine(database_url):
    engine = create_engine(database_url, hide_parameters=True)
    if engine.dialect.name not in ("sqlite", "mysql", "mariadb"):
        engine.dispose()
        raise ValueError("Only SQLite and MySQL/MariaDB are supported.")
    if engine.dialect.name == "sqlite":
        @event.listens_for(engine, "connect")
        def enforce_foreign_keys(connection, _record):
            connection.execute("PRAGMA foreign_keys = ON")
    return engine


def inspect_plan(connection):
    inspector = inspect(connection)
    names = set(inspector.get_table_names())
    missing = (set(CLEAR_TABLES) | set(PRESERVED_TABLES) | {"security_migrations"}) - names
    if missing:
        raise ValueError("Run current database migrations first; missing tables: " + ", ".join(sorted(missing)))
    # A new or custom table must never lose rows through an unreviewed cascade.
    for name in names - set(CLEAR_TABLES):
        for foreign_key in inspector.get_foreign_keys(name):
            if foreign_key.get("referred_table") in CLEAR_TABLES:
                raise ValueError(f"Preserved table {name} references cleanup data; review its foreign key first.")
    dialect = connection.dialect.name
    if dialect in ("mysql", "mariadb"):
        if connection.scalar(text("SELECT @@FOREIGN_KEY_CHECKS")) != 1:
            raise ValueError("Foreign-key checks must be enabled.")
        engines = dict(connection.execute(text(
            "SELECT TABLE_NAME, ENGINE FROM information_schema.TABLES "
            "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE'"
        )).all())
        if any(str(engines.get(name, "")).upper() != "INNODB" for name in CLEAR_TABLES):
            raise ValueError("All cleanup tables must use transactional InnoDB storage.")
    elif connection.scalar(text("PRAGMA foreign_keys")) != 1:
        raise ValueError("Foreign-key checks must be enabled.")
    metadata = MetaData()
    metadata.reflect(bind=connection, only=[*CLEAR_TABLES, *PRESERVED_TABLES, "security_migrations"])
    markers = metadata.tables["security_migrations"]
    counts = {
        name: connection.scalar(select(func.count()).select_from(metadata.tables[name]))
        for name in CLEAR_TABLES
    }
    return metadata, {
        "scope": SCOPE,
        "cutover_completed": connection.scalar(select(markers.c.name).where(markers.c.name == CUTOVER_MARKER)) is not None,
        "delete_rows": counts,
        "preserved_rows": {
            name: connection.scalar(select(func.count()).select_from(metadata.tables[name]))
            for name in PRESERVED_TABLES
        },
        "storage_files": "preserved",
        "pending_email_notifications": "cleared to prevent stale transaction emails",
    }


def clear_production_data(database_url, storage_dir, backup_dir=None, *, apply=False,
                          services_stopped=False, confirmation=None, expected_database=None):
    if apply and (not services_stopped or confirmation != CONFIRMATION or backup_dir is None):
        raise ValueError("Apply requires --services-stopped, --backup-dir and --confirm " + CONFIRMATION)
    engine = database_engine(database_url)
    try:
        with engine.connect() as connection:
            if expected_database is not None and (
                    engine.dialect.name not in ("mysql", "mariadb") or
                    connection.scalar(text("SELECT DATABASE()")) != expected_database):
                raise ValueError("The selected database differs from the running Achuppori database.")
            _, plan = inspect_plan(connection)
        if not apply:
            return {"status": "preview", **plan}
        if plan["cutover_completed"]:
            raise ValueError("This cutover cleanup already ran. New transactions and mappings are protected.")

        # The URL is shared with the actual DELETE target; a stale/unrelated
        # backup path supplied by an operator cannot satisfy this requirement.
        result = perform_backup(database_url, Path(storage_dir), Path(backup_dir), retention_days=36500)
        snapshot = Path(result["backup_path"])
        perform_restore(snapshot, database_url, Path(storage_dir), dry_run=True)
        print("Verified pre-cleanup backup: " + str(snapshot), file=sys.stderr)
        with engine.begin() as connection:
            metadata, current_plan = inspect_plan(connection)
            if current_plan != plan:
                raise ValueError("Database row counts changed during backup; stop all writers and retry.")
            connection.execute(metadata.tables["security_migrations"].insert().values(name=CUTOVER_MARKER))
            for name in CLEAR_TABLES:
                connection.execute(metadata.tables[name].delete())
            _, after = inspect_plan(connection)
            if any(after["delete_rows"].values()) or after["preserved_rows"] != plan["preserved_rows"]:
                raise ValueError("Cleanup verification failed; transaction rolled back.")
        return {"status": "cleared", "backup_path": str(snapshot), "removed_rows": plan["delete_rows"], **after}
    finally:
        engine.dispose()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--env-file", required=True, help="Private server dotenv file")
    parser.add_argument("--expect-database", help="Database name read from the existing API (required for apply)")
    parser.add_argument("--storage-dir", required=True, help="Host storage path, not /data/storage")
    parser.add_argument("--backup-dir", help="Root for a new encrypted pre-cleanup backup")
    parser.add_argument("--scope", required=True, choices=[SCOPE])
    parser.add_argument("--apply", action="store_true", help="Without this flag, only preview row counts")
    parser.add_argument("--services-stopped", action="store_true", help="Confirm API and worker are stopped")
    parser.add_argument("--confirm", help="Exact destructive-action confirmation")
    args = parser.parse_args()
    if args.apply and not args.expect_database:
        parser.error("Apply requires --expect-database from the running installation.")
    try:
        database_url, storage_dir = load_configuration(args.env_file, storage_dir=args.storage_dir)
        result = clear_production_data(database_url, storage_dir, args.backup_dir,
                                       apply=args.apply, services_stopped=args.services_stopped,
                                       confirmation=args.confirm, expected_database=args.expect_database)
        print(json.dumps(result, indent=2))
        return 0
    except ValueError as error:
        print(f"Cleanup refused: {error}", file=sys.stderr)
    except Exception:
        # DBAPI/SQLAlchemy exception text can include connection credentials or data.
        print("Cleanup failed; no success was reported. Keep services stopped and inspect the database/backup locally.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
