import hashlib
import hmac
from datetime import datetime, timedelta, timezone
from typing import Optional, Any, Dict
import jwt
from jwt import InvalidTokenError
from argon2 import PasswordHasher
from argon2.exceptions import VerificationError, InvalidHashError
import bcrypt
from app.config.settings import settings

# Password hashing using argon2/bcrypt fallback
pwd_context = PasswordHasher()

def hash_password(password: str) -> str:
    return pwd_context.hash(password)

def verify_password(plain_password: str, hashed_password: str) -> bool:
    try:
        if hashed_password.startswith(('$2a$', '$2b$', '$2y$')):
            return bcrypt.checkpw(plain_password.encode(), hashed_password.encode())
        return pwd_context.verify(hashed_password, plain_password)
    except (VerificationError, InvalidHashError, ValueError):
        return False

def hash_token(token: str) -> str:
    """Computes SHA-256 hash of device tokens, refresh tokens, or OTPs."""
    return hashlib.sha256(token.encode('utf-8')).hexdigest()

def create_access_token(data: dict, expires_delta: Optional[timedelta] = None) -> str:
    to_encode = data.copy()
    now = datetime.now(timezone.utc)
    if expires_delta:
        expire = now + expires_delta
    else:
        expire = now + timedelta(minutes=settings.JWT_ACCESS_TOKEN_EXPIRE_MINUTES)
    to_encode.update({"exp": expire, "type": "access"})
    encoded_jwt = jwt.encode(to_encode, settings.JWT_SECRET_KEY, algorithm=settings.JWT_ALGORITHM)
    return encoded_jwt

def create_refresh_token(data: dict, expires_delta: Optional[timedelta] = None) -> str:
    to_encode = data.copy()
    now = datetime.now(timezone.utc)
    if expires_delta:
        expire = now + expires_delta
    else:
        expire = now + timedelta(days=settings.JWT_REFRESH_TOKEN_EXPIRE_DAYS)
    to_encode.update({"exp": expire, "type": "refresh"})
    encoded_jwt = jwt.encode(to_encode, settings.JWT_SECRET_KEY, algorithm=settings.JWT_ALGORITHM)
    return encoded_jwt

def decode_token(token: str) -> Optional[Dict[str, Any]]:
    try:
        payload = jwt.decode(token, settings.JWT_SECRET_KEY, algorithms=[settings.JWT_ALGORITHM],
                             options={"require": ["exp", "sub", "type"]})
        return payload
    except InvalidTokenError:
        return None

def verify_razorpay_signature(body: bytes, signature: str, secret: str) -> bool:
    if not isinstance(signature, str) or len(signature) != 64 or not signature.isascii():
        return False
    expected_signature = hmac.new(
        secret.encode('utf-8'),
        body,
        hashlib.sha256
    ).hexdigest()
    return hmac.compare_digest(expected_signature, signature)


def require_live_session(db, payload):
    from app.db.models.revoked_session import RevokedSession
    from app.utils.errors import AppException
    from app.db.models.user import User
    try:
        user = db.get(User, int(payload['sub']))
    except (ValueError, TypeError, KeyError):
        user = None
    from app.services import staff_access
    if (user and user.role.value in ("ADMIN", "SUPER_ADMIN") and staff_access.required()
            and payload.get("staff_verified") is not True):
        raise AppException(401, "STAFF_VERIFICATION_REQUIRED", "Sign in again with staff verification.")
    if user and payload.get('ver', 0) != (user.auth_version or 0):
        raise AppException(401, 'SESSION_REVOKED', 'Please sign in again.')
    sid = payload.get("sid") or payload.get("jti")
    if sid and db.get(RevokedSession, hash_token("auth:" + sid)):
        raise AppException(401, "SESSION_REVOKED", "Please sign in again.")


def guest_owner(token: str) -> str:
    """A stable ownership reference that cannot authenticate a browser."""
    return "guest:" + hash_token(token)
