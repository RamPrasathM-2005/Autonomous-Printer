"""Regression cases for expired checkout and interrupted cancellation/refund."""
import json
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from unittest.mock import Mock

import pytest

from app.db.models.document import Document, DocumentStatus
from app.db.models.order import Order, OrderStatus
from app.db.models.otp import OTP
from app.db.models.payment import Payment, PaymentStatus
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.db.models.refund import Refund, RefundStatus
from app.services.payment_service import payment_service
from app.services.queue_control import cancel_queued_job
from app.services.refund_service import refund_service, _submit
from app.services.storage_service import storage_service
from tests.conftest import checkout_payload, sign_payload
from tests.test_payment_gateway import checkout_order
from tests.test_audit_and_retry import admin_user


def make_unavailable(db, order_id, kind):
    document = db.get(Document, db.get(Order, order_id).document_id)
    if kind == "deadline":
        document.expires_at = datetime.now(timezone.utc) - timedelta(seconds=1)
    elif kind == "retention":
        document.created_at = datetime.now(timezone.utc) - timedelta(hours=25)
    elif kind == "deleted":
        document.status = DocumentStatus.DELETED
    elif kind == "cleanup":
        document.status = DocumentStatus.CLEANUP_PENDING
    elif kind == "file":
        storage_service.resolve_storage_key(document.storage_key).unlink()
    elif kind == "record":
        db.delete(document)
    db.commit()


@pytest.mark.parametrize("kind", ["deadline", "retention", "deleted", "cleanup", "file", "record"])
@pytest.mark.parametrize("retry", [False, True])
def test_checkout_rejects_unavailable_document(client, checkout_order, gateway, db_session, kind, retry):
    if retry:
        assert client.post("/api/payments/create", json={"orderId": checkout_order}).status_code == 201
    before = len(gateway.orders)
    make_unavailable(db_session, checkout_order, kind)
    response = client.post("/api/payments/create", json={"orderId": checkout_order})
    assert response.status_code in (409, 410)
    assert response.json()["error"] in ("DOCUMENT_EXPIRED", "DOCUMENT_MISSING")
    assert len(gateway.orders) == before
    assert db_session.query(OTP).count() == 0


@pytest.mark.parametrize("kind", ["deadline", "retention", "deleted", "file", "record"])
@pytest.mark.parametrize("entry", ["verify", "webhook", "reconcile"])
def test_late_capture_keeps_evidence_and_durable_refund(
    client, checkout_order, gateway, db_session, monkeypatch, kind, entry
):
    payload = checkout_payload(client, gateway, checkout_order)
    make_unavailable(db_session, checkout_order, kind)
    # Stop after the transaction records capture + intent, before gateway submission.
    with monkeypatch.context() as patch:
        patch.setattr(refund_service, "process_refund", lambda *args, **kwargs: None)
        if entry == "verify":
            result = client.post("/api/payments/verify", json=payload)
            assert result.status_code == 409 and result.json()["error"] == "ORDER_CLOSED"
        elif entry == "webhook":
            body = json.dumps({"event": "payment.captured", "payload": {"payment": {
                "entity": gateway.payments[payload["razorpayPaymentId"]]}}}).encode()
            assert client.post("/api/payments/webhook", content=body,
                headers={"X-Razorpay-Signature": sign_payload(body)}).status_code == 200
        else:
            result = client.post("/api/payments/reconcile", json={"orderId": checkout_order})
            assert result.status_code == 200 and result.json()["paid"] is False
    db_session.expire_all()
    payment = db_session.query(Payment).one()
    assert payment.status == PaymentStatus.CAPTURED
    assert payment.razorpay_payment_id == payload["razorpayPaymentId"]
    refund = db_session.query(Refund).one()
    assert refund.status == RefundStatus.PENDING
    assert refund.payment_id == payment.id
    assert db_session.query(OTP).count() == db_session.query(PrintJob).count() == 0
    gateway.payment.refund = Mock(wraps=gateway.payment.refund)
    assert refund_service.reconcile_pending(db_session) is True
    assert refund_service.reconcile_pending(db_session) is True
    assert gateway.payment.refund.call_count == 1
    assert payment.status == PaymentStatus.REFUNDED


def test_admin_cancel_crash_after_commit_preserves_refund(
    client, checkout_order, gateway, db_session, admin_user, monkeypatch
):
    assert client.post("/api/payments/verify", json=checkout_payload(client, gateway, checkout_order)).status_code == 200
    job = db_session.query(PrintJob).one()
    original_commit = db_session.commit

    def crash_after_commit():
        original_commit()
        raise RuntimeError("Simulated process death after database commit")

    with monkeypatch.context() as patch:
        patch.setattr(db_session, "commit", crash_after_commit)
        with pytest.raises(RuntimeError):
            cancel_queued_job(db_session, job.id, admin_user)
    db_session.rollback()
    db_session.expire_all()
    assert job.status == PrintJobStatus.CANCELLED
    assert db_session.get(Order, checkout_order).status == OrderStatus.CANCELLED
    assert db_session.query(Refund).one().status == RefundStatus.PENDING
    assert not db_session.query(OTP).filter_by(active=True).count()
    cancel_queued_job(db_session, job.id, admin_user)
    assert db_session.query(Refund).count() == 1
    gateway.payment.refund = Mock(wraps=gateway.payment.refund)
    assert refund_service.reconcile_pending(db_session) is True
    assert refund_service.reconcile_pending(db_session) is True
    assert gateway.payment.refund.call_count == 1
    assert db_session.query(Payment).one().status == PaymentStatus.REFUNDED


def test_admin_cancel_rolls_back_when_refund_intent_fails(
    client, checkout_order, gateway, db_session, admin_user, monkeypatch
):
    assert client.post("/api/payments/verify", json=checkout_payload(client, gateway, checkout_order)).status_code == 200
    job = db_session.query(PrintJob).one()
    with monkeypatch.context() as patch:
        patch.setattr(refund_service, "request_refund", Mock(side_effect=RuntimeError("Storage interrupted")))
        with pytest.raises(RuntimeError):
            cancel_queued_job(db_session, job.id, admin_user)
        db_session.rollback()
    assert db_session.get(Order, checkout_order).status == OrderStatus.WAITING_FOR_OTP
    assert job.status == PrintJobStatus.QUEUED
    assert db_session.query(Refund).count() == 0
    assert db_session.query(OTP).filter_by(active=True).count() == 1


def test_retry_repairs_legacy_admin_cancellation(client, checkout_order, gateway, db_session, admin_user):
    assert client.post("/api/payments/verify", json=checkout_payload(client, gateway, checkout_order)).status_code == 200
    job = db_session.query(PrintJob).one()
    job.status = PrintJobStatus.CANCELLED
    db_session.get(Order, checkout_order).status = OrderStatus.CANCELLED
    db_session.commit()
    for _ in range(2):
        cancel_queued_job(db_session, job.id, admin_user)
    assert db_session.query(Refund).count() == 1
    assert refund_service.reconcile_pending(db_session) is True
    assert db_session.query(Payment).one().status == PaymentStatus.REFUNDED


def test_worker_repairs_orphaned_cancelled_payment_without_admin_retry(client, checkout_order, gateway, db_session):
    assert client.post("/api/payments/verify", json=checkout_payload(client, gateway, checkout_order)).status_code == 200
    db_session.query(PrintJob).one().status = PrintJobStatus.CANCELLED
    db_session.get(Order, checkout_order).status = OrderStatus.CANCELLED
    db_session.commit()
    assert refund_service.reconcile_pending(db_session)
    assert refund_service.reconcile_pending(db_session)
    assert db_session.query(Refund).one().status == RefundStatus.COMPLETED
    assert db_session.query(Payment).one().status == PaymentStatus.REFUNDED


def test_installed_gateway_sdk_preserves_refund_idempotency_header():
    # Exercise the real SDK down to its HTTP session without making a request.
    from razorpay.client import Client
    transport = SimpleNamespace(post=Mock(return_value=SimpleNamespace(
        status_code=200, json=lambda: {"id": "rfnd_SdkProof"})))
    sdk = Client(session=transport, auth=("isolated-key", "isolated-secret"))
    payment = SimpleNamespace(razorpay_payment_id="pay_SdkProof")
    refund = SimpleNamespace(id="refi_0123456789abcdef", amount=4, reason="Order cancelled", order_id="order-proof")
    for _ in range(2):
        assert _submit(sdk, payment, refund)["id"] == "rfnd_SdkProof"
    calls = transport.post.call_args_list
    assert calls[0] == calls[1]
    assert calls[0].kwargs["headers"]["X-Refund-Idempotency"] == refund.id
    assert calls[0].kwargs["timeout"] == 10
    assert json.loads(calls[0].kwargs["data"])["amount"] == 400
