"""Document availability is bounded independently of order/payment history."""
from datetime import datetime, timedelta, timezone
from app.db.models.document import DocumentStatus
from app.utils.errors import AppException


def expired(document):
    if document is None:
        return True
    created = document.created_at.replace(tzinfo=timezone.utc) if document.created_at.tzinfo is None else document.created_at
    deadline = created + timedelta(hours=24)
    if document.expires_at:
        explicit = document.expires_at.replace(tzinfo=timezone.utc) if document.expires_at.tzinfo is None else document.expires_at
        deadline = min(deadline, explicit)
    return datetime.now(timezone.utc) >= deadline


def require_document(document):
    if expired(document):
        raise AppException(410, "DOCUMENT_EXPIRED", "The document retention period has ended. Contact the helpdesk about this order.")
    if document.status in (DocumentStatus.DELETED, DocumentStatus.EXPIRED):
        raise AppException(409, "DOCUMENT_MISSING", "Upload the same document again to recover this order.")
