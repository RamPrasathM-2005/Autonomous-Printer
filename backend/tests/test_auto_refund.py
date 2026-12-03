from datetime import datetime, timedelta, timezone

from razorpay.errors import BadRequestError

from app.db.models.audit_log import AuditLog
from app.db.models.order import Order, OrderStatus
from app.db.models.payment import Payment, PaymentStatus
from app.db.models.refund import Refund, RefundStatus
from app.services.refund_service import REJECTED, REVIEW, refund_service, refund_unprinted_orders
from tests.conftest import confirm_printer
from tests.test_non_expiring_order_codes import paid_order

AGENT = {"Authorization": "Bearer test-agent-device-token-secret"}


def age(db, order_id, days):
    order = db.get(Order, order_id)
    order.created_at = datetime.now(timezone.utc) - timedelta(days=days)
    db.commit()
    return order


def test_unprinted_paid_order_is_refunded_after_seven_days(client, test_print_server, gateway, db_session):
    recent = paid_order(client, test_print_server, gateway, "recent.pdf")
    old = paid_order(client, test_print_server, gateway, "old.pdf")
    confirm_printer(client, old)
    code = client.get(f"/api/orders/{old}/otp").json()["otp"]
    age(db_session, recent, 6)
    order = age(db_session, old, 8)

    assert refund_unprinted_orders(db_session) is True
    db_session.refresh(order)
    assert order.status == OrderStatus.REFUNDED
    assert db_session.query(Refund).filter_by(order_id=old).one().status == RefundStatus.COMPLETED
    assert db_session.query(Payment).filter_by(order_id=old).one().status == PaymentStatus.REFUNDED
    assert db_session.query(AuditLog).filter_by(action="ORDER_AUTO_REFUNDED").count() == 1
    # The code can no longer print, and the younger order is untouched.
    assert client.post("/api/agent/release", headers=AGENT, json={"otp": code}).status_code == 400
    assert db_session.get(Order, recent).status == OrderStatus.WAITING_FOR_OTP


def test_auto_refund_can_be_disabled(client, test_print_server, gateway, db_session, monkeypatch):
    from app.config.settings import settings
    monkeypatch.setattr(settings, "UNPRINTED_ORDER_REFUND_DAYS", 0)
    order = age(db_session, paid_order(client, test_print_server, gateway), 30)
    refund_unprinted_orders(db_session)
    db_session.refresh(order)
    assert order.status == OrderStatus.WAITING_FOR_OTP


def test_rejected_refund_is_retried_after_backoff(client, test_print_server, gateway, db_session, monkeypatch):
    order = age(db_session, paid_order(client, test_print_server, gateway), 8)
    accepted = gateway.payment.refund
    calls = []

    def low_balance(payment_id, data, **kwargs):
        calls.append(kwargs["headers"]["X-Refund-Idempotency"])
        raise BadRequestError("Your account does not have enough balance to carry out the refund operation.")

    gateway.payment.refund = low_balance
    refund_unprinted_orders(db_session)
    db_session.refresh(order)
    refund = db_session.query(Refund).filter_by(order_id=order.id).one()
    assert order.status == OrderStatus.CANCELLED
    assert refund.status == RefundStatus.FAILED
    assert refund.error_message.startswith(REJECTED) and "balance" in refund.error_message
    assert refund.attempt_count == 1
    assert db_session.query(AuditLog).filter_by(action="REFUND_REJECTED").count() == 1

    # Not retried before the backoff elapses.
    refund_service.reconcile_pending(db_session)
    assert len(calls) == 1

    # Balance restored: the next due attempt reuses the same idempotency key.
    refund.next_attempt_at = datetime.now(timezone.utc) - timedelta(minutes=1)
    db_session.commit()
    gateway.payment.refund = accepted
    refund_service.reconcile_pending(db_session)
    db_session.refresh(refund)
    db_session.refresh(order)
    assert refund.status == RefundStatus.COMPLETED
    assert order.status == OrderStatus.REFUNDED


def test_repeated_rejection_stops_for_manual_review(client, test_print_server, gateway, db_session, monkeypatch):
    from app.config.settings import settings
    monkeypatch.setattr(settings, "REFUND_MAX_ATTEMPTS", 1)
    order = age(db_session, paid_order(client, test_print_server, gateway), 8)

    def rejected(payment_id, data, **kwargs):
        raise BadRequestError("The payment is too old to be refunded.")

    gateway.payment.refund = rejected
    refund_unprinted_orders(db_session)
    refund = db_session.query(Refund).filter_by(order_id=order.id).one()
    assert refund.status == RefundStatus.FAILED
    assert refund.error_message.startswith(REVIEW)
    assert db_session.query(AuditLog).filter_by(action="REFUND_REVIEW_REQUIRED").count() == 1
    refund_service.reconcile_pending(db_session)
    db_session.refresh(refund)
    assert refund.attempt_count == 1


def test_gateway_failure_after_acceptance_is_audited(client, test_print_server, gateway, db_session):
    order_id = paid_order(client, test_print_server, gateway)
    gateway.payment.refund = lambda payment_id, data, **kw: {
        "id": "rfnd_pendingone", "status": "pending", "payment_id": payment_id,
        "amount": data["amount"], "currency": "INR"}
    assert client.post(f"/api/orders/{order_id}/cancel").status_code == 200
    refund = db_session.query(Refund).filter_by(order_id=order_id).one()
    assert refund.status == RefundStatus.PROCESSING

    payment = db_session.query(Payment).filter_by(order_id=order_id).one()
    gateway.refund = type("R", (), {"fetch": staticmethod(lambda rid, **kw: {
        "id": rid, "status": "failed", "payment_id": payment.razorpay_payment_id,
        "amount": int(payment.amount * 100), "currency": "INR"})})
    refund_service.reconcile_pending(db_session)
    db_session.refresh(refund)
    assert refund.status == RefundStatus.FAILED
    assert db_session.query(AuditLog).filter_by(action="REFUND_FAILED_AT_GATEWAY").count() == 1
