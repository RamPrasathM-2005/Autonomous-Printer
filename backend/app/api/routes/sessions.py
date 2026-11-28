import uuid
from datetime import datetime, timedelta, timezone
from fastapi import APIRouter, Depends, Request, Response
from sqlalchemy.orm import Session
from app.db.session import get_db
from app.api.customer_access import identity
from app.config.security import hash_token
from app.db.models.revoked_session import RevokedSession

router = APIRouter(prefix="/api/sessions", tags=["Customer Sessions"])

@router.post("", status_code=201)
def start_session(request: Request, response: Response, db: Session = Depends(get_db)):
    """Provides a customer session token for frontend state and rate tracking."""
    from app.db.models.security_state import GuestSession
    from app.utils.rate_limit import auth_limiter
    auth_limiter.check(('guest-issue', request.client.host if request.client else 'unknown'), 3000, 300, db=db)
    existing = request.headers.get('x-customer-session', '') if request.query_params.get('migrate') == 'true' else ''
    if existing:
        token, _ = identity(request, db)
    else:
        token = f"sess_{uuid.uuid4().hex}"
    expires = datetime.now(timezone.utc) + timedelta(days=30)
    record = db.get(GuestSession, hash_token(token))
    if record:
        expires = record.expires_at.replace(tzinfo=timezone.utc)
    else:
        db.add(GuestSession(token_hash=hash_token(token), expires_at=expires))
    db.commit()
    from app.api.browser_session import browser_request, check_origin, cookie
    if browser_request(request):
        check_origin(request)
        cookie(response, 'guest', token, 30 * 86400)
        token = 'sess_browser_cookie_reference'
    return {"token": token, "expiresAt": expires.isoformat()}

@router.delete("/current")
def end_session(request: Request, db: Session = Depends(get_db)):
    """Revokes current customer session."""
    session, user = identity(request, db)
    if session:
        token_hash = hash_token(session)
        if not db.get(RevokedSession, token_hash):
            db.add(RevokedSession(token_hash=token_hash))
            db.commit()
    return {"status": "ended"}
