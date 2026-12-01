"""Seed only the configured administrator; no demo infrastructure."""
from app.config.database import SessionLocal, engine
from app.config.settings import settings
from app.config.security import hash_password
from app.db.models.user import User, UserRole


def validate_admin():
    if not settings.ADMIN_EMAIL.strip() or len(settings.ADMIN_PASSWORD) < 12:
        raise RuntimeError("Set ADMIN_EMAIL and ADMIN_PASSWORD (at least 12 characters) before seeding/resetting.")


def create_initial_admin(db):
    """Create once; bootstrap credentials never modify an existing account."""
    email = settings.ADMIN_EMAIL.strip().lower()
    from sqlalchemy.exc import IntegrityError
    from app.db.models.security_state import SecurityMigration
    marker = "bootstrap_administrator_v1"
    if db.get(SecurityMigration, marker):
        return False
    try:
        with db.begin_nested():
            db.add(SecurityMigration(name=marker))
            db.flush()
    except IntegrityError:
        # Another startup already finished the one-time bootstrap.
        return False
    existing = db.query(User.id).filter(
        (User.email == email) | User.role.in_([UserRole.ADMIN, UserRole.SUPER_ADMIN])
    ).first()
    if existing is not None:
        db.commit()
        return False
    validate_admin()
    db.add(User(email=email, full_name=settings.ADMIN_NAME or "Platform Administrator",
                password_hash=hash_password(settings.ADMIN_PASSWORD),
                role=UserRole.ADMIN, is_active=True))
    db.commit()
    return True


def seed():
    validate_admin()
    from app.db.migrate import sync_schema
    sync_schema(engine)
    with SessionLocal() as db:
        created = create_initial_admin(db)
    print("Administrator created." if created else "Existing account preserved; bootstrap made no changes.")


if __name__ == "__main__":
    seed()
