"""Create or promote one super administrator without putting credentials in code or history.

Run from the backend folder so its private .env selects the database:

    cd backend
    $env:SUPER_ADMIN_EMAIL = "<email>"          # or pass --email
    python ../scripts/provision_super_admin.py   # prompts for the password twice

SUPER_ADMIN_PASSWORD may be set instead of the prompt for unattended use; clear it afterwards.
Other accounts, including existing administrators, are never modified. The email and
password are never printed.
"""
import argparse
import getpass
import os
import sys
from pathlib import Path

BACKEND = Path(__file__).resolve().parents[1] / "backend"
if str(BACKEND) not in sys.path:
    sys.path.insert(0, str(BACKEND))

MIN_PASSWORD = 8  # matches AdminUserCreate; longer is strongly recommended


def read_password() -> str:
    supplied = os.environ.get("SUPER_ADMIN_PASSWORD")
    if supplied:
        return supplied
    first = getpass.getpass("Password: ")
    if first != getpass.getpass("Repeat password: "):
        raise SystemExit("Passwords do not match; no changes made.")
    return first


def main() -> int:
    parser = argparse.ArgumentParser(description="Create or promote a super administrator.")
    parser.add_argument("--email", default=os.environ.get("SUPER_ADMIN_EMAIL", ""))
    parser.add_argument("--keep-password", action="store_true",
                        help="Promote an existing account without changing its password.")
    args = parser.parse_args()

    from app.schemas.auth import validate_email_address
    try:
        email = validate_email_address(args.email, institutional=False)
    except ValueError:
        raise SystemExit("Provide a valid email with --email or SUPER_ADMIN_EMAIL; no changes made.")

    from app.config.database import SessionLocal
    from app.config.security import hash_password
    from app.db.migrate import sync_schema
    from app.config.database import engine
    from app.db.models.user import User, UserRole

    sync_schema(engine)
    with SessionLocal() as db:
        user = db.query(User).filter(User.email == email).with_for_update().first()
        password = None if (user and args.keep_password) else read_password()
        if password is not None and len(password) < MIN_PASSWORD:
            raise SystemExit(f"Password must be at least {MIN_PASSWORD} characters; no changes made.")
        if user is None:
            user = User(email=email, full_name="Super Administrator", role=UserRole.SUPER_ADMIN,
                        password_hash=hash_password(password), is_active=True)
            db.add(user)
            outcome = "created"
        else:
            # Role, password, or activation changes bump auth_version and end old sessions.
            user.role = UserRole.SUPER_ADMIN
            user.is_active = True
            if password is not None:
                user.password_hash = hash_password(password)
            outcome = "promoted"
        db.flush()
        from app.services.audit_service import audit_service
        audit_service.log(db, action="SUPER_ADMIN_PROVISIONED", actor_type="SYSTEM", user_id=user.id,
                          entity_type="User", entity_id=str(user.id), meta_data={"outcome": outcome})
        db.commit()
        print(f"Super administrator {outcome} (user id {user.id}).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
