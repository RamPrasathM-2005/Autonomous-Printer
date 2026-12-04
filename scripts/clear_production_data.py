#!/usr/bin/env python3
"""Preview or clear pre-launch data before the production cutover.

Scopes:
  transactions-and-mappings  Orders, payments, jobs and printer/agent mappings.
                             Accounts, documents, files and audit logs stay.
  full-prelaunch-reset       Everything above, plus every non-admin account,
                             all documents and stored files, sessions and audit
                             logs. ADMIN/SUPER_ADMIN accounts, departments and
                             platform settings stay.

Run on the server host after migrations, with the API and worker stopped.
Every apply creates and verifies a new encrypted database/storage backup first.
Either scope can run once per database; after that, live data is protected.
"""
from __future__ import annotations

import argparse
import json
import shutil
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
FULL_SCOPE = "full-prelaunch-reset"
CONFIRMATION = "CLEAR-TRANSACTIONS-AND-MAPPINGS"
FULL_CONFIRMATION = "RESET-ALL-EXCEPT-ADMINS"
CUTOVER_MARKER = "nec_20261202_prelaunch_cleanup"
FULL_MARKER = "nec_20261204_full_prelaunch_reset"
# Child rows first; never disable foreign keys or use TRUNCATE / DROP.
CLEAR_TABLES = (
    "refunds", "printer_release_codes", "otps", "print_jobs", "payments",
    "orders", "discovered_printers", "printers", "print_servers",
    "idempotency_keys", "email_notifications",
)
PRESERVED_TABLES = ("users", "departments", "platform_settings", "documents", "audit_logs")
# documents must follow orders (orders.document_id references documents.id).
FULL_CLEAR_TABLES = CLEAR_TABLES + (
    "storage_reservations", "documents", "refresh_tokens", "guest_sessions",
    "email_challenges", "security_counters", "audit_logs",
)
FULL_PRESERVED_TABLES = ("departments", "platform_settings")
ADMIN_ROLES = ("ADMIN", "SUPER_ADMIN")
# Upload, conversion and print-output folders under STORAGE_ROOT. Only their
# contents are removed; the folders keep their owner and mode for the container.
STORAGE_FOLDERS = ("documents", "temp", "quarantine", "printed_outputs", "processed_jobs")

SCOPES = {
    SCOPE: dict(confirmation=CONFIRMATION, marker=CUTOVER_MARKER, clear=CLEAR_TABLES,
                preserved=PRESERVED_TABLES, full=False),
    FULL_SCOPE: dict(confirmation=FULL_CONFIRMATION, marker=FULL_MARKER, clear=FULL_CLEAR_TABLES,
                     preserved=FULL_PRESERVED_TABLES, full=True),
}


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


def storage_entries(storage_dir):
    """Count removable entries per upload folder; refuse symlinked folders. O(entries)."""
    counts = {}
    for name in STORAGE_FOLDERS:
        folder = Path(storage_dir) / name
        if folder.is_symlink():
            raise ValueError(f"Storage folder {name} is a symlink; review it before cleanup.")
        counts[name] = sum(1 for _ in folder.iterdir()) if folder.is_dir() else 0
    return counts


def wipe_storage(storage_dir):
    """Remove the contents of each upload folder without following symlinks."""
    for name in STORAGE_FOLDERS:
        folder = Path(storage_dir) / name
        if not folder.is_dir() or folder.is_symlink():
            continue
        for entry in folder.iterdir():
            if entry.is_dir() and not entry.is_symlink():
                shutil.rmtree(entry)
            else:
                entry.unlink()


def inspect_plan(connection, scope=SCOPE, storage_dir=None):
    config = SCOPES[scope]
    clear, preserved = config["clear"], config["preserved"]
    inspector = inspect(connection)
    names = set(inspector.get_table_names())
    missing = (set(clear) | set(preserved) | {"security_migrations", "users"}) - names
    if missing:
        raise ValueError("Run current database migrations first; missing tables: " + ", ".join(sorted(missing)))
    # A new or custom table must never lose rows through an unreviewed cascade.
    # The full reset also deletes customer accounts, so references to users count.
    targets = set(clear) | ({"users"} if config["full"] else set())
    for name in names - set(clear):
        for foreign_key in inspector.get_foreign_keys(name):
            if foreign_key.get("referred_table") in targets:
                raise ValueError(f"Preserved table {name} references cleanup data; review its foreign key first.")
    dialect = connection.dialect.name
    if dialect in ("mysql", "mariadb"):
        if connection.scalar(text("SELECT @@FOREIGN_KEY_CHECKS")) != 1:
            raise ValueError("Foreign-key checks must be enabled.")
        engines = dict(connection.execute(text(
            "SELECT TABLE_NAME, ENGINE FROM information_schema.TABLES "
            "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE'"
        )).all())
        if any(str(engines.get(name, "")).upper() != "INNODB" for name in (*clear, "users")):
            raise ValueError("All cleanup tables must use transactional InnoDB storage.")
    elif connection.scalar(text("PRAGMA foreign_keys")) != 1:
        raise ValueError("Foreign-key checks must be enabled.")
    metadata = MetaData()
    reflected = {*clear, *preserved, "users", "security_migrations"}
    if config["full"] and "storage_budgets" in names:
        reflected.add("storage_budgets")
    metadata.reflect(bind=connection, only=sorted(reflected))
    markers = metadata.tables["security_migrations"]
    users = metadata.tables["users"]
    count = lambda table, *where: connection.scalar(select(func.count()).select_from(table).where(*where))
    plan = {
        "scope": scope,
        # Any completed reset protects the database from a second one.
        "cutover_completed": connection.scalar(select(func.count()).select_from(markers).where(
            markers.c.name.in_([CUTOVER_MARKER, FULL_MARKER]))) > 0,
        "delete_rows": {name: count(metadata.tables[name]) for name in clear},
        "preserved_rows": {name: count(metadata.tables[name]) for name in preserved},
    }
    if config["full"]:
        is_admin = users.c.role.in_(ADMIN_ROLES)
        plan["delete_rows"]["users (non-admin)"] = count(users, ~is_admin)
        plan["preserved_rows"]["users (admin)"] = count(users, is_admin)
        plan["storage_files"] = storage_entries(storage_dir) if storage_dir is not None else "not inspected"
    else:
        plan["storage_files"] = "preserved"
        plan["pending_email_notifications"] = "cleared to prevent stale transaction emails"
    return metadata, plan


def clear_production_data(database_url, storage_dir, backup_dir=None, *, apply=False,
                          services_stopped=False, confirmation=None, expected_database=None, scope=SCOPE):
    config = SCOPES[scope]
    if apply and (not services_stopped or confirmation != config["confirmation"] or backup_dir is None):
        raise ValueError("Apply requires --services-stopped, --backup-dir and --confirm " + config["confirmation"])
    engine = database_engine(database_url)
    try:
        with engine.connect() as connection:
            if expected_database is not None and (
                    engine.dialect.name not in ("mysql", "mariadb") or
                    connection.scalar(text("SELECT DATABASE()")) != expected_database):
                raise ValueError("The selected database differs from the running Achuppori database.")
            _, plan = inspect_plan(connection, scope, storage_dir)
        if not apply:
            return {"status": "preview", **plan}
        if plan["cutover_completed"]:
            raise ValueError("A pre-launch cleanup already ran. New transactions and mappings are protected.")
        if config["full"] and plan["preserved_rows"]["users (admin)"] == 0:
            raise ValueError("No ADMIN or SUPER_ADMIN account exists; the reset would lock out administration.")

        # The URL is shared with the actual DELETE target; a stale/unrelated
        # backup path supplied by an operator cannot satisfy this requirement.
        result = perform_backup(database_url, Path(storage_dir), Path(backup_dir), retention_days=36500)
        snapshot = Path(result["backup_path"])
        perform_restore(snapshot, database_url, Path(storage_dir), dry_run=True)
        print("Verified pre-cleanup backup: " + str(snapshot), file=sys.stderr)
        with engine.begin() as connection:
            metadata, current_plan = inspect_plan(connection, scope, storage_dir)
            if current_plan != plan:
                raise ValueError("Database row counts changed during backup; stop all writers and retry.")
            connection.execute(metadata.tables["security_migrations"].insert().values(name=config["marker"]))
            for name in config["clear"]:
                connection.execute(metadata.tables[name].delete())
            if config["full"]:
                users = metadata.tables["users"]
                connection.execute(users.delete().where(~users.c.role.in_(ADMIN_ROLES)))
                budgets = metadata.tables.get("storage_budgets")
                if budgets is not None:
                    # Per-owner budgets belonged to removed uploads; the global total restarts at zero.
                    connection.execute(budgets.delete().where(budgets.c.key != "global"))
                    connection.execute(budgets.update().values(bytes_used=0, documents=0))
            _, after = inspect_plan(connection, scope, storage_dir)
            if any(after["delete_rows"].values()) or after["preserved_rows"] != plan["preserved_rows"]:
                raise ValueError("Cleanup verification failed; transaction rolled back.")
        if config["full"]:
            # Files go only after the database commit; the verified backup holds both.
            try:
                wipe_storage(storage_dir)
            except OSError as error:
                raise ValueError("Database reset committed, but stored files could not all be removed "
                                 f"({type(error).__name__}). Remove the remaining upload files manually.") from error
            after["storage_files"] = storage_entries(storage_dir)
        return {"status": "cleared", "backup_path": str(snapshot), "removed_rows": plan["delete_rows"], **after}
    finally:
        engine.dispose()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--env-file", required=True, help="Private server dotenv file")
    parser.add_argument("--expect-database", help="Database name read from the existing API (required for apply)")
    parser.add_argument("--storage-dir", required=True, help="Host storage path, not /data/storage")
    parser.add_argument("--backup-dir", help="Root for a new encrypted pre-cleanup backup")
    parser.add_argument("--scope", required=True, choices=sorted(SCOPES))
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
                                       confirmation=args.confirm, expected_database=args.expect_database,
                                       scope=args.scope)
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
