"""Ownership checks for both signed-in customers and anonymous session holders."""
from datetime import datetime, timezone
import hmac
import re
from fastapi import Depends, Request
from sqlalchemy.orm import Session
from app.db.session import get_db
from app.config.security import decode_token
from app.config.security import hash_token, guest_owner
from app.db.models.revoked_session import RevokedSession
from app.db.models.order import Order
from app.db.models.document import Document
from app.db.models.user import User, UserRole
from app.utils.errors import AppException


def identity(request: Request, db: Session):
    authorization = request.headers.get("authorization", "")
    bearer = authorization[7:].strip() if authorization.lower().startswith("bearer ") else ""
    session = request.headers.get("x-customer-session", "").strip() or bearer
    if len(session) > 512:
        raise AppException(422, "VALIDATION_ERROR", "Invalid customer session.")
    payload = decode_token(bearer) if bearer else None
    if session and session != bearer and not re.fullmatch(r"sess_[A-Za-z0-9_-]{16,128}", session):
        raise AppException(422, "VALIDATION_ERROR", "Invalid customer session format.")
    if bearer.startswith('sess_') and not re.fullmatch(r"sess_[A-Za-z0-9_-]{16,128}", bearer):
        raise AppException(422, "VALIDATION_ERROR", "Invalid customer session format.")
    user = None
    if payload and payload.get("type") == "access":
        from app.config.security import require_live_session
        require_live_session(db, payload)
        try:
            user = db.get(User, int(payload["sub"]))
        except (KeyError, ValueError, TypeError):
            pass
        if user and not user.is_active:
            user = None
        if user and user.role in (UserRole.ADMIN, UserRole.SUPER_ADMIN):
            if payload.get('role') not in ('ADMIN', 'SUPER_ADMIN'):
                raise AppException(401, 'ADMIN_SIGN_IN_REQUIRED', 'Sign in again with administrator credentials.')
            deadline = payload.get("admin_session_exp")
            if not isinstance(deadline, (int, float)) or deadline <= datetime.now(timezone.utc).timestamp():
                raise AppException(401, "SESSION_EXPIRED", "Administrator session expired. Please sign in.")
    if bearer and not bearer.startswith("sess_") and not user:
        raise AppException(401, "UNAUTHENTICATED", "Invalid or inactive customer account.")
    if not session and not user:
        raise AppException(401, "UNAUTHENTICATED", "Start a customer session to continue.")
    if session.startswith('sess_'):
        from app.db.models.security_state import GuestSession
        guest = db.get(GuestSession, hash_token(session))
        if not guest or guest.revoked or guest.expires_at.replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc):
            raise AppException(401, 'SESSION_EXPIRED', 'Start a new customer session.')
    if session and db.get(RevokedSession, hash_token(session)):
        raise AppException(401, "SESSION_REVOKED", "This customer session has ended.")
    return session, user


def check_owner(resource, session, user):
    if resource is None:
        raise AppException(404, "NOT_FOUND", "Record not found.")
    if user and (resource.user_id == user.id or user.role in (UserRole.ADMIN, UserRole.SUPER_ADMIN)):
        return
    # A guest session proves ownership only of guest records. Account-owned records also
    # carry the browser's guest session, which outlives sign-out on a shared computer, so
    # they always require that account's own credentials.
    if resource.user_id is not None:
        raise AppException(404, "NOT_FOUND", "Record not found for this customer.")
    owner_session = (resource.print_settings or {}).get("session_token") if isinstance(resource, Order) else resource.session_token
    if owner_session and session and hmac.compare_digest(owner_session, guest_owner(session)):
        return
    raise AppException(404, "NOT_FOUND", "Record not found for this customer.")


def require_account(request: Request, db: Session = Depends(get_db)) -> User:
    """Uploads may start before sign-in. Ordering and paying need an account."""
    _, user = identity(request, db)
    if not user:
        raise AppException(401, "UNAUTHENTICATED", "Sign in to continue.")
    return user


async def customer_access(request: Request, db: Session = Depends(get_db)):
    session, user = identity(request, db)
    order_ids = []
    doc_ids = []
    for candidate in (request.path_params.get("order_id"), request.query_params.get("order_id")):
        if candidate:
            order_ids.append(candidate)
    for candidate in (request.path_params.get("document_id"), request.query_params.get("document_id")):
        if candidate:
            doc_ids.append(candidate)

    route_path = getattr(request.scope.get("route"), "path", request.url.path)
    if request.method == "POST" and route_path != "/api/documents/upload":
        raw_body = await request.body()
        if not raw_body:
            payload = {}
        else:
            try:
                payload = await request.json()
            except ValueError:
                raise AppException(422, "VALIDATION_ERROR", "Invalid JSON request body.")
        if not isinstance(payload, dict):
            raise AppException(422, "VALIDATION_ERROR", "Request body must be a JSON object.")
        # Collect every alias rather than short-circuiting so mismatched query/body/alias IDs cannot bypass ownership.
        for key in ("orderId", "order_id"):
            if key in payload and payload[key] is not None and payload[key] != "":
                order_ids.append(payload[key])
        for key in ("documentId", "document_id"):
            if key in payload and payload[key] is not None and payload[key] != "":
                doc_ids.append(payload[key])
        items = payload.get("items") or []
        if isinstance(items, list):
            for item in items:
                if isinstance(item, dict):
                    for key in ("documentId", "document_id"):
                        if key in item and item[key] is not None and item[key] != "":
                            doc_ids.append(item[key])

    checked_docs = set()
    for doc_id in doc_ids:
        if not isinstance(doc_id, str):
            raise AppException(422, "VALIDATION_ERROR", "Invalid document identifier.")
        if doc_id not in checked_docs:
            checked_docs.add(doc_id)
            check_owner(db.get(Document, doc_id), session, user)

    checked_orders = set()
    for order_id in order_ids:
        if not isinstance(order_id, str):
            raise AppException(422, "VALIDATION_ERROR", "Invalid order identifier.")
        if order_id not in checked_orders:
            checked_orders.add(order_id)
            check_owner(db.get(Order, order_id), session, user)
