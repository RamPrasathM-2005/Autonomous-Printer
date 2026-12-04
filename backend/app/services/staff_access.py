"""Verify the college's staff-only Access application before issuing an admin session."""
from functools import lru_cache
import re

import jwt
from app.config.settings import settings
from app.utils.errors import AppException


def required():
    # Explicit operator opt-out wins; otherwise production always requires Access.
    if not settings.STAFF_ACCESS_REQUIRED:
        return False
    return (settings.ENVIRONMENT.lower() in ("production", "prod")
            or bool(settings.STAFF_ACCESS_TEAM or settings.STAFF_ACCESS_AUDIENCE))


@lru_cache(maxsize=2)
def _keys(issuer):
    return jwt.PyJWKClient(issuer + "/cdn-cgi/access/certs", timeout=4)


def verify_staff_identity(assertion, email):
    team = settings.STAFF_ACCESS_TEAM
    audience = settings.STAFF_ACCESS_AUDIENCE
    if not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", team) or not audience:
        raise AppException(503, "STAFF_SIGN_IN_UNAVAILABLE", "Staff sign-in is unavailable.")
    issuer = f"https://{team}.cloudflareaccess.com"
    if assertion and len(assertion) <= 16384:
        try:
            key = _keys(issuer).get_signing_key_from_jwt(assertion).key
            claims = jwt.decode(assertion, key, algorithms=["RS256"], issuer=issuer,
                                audience=audience, options={"require": ["exp", "iat", "sub", "email"]})
        except jwt.PyJWKClientConnectionError as exc:
            raise AppException(503, "STAFF_SIGN_IN_UNAVAILABLE", "Staff sign-in is unavailable.") from exc
        except jwt.PyJWTError:
            pass
        else:
            if (claims.get("type") == "app" and isinstance(claims["email"], str)
                    and claims["email"].casefold() == email.casefold()):
                return int(claims["exp"])
    raise AppException(403, "STAFF_VERIFICATION_REQUIRED", "Verify your staff identity to sign in.")
