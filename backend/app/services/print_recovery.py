"""Document restoration for orders with system-recorded missing files."""
from datetime import datetime, timedelta, timezone
from app.db.models.order import Order, OrderStatus
from app.db.models.document import Document
from app.services.document_retention import require_document
from app.services.storage_service import storage_service
from app.services.audit_service import audit_service
from app.utils.errors import AppException


def restore_document(db, order_id, document_id):
    from app.services.document_retention import expired
    order = db.query(Order).filter_by(id=order_id).with_for_update().populate_existing().first()
    if not order:
        raise AppException(404, "NOT_FOUND", "Order not found.")
    if order.status not in (OrderStatus.PAID, OrderStatus.JOB_QUEUED, OrderStatus.WAITING_FOR_OTP, OrderStatus.COMPLETED):
        raise AppException(409, "PRINT_REVIEW_REQUIRED", "This order cannot be changed while a print or refund is unresolved.")
    original = db.get(Document, order.document_id)
    replacement = db.query(Document).filter_by(id=document_id).with_for_update().populate_existing().first()
    if expired(original):
        raise AppException(410, "DOCUMENT_EXPIRED", "The document retention period has ended. Contact the helpdesk.")
    require_document(replacement)
    if replacement.id == original.id or replacement.sha256 != original.sha256 or replacement.page_count != original.page_count or replacement.mime_type != original.mime_type:
        raise AppException(409, "DOCUMENT_MISMATCH", "Choose the exact same file used for this order.")
    if storage_service.resolve_storage_key(original.storage_key).is_file():
        raise AppException(409, "DOCUMENT_AVAILABLE", "The original document is still available.")
    if not storage_service.resolve_storage_key(replacement.storage_key).is_file():
        raise AppException(409, "DOCUMENT_MISSING", "Upload the same document again.")
    # Restoring bytes must never renew retention or change the paid page selection.
    replacement.expires_at = original.expires_at or original.created_at + timedelta(hours=24)
    # The paid order's hold moves to the restored copy.
    replacement.retention_hold = bool(original.retention_hold)
    # Another paid order sharing the original keeps its hold, so it can still be restored.
    from app.services.document_retention import needed_by_other_order
    if not needed_by_other_order(db, original, order.id):
        original.retention_hold = False
    settings_copy = dict(order.print_settings or {})
    settings_copy.pop("document_missing_reported_at", None)
    order.print_settings = settings_copy
    order.document_id = replacement.id
    audit_service.log(db, action="ORDER_DOCUMENT_RESTORED", actor_type="CUSTOMER", user_id=order.user_id,
                      entity_type="Order", entity_id=order.id,
                      meta_data={"original_document_id": original.id, "replacement_document_id": replacement.id})
    db.commit()
    return {"orderId": order.id, "status": "RESTORED"}
