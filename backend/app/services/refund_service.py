import uuid
import re
import logging
from datetime import datetime, timezone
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
        from app.services.payment_service import payment_service
        # Older releases could stop after marking a job cancelled and before
        # creating its refund record. Recover these without another admin click.
        from app.db.models.print_job import PrintJob, PrintJobStatus
        orphan_ids = db.query(Order.id).join(Payment, Payment.order_id == Order.id).join(
            PrintJob, PrintJob.order_id == Order.id
        ).outerjoin(Refund, Refund.order_id == Order.id).filter(
            Order.status == OrderStatus.CANCELLED, PrintJob.status == PrintJobStatus.CANCELLED,
            Payment.status == PaymentStatus.CAPTURED, Refund.id.is_(None)
        ).order_by(Order.id).limit(50).all()
        for (order_id,) in orphan_ids:
            order = payment_service.lock_order(db, order_id)
            if order and order.status == OrderStatus.CANCELLED:
                RefundService.request_refund(db, order_id, "Recovery of cancelled paid job")
            db.commit()
        pending = db.query(Refund.order_id, Refund.id).filter(or_(
            Refund.status == RefundStatus.PENDING,
            Refund.status == RefundStatus.PROCESSING,
            and_(Refund.status == RefundStatus.FAILED,
                 Refund.razorpay_refund_id == None,
                 Refund.error_message == UNCERTAIN),
        )).all()
        if not pending:
            return True
        gateway = payment_service._gateway_client()
        success = True
        for order_id, refund_id in pending:
            try:
                if RefundService._reconcile_one(db, gateway, order_id, refund_id) is False:
                    success = False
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
        if (not order or not refund or refund.status not in (RefundStatus.PENDING, RefundStatus.PROCESSING, RefundStatus.FAILED)
                or (refund.status == RefundStatus.FAILED and
                    (refund.razorpay_refund_id or refund.error_message != UNCERTAIN))):
            db.rollback()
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
                return False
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
        elif entity.get("status") == "failed":
            refund.status = RefundStatus.FAILED
            refund.error_message = "Gateway reports refund failed. Manual review required."
        db.commit()
        return refund.status != RefundStatus.FAILED

    @staticmethod
    def request_refund(db: Session, order_id: str, reason: str = "Print failed") -> Refund:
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
        if not payment or payment.status != PaymentStatus.CAPTURED:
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
                amount=order.amount,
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
            refund.error_message = UNCERTAIN
            db.commit()
            raise AppException(502, "REFUND_FAILED", refund.error_message) from exc

        validate_refund_transition(refund.status, RefundStatus.COMPLETED)
        refund.status = RefundStatus.COMPLETED
        refund.razorpay_refund_id = rzp_refund_id
        refund.refund_completed_at = datetime.now(timezone.utc)

        payment.status = PaymentStatus.REFUNDED
        if order.status in [OrderStatus.FAILED, OrderStatus.EXPIRED, OrderStatus.CANCELLED]:
            validate_order_transition(order.status, OrderStatus.REFUNDED)
            order.status = OrderStatus.REFUNDED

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

refund_service = RefundService()
