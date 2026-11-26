"""One customer-confirmed repeat after a terminal, reconciled print outcome."""
import uuid
from datetime import datetime, timedelta, timezone
from app.db.models.order import Order, OrderStatus
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.db.models.payment import Payment, PaymentStatus
from app.db.models.refund import Refund, RefundStatus
from app.db.models.document import Document
from app.services.document_retention import require_document
from app.services.storage_service import storage_service
from app.services.otp_service import otp_service
from app.services.audit_service import audit_service
from app.utils.errors import AppException


def request_reprint(db, order_id, confirmed):
    if confirmed is not True:
        raise AppException(422, "CONFIRMATION_REQUIRED", "Confirm that you did not receive this print.")
    order = db.query(Order).filter_by(id=order_id).with_for_update().populate_existing().first()
    if not order:
        raise AppException(404, "NOT_FOUND", "Order not found.")
    cfg = dict(order.print_settings or {})
    if cfg.get("customer_reprint_count", 0):
        raise AppException(409, "REPRINT_ALREADY_USED", "The free reprint has already been used. Contact the helpdesk.")
    created = order.created_at.replace(tzinfo=timezone.utc) if order.created_at.tzinfo is None else order.created_at
    if datetime.now(timezone.utc) >= created + timedelta(hours=24):
        raise AppException(410, "REPRINT_EXPIRED", "The 24-hour reprint period has ended. Contact the helpdesk.")
    job = db.query(PrintJob).filter_by(order_id=order.id).with_for_update().populate_existing().first()
    # Never reset a pending/submitted job: CUPS or journal reconciliation must finish first.
    if not job or job.status != PrintJobStatus.COMPLETED or order.status != OrderStatus.COMPLETED:
        raise AppException(409, "PRINT_REVIEW_REQUIRED", "The print outcome is not confirmed. Ask the attendant to check the existing job.")
    payment = db.query(Payment).filter_by(order_id=order.id).with_for_update().populate_existing().first()
    refund = db.query(Refund).filter_by(order_id=order.id).with_for_update().populate_existing().first()
    if not payment or payment.status != PaymentStatus.CAPTURED or (refund and refund.status != RefundStatus.NOT_REQUIRED):
        raise AppException(409, "REPRINT_PAYMENT_CONFLICT", "This payment is not eligible for a free reprint. Contact the helpdesk.")
    document = db.get(Document, order.document_id)
    require_document(document)
    if not storage_service.resolve_storage_key(document.storage_key).is_file():
        raise AppException(409, "DOCUMENT_MISSING", "Upload the same document again to recover this order.")
    previous = {"job_id": job.id, "cups_job_id": job.cups_job_id, "status": job.status.value}
    job.id = f"job_{uuid.uuid4().hex[:12]}"
    job.status = PrintJobStatus.QUEUED
    job.cups_job_id = None
    job.last_status_event = None
    job.error_code = None
    job.error_message = None
    job.completed_at = None
    job.retry_count = 0
    job.updated_at = datetime.now(timezone.utc)
    cfg["customer_reprint_count"] = 1
    cfg["previous_print_attempt"] = previous
    cfg["is_released"] = False
    cfg.pop("released_at", None)
    order.print_settings = cfg
    order.status = OrderStatus.WAITING_FOR_OTP
    order.updated_at = job.updated_at
    db.flush()
    otp_service.generate_and_store_otp(db, order.id)
    audit_service.log(db, action="CUSTOMER_REPRINT_REQUESTED", actor_type="CUSTOMER",
                      user_id=order.user_id, entity_type="Order", entity_id=order.id,
                      meta_data=previous, commit=False)
    db.commit()
    return {"orderId": order.id, "jobId": job.id, "status": "WAITING_FOR_OTP"}


def restore_document(db, order_id, document_id):
    from app.services.document_retention import expired
    order = db.query(Order).filter_by(id=order_id).with_for_update().populate_existing().first()
    if not order:
        raise AppException(404, "NOT_FOUND", "Order not found.")
    if order.status not in (OrderStatus.PAID, OrderStatus.JOB_QUEUED, OrderStatus.WAITING_FOR_OTP, OrderStatus.COMPLETED):
        raise AppException(409, "PRINT_REVIEW_REQUIRED", "This order cannot be changed while a print or refund is unresolved.")
    original = db.get(Document, order.document_id)
    replacement = db.get(Document, document_id)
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
    order.document_id = replacement.id
    audit_service.log(db, action="ORDER_DOCUMENT_RESTORED", actor_type="CUSTOMER", user_id=order.user_id,
                      entity_type="Order", entity_id=order.id,
                      meta_data={"original_document_id": original.id, "replacement_document_id": replacement.id})
    db.commit()
    return {"orderId": order.id, "status": "RESTORED"}
