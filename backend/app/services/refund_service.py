import uuid
import re
import logging
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from sqlalchemy.orm import Session
from sqlalchemy import or_, and_
from fastapi import status

from app.db.models.order import Order, OrderStatus
from app.db.models.payment import Payment, PaymentStatus
from app.db.models.refund import Refund, RefundStatus
from app.utils.errors import AppException
from app.utils.state_machine import validate_order_transition, validate_refund_transition

log = logging.getLogger(__name__)
UNCERTAIN = "Gateway refund outcome needs review. Check Razorpay before retrying."
# A definitive gateway rejection: the refund was not created and is safe to retry.
REJECTED = "Gateway rejected refund: "
REVIEW = "Manual review required. "


def _release_refunded_document(db, order):
    from app.db.models.document import Document
    from app.services.document_retention import release_hold
    document = db.query(Document).filter_by(id=order.document_id).with_for_update().populate_existing().first()
    release_hold(db, document, order.id)


def _utc(value):
    return value.replace(tzinfo=timezone.utc) if value and value.tzinfo is None else value


def _gateway_rejection(exc):
    """Return the gateway's reason when Razorpay refused the request (HTTP 400)."""
    cause = exc.__cause__ if isinstance(exc, AppException) else exc
    try:
        from razorpay.errors import BadRequestError
    except ImportError:
        return None
    if isinstance(cause, BadRequestError):
        return (str(cause) or "Request rejected")[:200]
    return None


def _audit(db, action, order, refund, detail=None):
    from app.services.audit_service import audit_service
    audit_service.log(db, action=action, actor_type="SYSTEM", user_id=order.user_id if order else None,
                      entity_type="Refund", entity_id=refund.id,
                      meta_data={"order_id": refund.order_id, "amount": float(refund.amount),
                                 "attempt": refund.attempt_count or 0, "detail": detail})


def _submit(gateway, payment, refund):
    from app.services.payment_service import payment_service
    return payment_service._gateway_call(
        gateway.payment.refund, payment.razorpay_payment_id,
        {"amount": int(Decimal(str(refund.amount)) * 100),
         "notes": {"reason": refund.reason, "orderId": refund.order_id}},
        headers={"X-Refund-Idempotency": refund.id},
    )


class RefundService:
    @staticmethod
    def reconcile_pending(db):
        from app.services.payment_service import payment_service, PRE_RELEASE
        from app.services.order_service import order_service
        # Repair pre-upgrade dashboard refunds even if the webhook is never replayed.
        # Recheck under the order lock so release and cancellation cannot both win.
        stranded = db.query(Order.id).join(Refund, Refund.order_id == Order.id).join(
            Payment, Payment.id == Refund.payment_id
        ).filter(Payment.current_gateway(), Order.status.in_(PRE_RELEASE), Payment.order_id == Order.id,
                 Refund.razorpay_refund_id.isnot(None), Refund.amount == Payment.amount,
                 Refund.status.in_((RefundStatus.PROCESSING, RefundStatus.COMPLETED)))
        success = True
        for (order_id,) in stranded.limit(50).all():
            try:
                order = payment_service.lock_order(db, order_id)
                if order and stranded.filter(Order.id == order_id).with_for_update().first():
                    order_service.cancel_order(db, order_id, reason="Recovery of dashboard refund")
                else:
                    db.rollback()
            except Exception as exc:
                # A damaged job must not delay other customers' refunds.
                db.rollback()
                success = False
                log.warning("Dashboard refund repair deferred for %s (%s)", order_id, type(exc).__name__)
        # Older releases could stop after marking a job cancelled and before
        # creating its refund record. Recover these without another admin click.
        from app.db.models.print_job import PrintJob, PrintJobStatus
        orphan_ids = db.query(Order.id).join(Payment, Payment.order_id == Order.id).join(
            PrintJob, PrintJob.order_id == Order.id
        ).outerjoin(Refund, Refund.order_id == Order.id).filter(
            Order.status == OrderStatus.CANCELLED, PrintJob.status == PrintJobStatus.CANCELLED,
            Payment.current_gateway(), Payment.status == PaymentStatus.CAPTURED, Refund.id.is_(None)
        ).order_by(Order.id).limit(50).all()
        for (order_id,) in orphan_ids:
            order = payment_service.lock_order(db, order_id)
            if order and order.status == OrderStatus.CANCELLED:
                RefundService.request_refund(db, order_id, "Recovery of cancelled paid job")
            db.commit()
        pending = db.query(Refund.order_id, Refund.id).join(
            Payment, Payment.id == Refund.payment_id).filter(Payment.current_gateway(), or_(
            Refund.status == RefundStatus.PENDING,
            Refund.status == RefundStatus.PROCESSING,
            and_(Refund.status == RefundStatus.FAILED,
                 Refund.razorpay_refund_id == None,
                 Refund.error_message == UNCERTAIN),
            and_(Refund.status == RefundStatus.FAILED,
                 Refund.razorpay_refund_id == None,
                 Refund.error_message.like(REJECTED + "%"),
                 or_(Refund.next_attempt_at == None,
                     Refund.next_attempt_at <= datetime.now(timezone.utc))),
        )).all()
        if not pending:
            return success
        gateway = payment_service._gateway_client()
        for order_id, refund_id in pending:
            try:
                RefundService._reconcile_one(db, gateway, order_id, refund_id)
            except AppException as exc:
                db.rollback()
                if exc.error_code in ("REFUND_REVIEW_REQUIRED", "REFUND_NOT_ELIGIBLE"):
                    # Retrying cannot settle contradictory evidence. Staff see it in reconciliation.
                    RefundService._hold_for_review(db, order_id, refund_id, exc.message)
                elif exc.error_code != "REFUND_DELAYED":
                    success = False
                log.warning("Refund reconciliation deferred for %s (%s)", refund_id, exc.error_code)
            except Exception as exc:
                success = False
                db.rollback()
                log.warning("Refund reconciliation deferred for %s (%s)", refund_id, type(exc).__name__)
        return success

    @staticmethod
    def _reconcile_one(db, gateway, order_id, refund_id):
        from app.services.payment_service import payment_service
        # Use the same lock order as refund creation and refresh after waiting.
        order = payment_service.lock_order(db, order_id)
        refund = db.query(Refund).filter(Refund.id == refund_id).with_for_update().populate_existing().first()
        rejected = (refund is not None and refund.status == RefundStatus.FAILED and not refund.razorpay_refund_id
                    and (refund.error_message or "").startswith(REJECTED))
        if (not order or not refund or refund.status not in (RefundStatus.PENDING, RefundStatus.PROCESSING, RefundStatus.FAILED)
                or (refund.status == RefundStatus.FAILED and not rejected and
                    (refund.razorpay_refund_id or refund.error_message != UNCERTAIN))):
            db.rollback()
            return
        if rejected:
            due = _utc(refund.next_attempt_at)
            if due and due > datetime.now(timezone.utc):
                db.rollback()
                return
            # The gateway created nothing, so the same idempotent request is retried.
            validate_refund_transition(refund.status, RefundStatus.PENDING)
            refund.status = RefundStatus.PENDING
            db.commit()
            RefundService.process_refund(db, order_id, refund.reason)
            return
        if refund.status == RefundStatus.PENDING:
            # Never-submitted intents are durable even if the request or worker
            # stopped immediately after the cancellation transaction committed.
            RefundService.process_refund(db, order_id, refund.reason)
            return
        payment = db.get(Payment, refund.payment_id)
        if not payment or not payment.razorpay_payment_id:
            raise AppException(409, "REFUND_REVIEW_REQUIRED", "Refund payment evidence is missing.")
        if refund.razorpay_refund_id:
            entity = payment_service._gateway_call(gateway.refund.fetch, refund.razorpay_refund_id)
        else:
            result = payment_service._gateway_call(
                gateway.payment.fetch_multiple_refund, payment.razorpay_payment_id,
                {"count": 100},
            )
            if not isinstance(result, dict) or not isinstance(result.get("items"), list):
                raise AppException(502, "GATEWAY_UNAVAILABLE", "Unable to confirm refund status.")
            matches = [item for item in result.get("items", []) if
                       isinstance(item, dict) and
                       isinstance(item.get("notes"), dict) and
                       item["notes"].get("orderId") == order.id and
                       item.get("payment_id") == payment.razorpay_payment_id and
                       item.get("amount") == int(Decimal(str(refund.amount)) * 100) and
                       item.get("currency") == payment.currency and
                       re.fullmatch(r"rfnd_[A-Za-z0-9]+", str(item.get("id", "")))]
            if (not matches and result.get("items") == [] and refund.id.startswith("refi_")
                    and order.status in (OrderStatus.FAILED, OrderStatus.CANCELLED, OrderStatus.EXPIRED)
                    and payment.status == PaymentStatus.CAPTURED):
                # Only new records have a known idempotent first submission.
                # Never replay legacy or ambiguous gateway evidence.
                entity = _submit(gateway, payment, refund)
            elif len(matches) == 1:
                entity = matches[0]
            else:
                db.commit()
                return
        if (not isinstance(entity, dict) or not payment or
                not re.fullmatch(r"rfnd_[A-Za-z0-9]+", str(entity.get("id", ""))) or
                (refund.razorpay_refund_id and entity.get("id") != refund.razorpay_refund_id) or
                entity.get("status") not in ("pending", "processed", "failed") or
                entity.get("payment_id") != payment.razorpay_payment_id or
                entity.get("amount") != int(Decimal(str(refund.amount)) * 100) or
                entity.get("currency") != payment.currency):
            raise AppException(409, "REFUND_REVIEW_REQUIRED", "Gateway refund does not match the recorded payment.")
        refund.razorpay_refund_id = entity["id"]
        refund.status = RefundStatus.PROCESSING
        refund.error_message = None
        if entity.get("status") == "processed":
            refund.status = RefundStatus.COMPLETED
            refund.refund_completed_at = datetime.now(timezone.utc)
            payment.status = PaymentStatus.REFUNDED
            if order.status in (OrderStatus.CANCELLED, OrderStatus.FAILED, OrderStatus.EXPIRED):
                order.status = OrderStatus.REFUNDED
            _release_refunded_document(db, order)
        elif entity.get("status") == "failed":
            # Bank-side failure after acceptance; the same refund id cannot be reused.
            refund.status = RefundStatus.FAILED
            refund.error_message = "Gateway reports refund failed. Manual review required."
            _audit(db, "REFUND_FAILED_AT_GATEWAY", order, refund, entity.get("id"))
        db.commit()

    @staticmethod
    def _hold_for_review(db, order_id, refund_id, detail):
        refund = db.query(Refund).filter(Refund.id == refund_id).with_for_update().populate_existing().first()
        if refund and refund.status != RefundStatus.COMPLETED:
            refund.status = RefundStatus.FAILED
            refund.error_message = REVIEW + detail
            refund.next_attempt_at = None
            _audit(db, "REFUND_REVIEW_REQUIRED", db.get(Order, order_id), refund, detail)
        db.commit()

    @staticmethod
    def request_refund(db: Session, order_id: str, reason: str = "Print failed", amount=None) -> Refund:
        """Add a unique refund intent to the caller's transaction, without I/O or commit."""
        # Callers can mark a job/order failed in this same transaction with
        # autoflush disabled. Persist those changes before refreshing locks.
        db.flush()
        from app.services.payment_service import payment_service
        order = payment_service.lock_order(db, order_id)
        if not order:
            raise AppException(
                status_code=status.HTTP_404_NOT_FOUND,
                error_code="NOT_FOUND",
                message="Order not found for refund."
            )

        # Serialize against admin retry before checking refund/payment state.
        existing = db.query(Refund).filter(Refund.order_id == order_id).with_for_update().populate_existing().first()
        if existing and existing.status in (RefundStatus.COMPLETED, RefundStatus.PROCESSING):
            return existing
        if order.status not in (OrderStatus.FAILED, OrderStatus.CANCELLED, OrderStatus.EXPIRED):
            raise AppException(409, "REFUND_NOT_ELIGIBLE", "This order is not eligible for a refund.")

        payment = db.query(Payment).filter(Payment.order_id == order_id).first()
        if not payment or not payment.matches_gateway() or payment.status != PaymentStatus.CAPTURED:
            raise AppException(
                status_code=status.HTTP_400_BAD_REQUEST,
                error_code="REFUND_NOT_ELIGIBLE",
                message="Payment is not captured or does not exist for this order."
            )

        if not existing:
            refund_id = f"refi_{uuid.uuid4().hex}"
            refund = Refund(
                id=refund_id,
                order_id=order.id,
                payment_id=payment.id,
                # A partial refund covers only pages that did not print.
                amount=order.amount if amount is None else amount,
                reason=reason,
                status=RefundStatus.PENDING,
                refund_requested_at=datetime.now(timezone.utc)
            )
            db.add(refund)
            db.flush()
        else:
            refund = existing
            if refund.status == RefundStatus.NOT_REQUIRED:
                # An approved retry cancelled an unsubmitted refund. A later
                # confirmed print failure can create a fresh refund attempt.
                validate_refund_transition(refund.status, RefundStatus.PENDING)
                refund.status = RefundStatus.PENDING
                refund.reason = reason
                if amount is not None:
                    refund.amount = amount
                refund.error_message = None
                refund.refund_requested_at = datetime.now(timezone.utc)

        return refund

    @staticmethod
    def process_refund(db: Session, order_id: str, reason: str = "Print failed") -> Refund:
        refund = RefundService.request_refund(db, order_id, reason)
        if refund.status in (RefundStatus.COMPLETED, RefundStatus.PROCESSING):
            return refund
        order = db.get(Order, order_id)
        payment = db.get(Payment, refund.payment_id)

        # Process with Razorpay if payment_id exists
        if refund.status == RefundStatus.FAILED:
            raise AppException(409, "REFUND_REVIEW_REQUIRED", "Check the gateway for an existing refund before retrying.")
        validate_refund_transition(refund.status, RefundStatus.PROCESSING)
        refund.status = RefundStatus.PROCESSING
        # Commit the intent before sending; the worker can recover the same request.
        db.commit()

        # Test gateway payments also require a real gateway refund response.
        # Never invent a successful refund after a network error.
        if not payment.razorpay_payment_id:
            refund.status = RefundStatus.FAILED
            refund.error_message = "Captured payment has no gateway payment ID. Manual review required."
            db.commit()
            raise AppException(409, "REFUND_REVIEW_REQUIRED", refund.error_message)
        try:
            from app.services.payment_service import payment_service
            gateway = payment_service._gateway_client()
            response = _submit(gateway, payment, refund)
            # A worker may have recovered the gateway result while this request was in flight.
            order = db.query(Order).filter_by(id=order_id).with_for_update().populate_existing().one()
            db.refresh(refund, with_for_update=True)
            if refund.status == RefundStatus.COMPLETED:
                return refund
            rzp_refund_id = response.get("id")
            if (not re.fullmatch(r"rfnd_[A-Za-z0-9]+", str(rzp_refund_id or "")) or
                    response.get("payment_id") != payment.razorpay_payment_id or
                    response.get("amount") != int(Decimal(str(refund.amount)) * 100) or
                    response.get("currency") != payment.currency or
                    response.get("status") not in ("processed", "pending")):
                raise ValueError("Gateway refund response is incomplete")
            refund.razorpay_refund_id = rzp_refund_id
            if response["status"] == "pending":
                db.commit()
                db.refresh(refund)
                return refund
        except Exception as exc:
            db.rollback()
            db.refresh(refund, with_for_update=True)
            if refund.status == RefundStatus.COMPLETED or refund.razorpay_refund_id:
                return refund
            refund.status = RefundStatus.FAILED
            reason_text = _gateway_rejection(exc)
            if reason_text is None:
                refund.error_message = UNCERTAIN
                db.commit()
                raise AppException(502, "REFUND_FAILED", refund.error_message) from exc
            from app.config.settings import settings
            refund.attempt_count = (refund.attempt_count or 0) + 1
            if refund.attempt_count >= settings.REFUND_MAX_ATTEMPTS:
                refund.error_message = REVIEW + REJECTED + reason_text
                refund.next_attempt_at = None
                _audit(db, "REFUND_REVIEW_REQUIRED", order, refund, reason_text)
            else:
                refund.error_message = REJECTED + reason_text
                refund.next_attempt_at = datetime.now(timezone.utc) + timedelta(minutes=settings.REFUND_RETRY_MINUTES)
                if refund.attempt_count == 1:
                    _audit(db, "REFUND_REJECTED", order, refund, reason_text)
            log.error("Refund %s rejected by gateway (attempt %s)", refund.id, refund.attempt_count)
            db.commit()
            raise AppException(502, "REFUND_DELAYED",
                               "Refund could not be processed yet. It will be retried automatically.") from exc

        validate_refund_transition(refund.status, RefundStatus.COMPLETED)
        refund.status = RefundStatus.COMPLETED
        refund.razorpay_refund_id = rzp_refund_id
        refund.refund_completed_at = datetime.now(timezone.utc)

        payment.status = PaymentStatus.REFUNDED
        if order.status in [OrderStatus.FAILED, OrderStatus.EXPIRED, OrderStatus.CANCELLED]:
            validate_order_transition(order.status, OrderStatus.REFUNDED)
            order.status = OrderStatus.REFUNDED
        _release_refunded_document(db, order)

        db.commit()
        db.refresh(refund)
        try:
            from app.services.email_service import email_service
            email_service.notify_order_status(
                db, order, OrderStatus.REFUNDED,
                extra_info={"refund_status": "COMPLETED", "error_message": reason}
            )
        except Exception:
            pass

        return refund

def refund_unprinted_orders(db, limit=20):
    """Cancel and refund paid orders not printed within UNPRINTED_ORDER_REFUND_DAYS."""
    from app.config.settings import settings
    days = settings.UNPRINTED_ORDER_REFUND_DAYS
    if not days:
        return True
    from app.services.order_service import order_service
    cutoff = datetime.now(timezone.utc) - timedelta(days=days)
    ids = [row[0] for row in db.query(Order.id).join(Payment, Payment.order_id == Order.id).filter(
        Order.status.in_((OrderStatus.PAID, OrderStatus.JOB_QUEUED, OrderStatus.WAITING_FOR_OTP)),
        Payment.current_gateway(),
        Payment.status == PaymentStatus.CAPTURED,
        Order.created_at <= cutoff,
    ).order_by(Order.created_at).limit(limit).all()]
    db.commit()
    reason = f"Not printed within {days} days"
    success = True
    for order_id in ids:
        try:
            order_service.cancel_order(db, order_id, reason=reason)
        except AppException as exc:
            # The cancellation and refund intent commit before gateway I/O, so a
            # delayed refund is retried by reconciliation. Released jobs are skipped.
            db.rollback()
            if exc.error_code not in ("REFUND_FAILED", "REFUND_DELAYED", "GATEWAY_UNAVAILABLE"):
                log.info("Auto refund skipped for %s (%s)", order_id, exc.error_code)
                continue
        except Exception as exc:
            db.rollback()
            success = False
            log.warning("Auto refund failed for %s (%s)", order_id, type(exc).__name__)
            continue
        order = db.get(Order, order_id)
        refund = db.query(Refund).filter_by(order_id=order_id).first()
        if order and refund and order.status in (OrderStatus.CANCELLED, OrderStatus.REFUNDED):
            _audit(db, "ORDER_AUTO_REFUNDED", order, refund, reason)
            db.commit()
    return success


refund_service = RefundService()
