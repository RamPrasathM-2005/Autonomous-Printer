"""Gateway-backed checkout, capture verification and payment recovery."""
import hashlib
import json
import logging
import re
import uuid
from decimal import Decimal
from datetime import datetime, timedelta, timezone

from sqlalchemy import and_, or_

from app.config.settings import settings
from app.config.security import verify_razorpay_signature
from app.db.models.order import Order, OrderStatus
from app.db.models.payment import Payment, PaymentStatus, gateway_mode
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.db.models.refund import Refund, RefundStatus
from app.schemas.payment import PaymentCreateResponse
from app.services.otp_service import otp_service
from app.utils.errors import AppException

logger = logging.getLogger(__name__)
GATEWAY_ORDER = re.compile(r"^order_[A-Za-z0-9]+$")
GATEWAY_PAYMENT = re.compile(r"^pay_[A-Za-z0-9]+$")
PAID_STATES = {OrderStatus.WAITING_FOR_OTP, OrderStatus.RELEASED,
               OrderStatus.PRINTING, OrderStatus.COMPLETED}
PRE_RELEASE = (OrderStatus.PAID, OrderStatus.JOB_QUEUED, OrderStatus.WAITING_FOR_OTP)
# Gateway evidence that contradicts our record. Retrying cannot fix it, staff must.
REVIEW_CODES = {"PAYMENT_MISMATCH", "PAYMENT_REFUNDED", "PAYMENT_REUSED", "PAYMENT_CONFLICT"}


class PaymentService:
    @staticmethod
    def _require_payable_document(db, order):
        from app.db.models.document import Document, DocumentStatus
        from app.services.document_retention import require_document
        from app.services.storage_service import storage_service
        document = db.query(Document).filter_by(id=order.document_id).with_for_update().populate_existing().first()
        require_document(document)
        if (document.status != DocumentStatus.ACTIVE or
                not storage_service.resolve_storage_key(document.storage_key).is_file()):
            raise AppException(409, "DOCUMENT_MISSING", "The document is unavailable. Upload it again before paying.")

    @staticmethod
    def lock_order(db, order_id):
        # SQLite ignores SELECT FOR UPDATE. Acquire its write lock before reading
        # payment state; MySQL uses its existing per-order row lock.
        if db.get_bind().dialect.name == 'sqlite':
            db.query(Order).filter(Order.id == order_id).update(
                {Order.id: Order.id}, synchronize_session=False)
        return db.query(Order).filter(Order.id == order_id).with_for_update().populate_existing().first()

    @staticmethod
    def _gateway_client():
        if (not settings.RAZORPAY_KEY_SECRET or
                settings.RAZORPAY_KEY_ID in {"", "rzp_test_key_id", "test_key"}):
            raise AppException(503, "PAYMENTS_UNAVAILABLE", "Payment gateway is not configured. Contact the station.")
        import razorpay
        return razorpay.Client(auth=(settings.RAZORPAY_KEY_ID, settings.RAZORPAY_KEY_SECRET))

    @staticmethod
    def _gateway_call(call, *args, **kwargs):
        try:
            return call(*args, timeout=10, **kwargs)
        except Exception as exc:
            logger.warning("Razorpay request failed (%s)", type(exc).__name__)
            raise AppException(502, "GATEWAY_UNAVAILABLE", "Could not connect to the payment gateway. Please try again shortly.") from exc

    @staticmethod
    def _response(order, payment):
        return PaymentCreateResponse(
            payment_id=payment.id, order_id=order.id,
            razorpay_order_id=payment.razorpay_order_id,
            amount=float(order.amount), amount_paise=int(Decimal(str(order.amount)) * 100),
            currency=order.currency, key_id=settings.RAZORPAY_KEY_ID,
        )

    @classmethod
    def create_payment(cls, db, order_id, user_id=None):
        order = cls.lock_order(db, order_id)
        if not order or (user_id is not None and order.user_id not in (None, user_id)):
            raise AppException(404, "NOT_FOUND", "Order not found.")
        if order.status != OrderStatus.CREATED:
            raise AppException(400, "INVALID_STATE", "This order cannot start another payment. Check its status.")
        cls._require_payable_document(db, order)
        payment = db.query(Payment).filter(Payment.order_id == order_id).with_for_update().populate_existing().first()
        if payment and (payment.amount != order.amount or payment.currency != order.currency):
            raise AppException(409, "PAYMENT_MISMATCH", "Stored payment does not match the order.")
        if payment and payment.status == PaymentStatus.REFUNDED:
            raise AppException(400, "PAYMENT_REFUNDED", "This payment has been refunded.")
        if payment and GATEWAY_ORDER.fullmatch(payment.razorpay_order_id):
            recovered = cls.reconcile_payment(db, order_id)
            if recovered['paid']:
                raise AppException(409, "PAYMENT_ALREADY_CONFIRMED", "Payment confirmed. Refresh your order.")
            if recovered['status'] not in {'NOT_ATTEMPTED', 'FAILED'}:
                raise AppException(409, "PAYMENT_PROCESSING", "Payment is processing. Check status shortly; do not pay again.")
        from app.services.printer_availability import eligible_order_printers
        if not eligible_order_printers(db, order):
            raise AppException(409, "PRINTER_UNAVAILABLE", "Printer unavailable. Please wait before paying.")
        # Keep the same real gateway order on retry. Replace legacy invented IDs.
        if payment and GATEWAY_ORDER.fullmatch(payment.razorpay_order_id):
            if payment.status == PaymentStatus.CAPTURED:
                raise AppException(400, "PAYMENT_CONFLICT", "Payment is captured. Check order status.")
            return cls._response(order, payment)
        gateway = cls._gateway_client()
        amount = int(Decimal(str(order.amount)) * 100)
        if amount <= 0:
            raise AppException(400, "PAYMENT_MISMATCH", "Order amount must be greater than zero.")
        # A retry after a lost gateway response or a failed DB commit must use
        # the same merchant receipt. Razorpay requires receipts to be unique.
        receipt = 'printer_' + hashlib.sha256(order.id.encode()).hexdigest()[:32]
        request = {
            "amount": amount, "currency": order.currency,
            "receipt": receipt,
            "notes": {"orderId": order.id, "source_app": "achuppori", "collection_head": "PRINTER"},
        }
        try:
            entity = cls._gateway_call(gateway.order.create, request)
        except AppException:
            result = cls._gateway_call(gateway.order.all, {"receipt": receipt, "count": 2})
            items = result.get('items') if isinstance(result, dict) else None
            if not isinstance(items, list) or len(items) != 1:
                raise
            entity = items[0]
        if (not isinstance(entity, dict) or not GATEWAY_ORDER.fullmatch(str(entity.get("id", ""))) or
                entity.get("receipt") != receipt or not isinstance(entity.get("notes"), dict) or
                entity["notes"].get("orderId") != order.id or entity["notes"].get("source_app") != "achuppori" or
                entity.get("amount") != amount or entity.get("currency") != order.currency):
            raise AppException(502, "PAYMENT_MISMATCH", "Payment gateway returned an invalid order.")
        if payment is None:
            payment = Payment(id=f"pay_{uuid.uuid4().hex[:12]}", order_id=order.id,
                              user_id=order.user_id, amount=order.amount, currency=order.currency)
            db.add(payment)
        payment.razorpay_order_id = entity["id"]
        payment.gateway_mode = gateway_mode()
        payment.status = PaymentStatus.PENDING
        payment.updated_at = datetime.now(timezone.utc)
        db.commit()
        if entity.get("status") in ("attempted", "paid") or entity.get("attempts", 0):
            recovered = cls.reconcile_payment(db, order_id)
            if recovered["paid"]:
                raise AppException(409, "PAYMENT_ALREADY_CONFIRMED", "Payment confirmed. Refresh your order.")
            if recovered["status"] != "FAILED" or entity.get("status") == "paid":
                raise AppException(409, "PAYMENT_PROCESSING", "Check payment status before paying again.")
        return cls._response(order, payment)

    @staticmethod
    def _fulfill(db, order, payment, entity, signature=None, *, capture_event_time=None):
        if not isinstance(entity, dict):
            raise AppException(502, "PAYMENT_MISMATCH", "Invalid payment gateway response.")
        if (Decimal(str(payment.amount)) != Decimal(str(order.amount)) or
                payment.currency != order.currency):
            raise AppException(409, "PAYMENT_MISMATCH", "Stored payment does not match the order.")
        if (entity.get("order_id") != payment.razorpay_order_id or
                entity.get("amount") != int(Decimal(str(order.amount)) * 100) or
                entity.get("currency") != order.currency or
                not GATEWAY_PAYMENT.fullmatch(str(entity.get("id", "")))):
            raise AppException(400, "PAYMENT_MISMATCH", "Payment does not match this order.")
        if entity.get("status") != "captured":
            raise AppException(409, "PAYMENT_NOT_CAPTURED", "Payment is not yet captured. Check payment status shortly.")
        if (payment.status == PaymentStatus.REFUNDED and
                payment.razorpay_payment_id == entity["id"] and
                order.status == OrderStatus.REFUNDED):
            return {"success": False, "orderId": order.id, "status": order.status.value}
        if entity.get("amount_refunded", 0) or payment.status == PaymentStatus.REFUNDED:
            raise AppException(409, "PAYMENT_REFUNDED", "This payment has been refunded.")
        other = db.query(Payment).filter(Payment.razorpay_payment_id == entity["id"], Payment.id != payment.id).first()
        if other:
            raise AppException(409, "PAYMENT_REUSED", "Payment has already been used for another order.")
        if payment.status == PaymentStatus.CAPTURED and payment.razorpay_payment_id != entity["id"]:
            raise AppException(409, "PAYMENT_CONFLICT", "This order already has a different payment.")
        # A delayed signed capture event can establish that a payment was already
        # captured before midnight IST. The payment entity's created_at is only
        # the start of the attempt. Never move a confirmed capture forward.
        now = datetime.now(timezone.utc)
        if (type(capture_event_time) is int and
                int(payment.created_at.replace(tzinfo=timezone.utc).timestamp()) <= capture_event_time <= now.timestamp()):
            event_time = datetime.fromtimestamp(capture_event_time, timezone.utc)
            if not payment.captured_at or event_time < payment.captured_at.replace(tzinfo=timezone.utc):
                payment.captured_at = event_time
        if payment.status == PaymentStatus.CAPTURED and order.status in PAID_STATES:
            if db.is_modified(payment):
                db.commit()
            return {"success": True, "orderId": order.id, "status": order.status.value}
        if order.status not in {OrderStatus.CREATED, OrderStatus.PAID, OrderStatus.JOB_QUEUED,
                                OrderStatus.CANCELLED, OrderStatus.EXPIRED, OrderStatus.FAILED}:
            raise AppException(409, "INVALID_STATE", "This order cannot be released. Contact the station about your payment.")
        # Replayed late captures on cancelled orders must keep their original month.
        if payment.status != PaymentStatus.CAPTURED and not payment.captured_at:
            payment.captured_at = now
        payment.status = PaymentStatus.CAPTURED
        payment.review_code = None
        payment.razorpay_payment_id = entity["id"]
        payment.razorpay_signature = signature
        # Retain reconciliation evidence without payer contact or instrument data.
        attempts = {item["id"]: item for item in payment.gateway_attempts}
        attempts[entity["id"]] = {key: entity[key] for key in ("id", "status", "created_at") if key in entity}
        payment.raw_payload = {key: entity[key] for key in (
            "id", "order_id", "amount", "currency", "status", "amount_refunded",
            "method", "captured", "created_at") if key in entity}
        payment.raw_payload["gateway_attempts"] = list(attempts.values())
        payment.updated_at = datetime.now(timezone.utc)
        if order.status not in {OrderStatus.CANCELLED, OrderStatus.EXPIRED, OrderStatus.FAILED}:
            try:
                PaymentService._require_payable_document(db, order)
            except AppException as exc:
                if exc.error_code not in {"DOCUMENT_EXPIRED", "DOCUMENT_MISSING"}:
                    raise
                from app.db.models.document import Document
                from app.services.document_retention import report_missing
                report_missing(db, order, db.get(Document, order.document_id), "payment")
                order.status = (OrderStatus.EXPIRED if exc.error_code == "DOCUMENT_EXPIRED"
                                else OrderStatus.FAILED)
                order.updated_at = datetime.now(timezone.utc)
        if order.status in {OrderStatus.CANCELLED, OrderStatus.EXPIRED, OrderStatus.FAILED}:
            # A capture can arrive after cancellation/expiry. Keep its evidence
            # and refund it; never resurrect the order or issue a print OTP.
            from app.services.refund_service import refund_service
            reason = "Payment captured after order or document became unavailable"
            refund_service.request_refund(db, order.id, reason=reason)
            # Captured funds and the refund request survive a crash together.
            db.commit()
            try:
                refund_service.process_refund(db, order.id, reason=reason)
            except AppException:
                # The persisted intent remains visible to the worker and staff.
                logger.warning("Late capture refund deferred for %s", order.id)
            return {"success": False, "orderId": order.id, "status": order.status.value}
        from app.db.models.document import Document
        from app.services.document_retention import hold
        hold(db.get(Document, order.document_id))
        order.status = OrderStatus.JOB_QUEUED
        if not db.query(PrintJob).filter(PrintJob.order_id == order.id).first():
            db.add(PrintJob(id=f"job_{uuid.uuid4().hex[:12]}", order_id=order.id,
                            server_id=order.print_server_id, status=PrintJobStatus.QUEUED, retry_count=0))
        db.flush()
        otp_service.generate_and_store_otp(db, order.id)
        order.status = OrderStatus.WAITING_FOR_OTP
        order.updated_at = datetime.now(timezone.utc)
        db.commit()
        try:
            from app.services.email_service import email_service
            email_service.notify_order_status(db, order, OrderStatus.WAITING_FOR_OTP)
        except Exception as e:
            logger.warning("[EMAIL] Failed to send WAITING_FOR_OTP notification: %s", e)
        return {"success": True, "orderId": order.id, "status": order.status.value}

    @classmethod
    def verify_or_confirm_payment(cls, db, order_id, rzp_order_id=None, rzp_payment_id=None, rzp_signature=None):
        order = cls.lock_order(db, order_id)
        if not order:
            raise AppException(404, "NOT_FOUND", "Order not found.")
        payment = db.query(Payment).filter(Payment.order_id == order_id).with_for_update().populate_existing().first()
        if not payment:
            raise AppException(400, "PAYMENT_NOT_CREATED", "Start checkout before verifying payment.")
        if not payment.matches_gateway():
            raise AppException(409, "PAYMENT_MODE_CHANGED", "This checkout is no longer available.")
        if rzp_order_id != payment.razorpay_order_id:
            raise AppException(400, "PAYMENT_MISMATCH", "Payment order does not match checkout.")
        if not GATEWAY_PAYMENT.fullmatch(str(rzp_payment_id or "")) or not rzp_signature:
            raise AppException(400, "INVALID_SIGNATURE", "Payment verification details are incomplete.")
        if not verify_razorpay_signature(f"{payment.razorpay_order_id}|{rzp_payment_id}".encode(),
                                        rzp_signature, settings.RAZORPAY_KEY_SECRET):
            raise AppException(400, "INVALID_SIGNATURE", "Payment signature could not be verified.")
        gateway = cls._gateway_client()
        entity = cls._gateway_call(gateway.payment.fetch, rzp_payment_id)
        if not isinstance(entity, dict) or entity.get("id") != rzp_payment_id:
            raise AppException(400, "PAYMENT_MISMATCH", "Payment gateway returned a different payment.")
        result = cls._fulfill(db, order, payment, entity, rzp_signature)
        if not result["success"]:
            raise AppException(409, "ORDER_CLOSED", "This order is closed. Check its refund status.")
        return result

    @classmethod
    def reconcile_payment(cls, db, order_id):
        order = cls.lock_order(db, order_id)
        if not order:
            raise AppException(404, "NOT_FOUND", "Order not found.")
        if order.status in PAID_STATES:
            return {"status": "SUCCESS", "orderStatus": order.status.value, "paid": True}
        payment = db.query(Payment).filter(Payment.order_id == order_id).with_for_update().populate_existing().first()
        if order.status == OrderStatus.REFUNDED:
            return {"status": "REFUNDED", "orderStatus": order.status.value, "paid": False}
        if not payment:
            return {"status": "NOT_STARTED", "orderStatus": order.status.value, "paid": False}
        if not payment.matches_gateway():
            raise AppException(409, "PAYMENT_MODE_CHANGED", "This checkout is no longer available.")
        if order.status not in {OrderStatus.CREATED, OrderStatus.PAID, OrderStatus.JOB_QUEUED, OrderStatus.CANCELLED, OrderStatus.EXPIRED, OrderStatus.FAILED} or not GATEWAY_ORDER.fullmatch(payment.razorpay_order_id or ""):
            return {"status": "REVIEW_REQUIRED", "orderStatus": order.status.value, "paid": False}
        gateway = cls._gateway_client()
        result = cls._gateway_call(gateway.order.payments, payment.razorpay_order_id)
        if (not isinstance(result, dict) or not isinstance(result.get('items'), list)
                or any(not isinstance(item, dict) for item in result['items'])):
            raise AppException(502, "GATEWAY_UNAVAILABLE", "Unable to confirm payment status. Please check again shortly.")
        # Keep gateway attempt references for the admin ledger, including failed
        # retries. Only retain payment state and identifiers belonging to this order.
        attempts = {item["id"]: item for item in payment.gateway_attempts}
        for item in result["items"]:
            if (item.get("order_id") != payment.razorpay_order_id or
                    not GATEWAY_PAYMENT.fullmatch(str(item.get("id", ""))) or
                    item.get("amount") != int(Decimal(str(payment.amount)) * 100) or
                    item.get("currency") != payment.currency):
                raise AppException(409, "PAYMENT_MISMATCH", "Gateway attempt does not match this payment.")
            attempts[item["id"]] = {key: item[key] for key in ("id", "status", "created_at") if key in item}
        if attempts and payment.status == PaymentStatus.PENDING:
            payment.raw_payload = {"gateway_attempts": list(attempts.values())}
        for entity in result["items"]:
            if entity.get("status") == "captured":
                cls._fulfill(db, order, payment, entity)
                return {"status": "SUCCESS" if order.status in PAID_STATES else order.status.value,
                        "orderStatus": order.status.value, "paid": order.status in PAID_STATES}
        if attempts and all(entity.get("status") == "failed" for entity in attempts.values()):
            return {"status": "FAILED", "orderStatus": order.status.value, "paid": False}
        if not attempts:
            return {"status": "NOT_ATTEMPTED", "orderStatus": order.status.value, "paid": False}
        if any(entity.get('status') == 'authorized' for entity in attempts.values()):
            return {"status": "AUTHORIZED", "orderStatus": order.status.value, "paid": False}
        return {"status": "PENDING", "orderStatus": order.status.value, "paid": False}

    @classmethod
    def reconcile_pending(cls, db, limit=20):
        """Confirm unresolved payments: every pass while checkout is recent, every six
        hours for two weeks after that, then stop. Returns False for gateway failures."""
        now = datetime.now(timezone.utc)
        recent = and_(Payment.created_at >= now - timedelta(hours=48), Payment.review_code.is_(None))
        # Oldest checked first prevents an unresolved payment starving newer ones.
        ids = [row[0] for row in db.query(Payment.order_id).filter(
            Payment.current_gateway(),
            Payment.status == PaymentStatus.PENDING,
            Payment.created_at >= now - timedelta(days=15),
            or_(recent, Payment.updated_at <= now - timedelta(hours=6)),
        ).order_by(Payment.updated_at, Payment.id).limit(limit).all()]
        db.commit()
        success = True
        for order_id in ids:
            review_code = None
            try:
                cls.reconcile_payment(db, order_id)
                db.commit()
            except Exception as exc:
                db.rollback()
                review_code = getattr(exc, "error_code", None)
                if review_code not in REVIEW_CODES:
                    review_code = None
                    success = False
                logger.warning("Pending payment reconciliation failed for %s (%s)", order_id,
                               review_code or type(exc).__name__)
            finally:
                cls._finish_check(db, order_id, review_code)
        return success

    @staticmethod
    def _finish_check(db, order_id, review_code):
        payment = db.query(Payment).filter(
            Payment.order_id == order_id, Payment.status == PaymentStatus.PENDING).first()
        if payment:
            if review_code and payment.review_code != review_code:
                from app.services.audit_service import audit_service
                audit_service.log(db, action="PAYMENT_REVIEW_REQUIRED", actor_type="SYSTEM",
                                  entity_type="Payment", entity_id=payment.id,
                                  meta_data={"order_id": order_id, "reason": review_code})
            payment.review_code = review_code
            payment.updated_at = datetime.now(timezone.utc)
        db.commit()

    @classmethod
    def record_gateway_refund(cls, db, entity):
        """Adopt a full refund issued from the Razorpay dashboard.

        Without this the customer has the money back and can still release the print.
        """
        if (not isinstance(entity, dict) or
                not re.fullmatch(r"rfnd_[A-Za-z0-9]+", str(entity.get("id", ""))) or
                not GATEWAY_PAYMENT.fullmatch(str(entity.get("payment_id", "")))):
            raise AppException(400, "INVALID_PAYLOAD", "Malformed refund payload.")
        payment = db.query(Payment).filter(Payment.current_gateway(), Payment.razorpay_payment_id == entity["payment_id"]).first()
        if not payment:
            return False
        order = cls.lock_order(db, payment.order_id)
        db.refresh(payment, with_for_update=True)
        existing = db.query(Refund).filter_by(order_id=order.id).with_for_update().populate_existing().first()
        if (payment.razorpay_payment_id != entity["payment_id"] or
                entity.get("amount") != int(Decimal(str(payment.amount)) * 100) or
                entity.get("currency", payment.currency) != payment.currency or
                entity.get("status", "processed") not in ("pending", "processed")):
            db.rollback()
            return False
        # An admin retry can leave an unused intent in the unique order slot.
        # Only reuse it if nothing was ever submitted to the gateway.
        unused = (existing and existing.payment_id == payment.id and
                  existing.status == RefundStatus.NOT_REQUIRED and not existing.razorpay_refund_id)
        if existing and not unused:
            # A previous release could commit a dashboard refund before cancellation.
            # Only replay the same full refund, never a partial or unrelated one.
            if (order.status in PRE_RELEASE and existing.payment_id == payment.id and
                    existing.razorpay_refund_id == entity["id"] and existing.amount == payment.amount and
                    existing.status in (RefundStatus.PROCESSING, RefundStatus.COMPLETED)):
                from app.services.order_service import order_service
                order_service.cancel_order(db, order.id, reason=existing.reason)
                return True
            db.rollback()
            return False
        if payment.status != PaymentStatus.CAPTURED:
            db.rollback()
            return False
        reason = "Refunded from the Razorpay dashboard"
        refund = existing or Refund(id=f"refi_{uuid.uuid4().hex}", order_id=order.id, payment_id=payment.id)
        refund.razorpay_refund_id = entity["id"]
        refund.amount, refund.reason = payment.amount, reason
        refund.status = RefundStatus.PROCESSING
        refund.refund_requested_at = datetime.now(timezone.utc)
        refund.error_message = refund.next_attempt_at = None
        db.add(refund)
        from app.services.audit_service import audit_service
        audit_service.log(db, action="GATEWAY_REFUND_RECORDED", actor_type="SYSTEM",
                          entity_type="Payment", entity_id=payment.id,
                          meta_data={"order_id": order.id, "refund_id": entity["id"]})
        if order.status in PRE_RELEASE:
            from app.services.order_service import order_service
            # Make the intent visible with autoflush disabled. cancel_order commits
            # it with job cancellation and OTP revocation, without another refund.
            db.flush()
            order_service.cancel_order(db, order.id, reason=reason)
        else:
            db.commit()
        return True

    @classmethod
    def handle_webhook(cls, db, raw_body, signature):
        if (not signature or not settings.RAZORPAY_WEBHOOK_SECRET or
                not verify_razorpay_signature(raw_body, signature, settings.RAZORPAY_WEBHOOK_SECRET)):
            raise AppException(400, "INVALID_SIGNATURE", "Razorpay webhook signature verification failed.")
        try:
            payload = json.loads(raw_body)
            if payload.get("event") in {"refund.created", "refund.processed"}:
                refund = payload.get("payload", {}).get("refund", {}).get("entity", {})
                return {"status": "success" if cls.record_gateway_refund(db, refund) else "ignored"}
            if payload.get("event") not in {"payment.captured", "order.paid"}:
                return {"status": "ignored"}
            entity = payload.get("payload", {}).get("payment", {}).get("entity", {})
            gateway_order = entity.get("order_id") or payload.get("payload", {}).get("order", {}).get("entity", {}).get("id")
        except (ValueError, AttributeError, TypeError):
            raise AppException(400, "INVALID_PAYLOAD", "Malformed webhook payload.")
        if not gateway_order:
            raise AppException(400, "INVALID_PAYLOAD", "Missing payment order in webhook.")
        payment = db.query(Payment).filter(Payment.current_gateway(), Payment.razorpay_order_id == gateway_order).first()
        if not payment:
            return {"status": "ignored", "reason": "No corresponding payment found"}
        if not entity:
            result = cls.reconcile_payment(db, payment.order_id)
            return {"status": "success" if result["paid"] else "pending"}
        order = cls.lock_order(db, payment.order_id)
        if not order:
            raise AppException(404, "NOT_FOUND", "Associated order not found.")
        db.refresh(payment, with_for_update=True)
        event_time = payload.get("created_at") if payload["event"] == "payment.captured" else None
        cls._fulfill(db, order, payment, entity, signature, capture_event_time=event_time)
        return {"status": "success", "orderId": order.id}


payment_service = PaymentService()
