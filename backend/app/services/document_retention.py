"""Document availability rules.

An uploaded document is kept for 24 hours. Payment places a hold on the order's
document so it stays until the print is taken; completion releases the hold and
schedules deletion after PRINTED_DOCUMENT_RETENTION_HOURS.
"""
import logging
from datetime import datetime, timedelta, timezone
from app.db.models.document import DocumentStatus
from app.utils.errors import AppException

logger = logging.getLogger(__name__)

UPLOAD_RETENTION = timedelta(hours=24)
# Orders whose paid document must survive until the print is taken.
HELD_ORDER_STATUSES = ("PAID", "JOB_QUEUED", "WAITING_FOR_OTP", "RELEASED", "PRINTING")


def _utc(value):
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value


def expired(document):
    if document is None:
        return True
    if document.retention_hold:
        return False
    if document.expires_at and document.status == DocumentStatus.CLEANUP_PENDING:
        # Printed: the post-print window applies even when upload was days ago.
        return datetime.now(timezone.utc) >= _utc(document.expires_at)
    deadline = _utc(document.created_at) + UPLOAD_RETENTION
    if document.expires_at:
        deadline = min(deadline, _utc(document.expires_at))
    return datetime.now(timezone.utc) >= deadline


def require_document(document):
    if expired(document):
        raise AppException(410, "DOCUMENT_EXPIRED", "The document retention period has ended. Contact the helpdesk about this order.")
    if document.status in (DocumentStatus.DELETED, DocumentStatus.EXPIRED):
        raise AppException(409, "DOCUMENT_MISSING", "Upload the same document again to recover this order.")


def file_present(document):
    from app.services.storage_service import storage_service
    if document is None or not document.storage_key:
        return False
    try:
        return storage_service.resolve_storage_key(document.storage_key).is_file()
    except Exception:
        return False


def document_available(document):
    """The record is retained, not deleted, and its bytes are on disk."""
    return (document is not None and not expired(document)
            and document.status not in (DocumentStatus.DELETED, DocumentStatus.EXPIRED)
            and file_present(document))


def hold(document):
    """Keep a paid order's document until its print is taken."""
    if document is not None:
        document.retention_hold = True


def needed_by_other_order(db, document, order_id, include_unpaid=False):
    """True when another paid, unprinted order still prints this same document.

    One upload can back several orders. Finishing or cancelling one of them must not
    start deletion of a file the others have paid for. include_unpaid also counts
    orders still awaiting payment. O(k) in orders for the document.
    """
    from app.db.models.order import Order, OrderStatus
    if document is None:
        return False
    statuses = [OrderStatus(value) for value in HELD_ORDER_STATUSES + (("CREATED",) if include_unpaid else ())]
    return db.query(Order.id).filter(Order.document_id == document.id, Order.id != order_id,
                                     Order.status.in_(statuses)).first() is not None


def release_hold(db, document, order_id):
    """Drop the paid hold for order_id unless another held order shares the document.

    Returns True when the hold was released and the caller may schedule deletion.
    """
    if document is None or needed_by_other_order(db, document, order_id):
        return False
    document.retention_hold = False
    return True


def release_after_print(document, now=None, db=None, order_id=None):
    """Schedule deletion of a printed document."""
    from app.config.settings import settings
    if document is None:
        return
    if db is not None and not release_hold(db, document, order_id):
        return
    now = now or datetime.now(timezone.utc)
    document.retention_hold = False
    document.expires_at = now + timedelta(hours=settings.PRINTED_DOCUMENT_RETENTION_HOURS)
    if document.status == DocumentStatus.ACTIVE:
        document.status = DocumentStatus.CLEANUP_PENDING


def report_missing(db, order, document, stage):
    """Record a paid order whose document is unavailable (once per order)."""
    from app.services.audit_service import audit_service
    cfg = dict(order.print_settings or {})
    if cfg.get("document_missing_reported_at"):
        return
    cfg["document_missing_reported_at"] = datetime.now(timezone.utc).isoformat()
    order.print_settings = cfg
    audit_service.log(db, action="PAID_DOCUMENT_UNAVAILABLE", actor_type="SYSTEM",
                      user_id=order.user_id, entity_type="Order", entity_id=order.id,
                      meta_data={"document_id": getattr(document, "id", None), "stage": stage})
    logger.error("Paid order %s has no available document (stage=%s)", order.id, stage)


def require_printable(db, order, document, stage):
    """Raise a recoverable error when a paid order's file is missing.

    The order, payment and release code are left unchanged so the customer can
    upload the same file again or cancel for a refund.
    """
    if document_available(document):
        return
    report_missing(db, order, document, stage)
    db.commit()
    if document is not None and expired(document):
        require_document(document)
    raise AppException(409, "DOCUMENT_MISSING",
                       "Document unavailable. Open your order to upload it again or cancel for a refund.")


def backfill_holds(db):
    """Hold documents of paid orders created before retention holds existed."""
    from app.db.models.document import Document
    from app.db.models.order import Order, OrderStatus
    statuses = [OrderStatus(value) for value in HELD_ORDER_STATUSES]
    ids = [row[0] for row in db.query(Order.document_id).filter(Order.status.in_(statuses)).all()]
    if ids:
        (db.query(Document)
         .filter(Document.id.in_(ids), Document.retention_hold.isnot(True),
                 Document.status.in_((DocumentStatus.ACTIVE, DocumentStatus.CLEANUP_PENDING)))
         .update({Document.retention_hold: True}, synchronize_session=False))
    db.commit()
