import secrets
import uuid
import threading
import hmac
from functools import wraps
from datetime import datetime, timezone, timedelta
from typing import Tuple, Optional, Dict, Any
from sqlalchemy.orm import Session
from fastapi import status
from app.services.email_service import email_service

from app.config.settings import settings
from app.config.security import (
    hash_password,
    verify_password,
    create_access_token,
    create_refresh_token,
    hash_token,
    decode_token,
)
from app.db.models.user import User, UserRole
from app.db.models.refresh_token import RefreshToken
from app.schemas.auth import (
    RegisterRequest,
    LoginRequest,
    StudentRegisterRequest,
    StudentLoginRequest,
    UpdateProfileRequest,
)
from app.utils.errors import AppException

_email_lock = threading.RLock()
# Several codes can be sent at once, within what a mail provider accepts from one account.
_email_slots = threading.BoundedSemaphore(5)


def serialized_email_operation(function):
    @wraps(function)
    def locked(*args, **kwargs):
        with _email_lock:
            return function(*args, **kwargs)
    return locked

class AuthService:
    @staticmethod
    def register(db: Session, req: RegisterRequest) -> User:
        AuthService.verify_email_otp(req.email, req.otp, purpose="signup", db=db)
        existing = db.query(User).filter(User.email == req.email.lower()).first()
        if existing:
            raise AppException(
                status_code=status.HTTP_400_BAD_REQUEST,
                error_code="EMAIL_EXISTS",
                message="A user with this email address already exists."
            )

        user = User(
            email=req.email.lower(),
            full_name=req.full_name,
            password_hash=hash_password(req.password),
            role=UserRole.USER,
            is_active=True
        )
        db.add(user)
        db.commit()
        db.refresh(user)
        return user

    _email_otps: Dict[str, Dict[str, Any]] = {}

    @classmethod
    def send_email_otp(cls, db: Session, email: str, purpose: str = "login") -> str:
        clean_email, clean_purpose, otp, code_hash = cls._create_email_challenge(db, email, purpose)
        # Mail delivery takes seconds. Holding the lock here would make every student wait in line.
        # A slow mail server must not hold every request thread either.
        sent = False
        if _email_slots.acquire(timeout=10):
            try:
                sent = email_service.send_otp(clean_email, otp, clean_purpose)
            finally:
                _email_slots.release()
        if not sent:
            from sqlalchemy import update
            from app.db.models.security_state import EmailChallenge
            # Withdraw only this code, never a newer one.
            db.execute(update(EmailChallenge).where(EmailChallenge.email == clean_email,
                EmailChallenge.code_hash == code_hash).values(consumed=True))
            db.commit()
            raise AppException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                error_code="EMAIL_DELIVERY_FAILED",
                message="Could not send the verification email. Please try again shortly."
            )
        return otp

    @classmethod
    @serialized_email_operation
    def _create_email_challenge(cls, db: Session, email: str, purpose: str) -> Tuple[str, str, str, str]:
        clean_email = email.strip().lower()
        clean_purpose = (purpose or "login").lower().strip()
        if clean_purpose not in {"login", "signup"}:
            raise AppException(422, "VALIDATION_ERROR", "Invalid verification purpose.")
        now = datetime.now(timezone.utc)
        # Check existing user registration status
        existing_user = db.query(User).filter(User.email == clean_email).first()

        if clean_purpose == "login":
            if not existing_user:
                raise AppException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    error_code="USER_NOT_FOUND",
                    message="No account found with this email address. Please sign up first."
                )
            if not existing_user.is_active:
                raise AppException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    error_code="USER_INACTIVE",
                    message="Account has been deactivated. Please contact your administrator."
                )
            if existing_user.role != UserRole.USER:
                raise AppException(403, "ADMIN_PASSWORD_REQUIRED", "Use administrator password sign-in.")
        elif clean_purpose == "signup":
            if existing_user:
                raise AppException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    error_code="EMAIL_EXISTS",
                    message="An account with this email address already exists. Please sign in."
                )

        now = datetime.now(timezone.utc)
        from app.db.models.security_state import EmailChallenge
        from app.utils.rate_limit import auth_limiter
        from app.utils.crypto import hash_release_code
        auth_limiter.check(('email-send', clean_email), 3, 300, db=db)
        otp = f"{secrets.randbelow(900000) + 100000}"
        record = db.get(EmailChallenge, clean_email)
        if record is None:
            record = EmailChallenge(email=clean_email)
            db.add(record)
        code_hash = hash_release_code('email:' + clean_email + ':' + otp)
        record.code_hash = code_hash
        record.purpose = clean_purpose
        record.expires_at = now + timedelta(minutes=5)
        record.attempts = 0
        record.consumed = False
        db.commit()
        return clean_email, clean_purpose, otp, code_hash

    @classmethod
    def verify_email_otp(cls, email: str, otp: str, consume: bool = True, purpose: str = None, db: Session = None) -> bool:
        from app.db.models.security_state import EmailChallenge
        from app.utils.crypto import hash_release_code
        from sqlalchemy import update
        if db is None:
            raise AppException(400, 'OTP_NOT_FOUND', 'No verification code was requested for this email.')
        clean_email = email.strip().lower()
        record = db.query(EmailChallenge).filter(EmailChallenge.email == clean_email).with_for_update().first()
        if not record or record.consumed:
            raise AppException(400, 'OTP_NOT_FOUND', 'No verification code was requested for this email.')
        if record.expires_at.replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc):
            raise AppException(400, 'OTP_EXPIRED', 'Request a new verification code.')
        if record.attempts >= 3:
            raise AppException(400, 'MAX_ATTEMPTS_EXCEEDED', 'Request a new verification code.')
        from app.utils.crypto import release_code_hashes
        candidates = release_code_hashes('email:' + clean_email + ':' + str(otp).strip(), '')
        expected = next((candidate for candidate in candidates if hmac.compare_digest(record.code_hash, candidate)), candidates[0])
        if not hmac.compare_digest(record.code_hash, expected) or (purpose and record.purpose != purpose):
            db.execute(update(EmailChallenge).where(EmailChallenge.email == clean_email).values(attempts=EmailChallenge.attempts + 1))
            db.commit()
            raise AppException(400, 'INVALID_OTP', 'Invalid verification code.')
        if consume:
            changed = db.execute(update(EmailChallenge).where(EmailChallenge.email == clean_email,
                EmailChallenge.consumed == False, EmailChallenge.code_hash == expected,
                EmailChallenge.attempts < 3).values(consumed=True)).rowcount
            if changed != 1:
                raise AppException(400, 'INVALID_OTP', 'Verification code already used.')
            db.commit()
        return True

    @staticmethod
    def _issue_tokens(db: Session, user: User, staff_assertion=None) -> Tuple[User, str, str, int]:
        is_admin = user.role in (UserRole.ADMIN, UserRole.SUPER_ADMIN)

        # Admin sessions have an absolute deadline that refresh cannot extend.
        # Student sessions: 60 min access token + 30 day refresh.
        if is_admin:
            access_expire = timedelta(minutes=settings.JWT_ADMIN_ACCESS_TOKEN_EXPIRE_MINUTES)
            refresh_expire_days = settings.JWT_ADMIN_SESSION_HOURS / 24
        else:
            access_expire = timedelta(minutes=settings.JWT_ACCESS_TOKEN_EXPIRE_MINUTES)
            refresh_expire_days = settings.JWT_REFRESH_TOKEN_EXPIRE_DAYS

        token_data = {"sub": str(user.id), "role": user.role.value, "ver": user.auth_version or 0, "jti": uuid.uuid4().hex}
        if is_admin:
            deadline = int((datetime.now(timezone.utc) + timedelta(hours=settings.JWT_ADMIN_SESSION_HOURS)).timestamp())
            from app.services import staff_access
            if staff_access.required():
                deadline = min(deadline, staff_access.verify_staff_identity(staff_assertion, user.email))
                token_data["staff_verified"] = True
            token_data["admin_session_exp"] = deadline
        access_token = create_access_token(token_data, expires_delta=access_expire)
        refresh_token = create_refresh_token(token_data, expires_delta=timedelta(days=refresh_expire_days))

        hashed_refresh = hash_token(refresh_token)
        expires_at = datetime.now(timezone.utc) + timedelta(days=refresh_expire_days)

        db_refresh = RefreshToken(
            user_id=user.id,
            token_hash=hashed_refresh,
            expires_at=expires_at,
            revoked=False
        )
        db.add(db_refresh)
        db.commit()

        expires_in = int(access_expire.total_seconds())
        return user, access_token, refresh_token, expires_in

    @classmethod
    @serialized_email_operation
    def student_register(
        cls,
        db: Session,
        req: "StudentRegisterRequest"
    ) -> Tuple[User, str, str, int]:
        clean_email = req.email.strip().lower()
        clean_roll = req.roll_number.strip().upper()

        if db.query(User).filter(User.email == clean_email).first():
            raise AppException(
                status_code=status.HTTP_400_BAD_REQUEST,
                error_code="EMAIL_EXISTS",
                message="An account with this email already exists. Please sign in."
            )

        if db.query(User).filter(User.roll_number == clean_roll).first():
            raise AppException(
                status_code=status.HTTP_400_BAD_REQUEST,
                error_code="ROLL_EXISTS",
                message="An account with this roll number already exists."
            )

        cls.verify_email_otp(clean_email, req.otp, consume=True, purpose="signup", db=db)

        # Resolve department ID and canonical name if department exists in catalog
        dept_id = None
        dept_name_resolved = req.department.strip() if req.department else None
        if req.department:
            from app.db.models.department import Department
            dept_text = req.department.strip()
            dept_match = db.query(Department).filter(
                (Department.name.ilike(dept_text)) | 
                (Department.code.ilike(dept_text)) |
                (Department.name.ilike(f"%{dept_text}%"))
            ).first()
            if not dept_match:
                import re
                code_match = re.search(r'\(([^)]+)\)', dept_text)
                if code_match:
                    code_extracted = code_match.group(1).strip()
                    dept_match = db.query(Department).filter(
                        (Department.code.ilike(code_extracted)) |
                        (Department.name.ilike(f"%{code_extracted}%"))
                    ).first()
            if dept_match:
                dept_id = dept_match.id
                dept_name_resolved = dept_match.name

        user = User(
            email=clean_email,
            roll_number=clean_roll,
            full_name=req.full_name.strip(),
            department=dept_name_resolved,
            department_id=dept_id,
            role=UserRole.USER,
            is_active=True
        )
        db.add(user)
        try:
            db.commit()
            db.refresh(user)
        except Exception:
            db.rollback()
            raise

        # User is securely persisted in the database; now consume the one-time verification code


        return cls._issue_tokens(db, user)

    @classmethod
    @serialized_email_operation
    def student_login(
        cls,
        db: Session,
        req: "StudentLoginRequest"
    ) -> Tuple[User, str, str, int]:
        target_email = req.email.strip().lower()
        if not target_email:
            raise AppException(
                status_code=status.HTTP_400_BAD_REQUEST,
                error_code="EMAIL_REQUIRED",
                message="Email address is required."
            )

        cls.verify_email_otp(target_email, req.otp, consume=True, purpose="login", db=db)

        user = db.query(User).filter(User.email == target_email).first()
        if not user:
            raise AppException(
                status_code=status.HTTP_404_NOT_FOUND,
                error_code="USER_NOT_FOUND",
                message="No account found with this email. Please sign up first."
            )

        if not user.is_active:
            raise AppException(
                status_code=status.HTTP_403_FORBIDDEN,
                error_code="USER_INACTIVE",
                message="Account has been deactivated."
            )

        if user.role != UserRole.USER:
            raise AppException(403, "ADMIN_PASSWORD_REQUIRED", "Use administrator password sign-in.")

        res = cls._issue_tokens(db, user)
        # Authentication succeeded; consume OTP

        return res

    @staticmethod
    def update_profile(
        db: Session,
        user: User,
        req: "UpdateProfileRequest"
    ) -> User:
        if req.full_name is not None and req.full_name.strip():
            user.full_name = req.full_name.strip()
        if req.department is not None and req.department.strip():
            dept_text = req.department.strip()
            user.department = dept_text
            from app.db.models.department import Department
            dept_match = db.query(Department).filter(
                (Department.name.ilike(dept_text)) | 
                (Department.code.ilike(dept_text)) |
                (Department.name.ilike(f"%{dept_text}%"))
            ).first()
            if not dept_match:
                import re
                code_match = re.search(r'\(([^)]+)\)', dept_text)
                if code_match:
                    code_extracted = code_match.group(1).strip()
                    dept_match = db.query(Department).filter(
                        (Department.code.ilike(code_extracted)) |
                        (Department.name.ilike(f"%{code_extracted}%"))
                    ).first()
            if dept_match:
                user.department_id = dept_match.id
                user.department = dept_match.name
        if req.email is not None and req.email.strip() and req.email.strip().lower() != (user.email or "").lower():
            clean_email = req.email.strip().lower()
            cls_otp = req.email_otp
            AuthService.verify_email_otp(clean_email, cls_otp or "", purpose="signup", db=db)
            existing = db.query(User).filter(User.email == clean_email, User.id != user.id).first()
            if existing:
                raise AppException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    error_code="EMAIL_EXISTS",
                    message="This email is already associated with another account."
                )
            user.email = clean_email
        db.commit()
        db.refresh(user)
        return user

    @classmethod
    def login(cls, db: Session, req: LoginRequest, admin_only: bool = False, staff_assertion=None) -> Tuple[User, str, str, int]:
        user = db.query(User).filter(User.email == req.email.lower()).first()
        if not user or not user.password_hash or not verify_password(req.password, user.password_hash):
            from app.utils.security_events import emit
            emit("authentication_failed")
            raise AppException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                error_code="UNAUTHENTICATED",
                message="Invalid email or password."
            )

        if not user.is_active:
            raise AppException(
                status_code=status.HTTP_403_FORBIDDEN,
                error_code="USER_INACTIVE",
                message="Account has been deactivated."
            )

        if admin_only and user.role not in (UserRole.ADMIN, UserRole.SUPER_ADMIN):
            raise AppException(
                status_code=status.HTTP_403_FORBIDDEN,
                error_code="FORBIDDEN",
                message="Administrator privileges required."
            )

        from app.config.security import pwd_context
        if not user.password_hash.startswith('$argon2') or pwd_context.check_needs_rehash(user.password_hash):
            user.password_hash = hash_password(req.password)
            db.commit()
        return cls._issue_tokens(db, user, staff_assertion)

    @staticmethod
    def refresh_access_token(db: Session, refresh_token_str: str) -> Tuple[str, str, int]:
        payload = decode_token(refresh_token_str)
        if not payload or payload.get("type") != "refresh":
            raise AppException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                error_code="INVALID_TOKEN",
                message="Invalid or expired refresh token."
            )

        hashed_token = hash_token(refresh_token_str)
        db_token = db.query(RefreshToken).filter(
            RefreshToken.token_hash == hashed_token,
            RefreshToken.revoked == False
        ).with_for_update().first()

        if not db_token:
            # A previously issued refresh token is evidence of reuse; revoke its family.
            previous = db.query(RefreshToken).filter(RefreshToken.token_hash == hashed_token).first()
            if previous and previous.revoked:
                from app.utils.security_events import emit
                emit("refresh_reused")
                AuthService.logout(db, refresh_token_str)
            raise AppException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                error_code="INVALID_TOKEN",
                message="Refresh token has been revoked or is invalid."
            )

        # Compare dates with timezone awareness
        db_token_expires = db_token.expires_at
        if db_token_expires.tzinfo is None:
            db_token_expires = db_token_expires.replace(tzinfo=timezone.utc)

        if db_token_expires < datetime.now(timezone.utc):
            raise AppException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                error_code="TOKEN_EXPIRED",
                message="Refresh token has expired."
            )

        user = db.query(User).filter(User.id == db_token.user_id).first()
        if not user or not user.is_active:
            raise AppException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                error_code="UNAUTHENTICATED",
                message="User not found or inactive."
            )

        is_admin = user.role in (UserRole.ADMIN, UserRole.SUPER_ADMIN)
        if is_admin:
            deadline = payload.get("admin_session_exp")
            remaining = deadline - datetime.now(timezone.utc).timestamp() if isinstance(deadline, (int, float)) else 0
            if remaining <= 0:
                raise AppException(401, "SESSION_EXPIRED", "Administrator session expired. Please sign in.")
            access_expire = timedelta(seconds=min(remaining, settings.JWT_ADMIN_ACCESS_TOKEN_EXPIRE_MINUTES * 60))
        else:
            access_expire = timedelta(minutes=settings.JWT_ACCESS_TOKEN_EXPIRE_MINUTES)
        from sqlalchemy import update
        from app.config.security import require_live_session
        require_live_session(db, payload)
        changed = db.execute(update(RefreshToken).where(
            RefreshToken.id == db_token.id, RefreshToken.revoked == False
        ).values(revoked=True)).rowcount
        if changed != 1:
            raise AppException(401, "INVALID_TOKEN", "Refresh token has already been used.")
        token_data = {"sub": str(user.id), "role": user.role.value,
                      "ver": user.auth_version or 0, "sid": payload.get("sid") or payload.get("jti"), "jti": uuid.uuid4().hex,
                      **({"admin_session_exp": deadline, "staff_verified": payload.get("staff_verified") is True} if is_admin else {})}
        new_access_token = create_access_token(token_data, expires_delta=access_expire)
        remaining_refresh = db_token_expires - datetime.now(timezone.utc)
        new_refresh_token = create_refresh_token(token_data, expires_delta=remaining_refresh)
        db.add(RefreshToken(user_id=user.id, token_hash=hash_token(new_refresh_token),
                            expires_at=db_token_expires, revoked=False))
        db.commit()
        expires_in = int(access_expire.total_seconds())
        return new_access_token, new_refresh_token, expires_in

    @staticmethod
    def logout(db: Session, refresh_token_str: str):
        hashed_token = hash_token(refresh_token_str)
        db_token = db.query(RefreshToken).filter(RefreshToken.token_hash == hashed_token).first()
        if db_token:
            from app.db.models.revoked_session import RevokedSession
            payload = decode_token(refresh_token_str)
            if payload:
                sid = payload.get("sid") or payload.get("jti")
                if sid:
                    key = hash_token("auth:" + sid)
                    if not db.get(RevokedSession, key):
                        db.add(RevokedSession(token_hash=key))
            db_token.revoked = True
            db.commit()

auth_service = AuthService()
