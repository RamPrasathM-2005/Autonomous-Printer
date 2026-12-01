"""Administrative cancellation before a station claims a queued job."""
from datetime import datetime, timezone
from app.db.models.order import Order, OrderStatus
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.db.models.otp import OTP
from app.db.models.payment import Payment, PaymentStatus
from app.services.audit_service import audit_service
from app.services.refund_service import refund_service
from app.utils.errors import AppException


def cancel_queued_job(db, job_id, admin):
    candidate = db.get(PrintJob, job_id)
    if not candidate:
        raise AppException(404, "NOT_FOUND", "Print job not found.")
    from app.services.payment_service import payment_service
    order = payment_service.lock_order(db, candidate.order_id)
    job = db.query(PrintJob).filter_by(id=job_id).with_for_update().populate_existing().one()
    if job.status == PrintJobStatus.CANCELLED:
        # Repair cancellations made by older releases without a refund intent.
        payment = db.query(Payment).filter_by(order_id=order.id).first()
        if payment and payment.status == PaymentStatus.CAPTURED:
            refund_service.request_refund(db, order.id, "Administrator cancelled queued job")
            db.commit()
        return {"status": "CANCELLED", "jobId": job.id}
    if (job.status not in (PrintJobStatus.QUEUED, PrintJobStatus.RELEASED) or job.cups_job_id
            or order.status not in (OrderStatus.CREATED, OrderStatus.PAID, OrderStatus.JOB_QUEUED, OrderStatus.WAITING_FOR_OTP, OrderStatus.RELEASED)):
        raise AppException(409, "JOB_ALREADY_STARTED", "The station has already claimed this job. Check the printer queue before stopping it.")
    now = datetime.now(timezone.utc)
    for otp in db.query(OTP).filter_by(order_id=order.id, active=True).all():
        otp.active = False
    cfg = dict(order.print_settings or {})
    for value in cfg.get("printer_otps", {}).values():
        if isinstance(value, dict):
            value["active"] = False
    order.print_settings = cfg
    job.status = PrintJobStatus.CANCELLED
    job.error_code = "ADMIN_CANCELLED"
    job.error_message = "Cancelled by administrator before station submission."
    job.completed_at = now
    job.updated_at = now
    order.status = OrderStatus.CANCELLED
    order.updated_at = now
    audit_service.log(db, action="QUEUED_JOB_CANCELLED", user_id=admin.id, entity_type="PrintJob", entity_id=job.id)
    payment = db.query(Payment).filter_by(order_id=order.id).first()
    if payment and payment.status == PaymentStatus.CAPTURED:
        refund_service.request_refund(db, order.id, "Administrator cancelled queued job")
    # Cancellation, revoked release codes and the refund intent commit together.
    # The worker submits the request using its persisted idempotency key.
    db.commit()
    return {"status": "CANCELLED", "jobId": job.id}
