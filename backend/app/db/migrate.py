import argparse
import sys
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

from sqlalchemy import inspect, text
from app.config.database import engine
from app.db.base import Base


def sync_schema(target_engine):
    """Add missing model columns; fail visibly if a schema upgrade cannot complete."""
    Base.metadata.create_all(bind=target_engine)
    inspector = inspect(target_engine)
    quote = target_engine.dialect.identifier_preparer.quote
    with target_engine.begin() as connection:
        if target_engine.dialect.name in ("mysql", "mariadb") and inspector.has_table("users"):
            columns = {col["name"]: col for col in inspector.get_columns("users")}
            if "password_hash" in columns and not columns["password_hash"].get("nullable", True):
                connection.execute(text("ALTER TABLE users MODIFY COLUMN password_hash VARCHAR(255) NULL"))
        for table_name, table in Base.metadata.tables.items():
            existing = {col["name"] for col in inspector.get_columns(table_name)}
            for column in table.columns:
                if column.name in existing:
                    continue
                column_type = column.type.compile(dialect=target_engine.dialect)
                # Existing rows need an explicit data migration before tightening
                # newly added required columns. Optional ownership/journal columns
                # can safely be added to existing SQLite and MySQL installations.
                statement = f"ALTER TABLE {quote(table_name)} ADD COLUMN {quote(column.name)} {column_type} NULL"
                connection.execute(text(statement))
        if inspector.has_table("printers"):
            connection.execute(text("UPDATE printers SET has_mismatch = 0 WHERE has_mismatch IS NULL"))
            connection.execute(text("UPDATE printers SET is_enabled = 1 WHERE is_enabled IS NULL"))
            connection.execute(text("UPDATE printers SET is_active = 0 WHERE is_active IS NULL"))
            connection.execute(text("UPDATE printers SET supports_color = 1 WHERE supports_color IS NULL"))
            connection.execute(text("UPDATE printers SET supports_duplex = 1 WHERE supports_duplex IS NULL"))


def migrate(target_engine=None, *, schema_only=False):
    """Upgrade offline, before API/worker start; never bootstrap credentials."""
    target_engine = target_engine or engine
    if not schema_only:
        from app.utils.crypto import keyring
        keyring()
    sync_schema(target_engine)
    if not schema_only:
        from sqlalchemy.orm import Session
        from app.services.security_migration import migrate_security_state, migrate_guest_owners
        from app.services.storage_budget import migrate_storage_budget
        with Session(target_engine) as db:
            migrate_security_state(db)
            migrate_storage_budget(db)
            migrate_guest_owners(db)
            from app.services.document_retention import backfill_holds
            backfill_holds(db)
    print("Database schema synchronized." if schema_only else
          "Database schema, release-code security and storage budgets migrated successfully.")


def main(argv=None):
    parser = argparse.ArgumentParser(description='Offline Achuppori database upgrade.')
    parser.add_argument('--schema-only', action='store_true',
                        help='Add tables/columns before the separately authorized dummy-data cleanup.')
    args = parser.parse_args(argv)
    try:
        migrate(schema_only=args.schema_only)
    except Exception as exc:
        # Driver exceptions can contain SQL parameters and private data. The
        # operator can diagnose using the private DB without logging them here.
        print(f'Database migration failed ({type(exc).__name__}). Keep services stopped; '
              'check database permissions and historical OTP keys before retrying.', file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
