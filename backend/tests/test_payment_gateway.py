import json
import pytest

from app.db.models.order import Order, OrderStatus
from app.db.models.payment import Payment, PaymentStatus
from app.db.models.otp import OTP
from app.db.models.print_job import PrintJob
from tests.conftest import create_sample_pdf, checkout_payload, sign_payload


@pytest.fixture
def checkout_order(client, test_print_server):
    upload = client.post('/api/documents/upload', files={
        'file': ('gateway-test.pdf', create_sample_pdf(2), 'application/pdf')
    })
    assert upload.status_code == 201
    response = client.post('/api/orders', json={
        'documentId': upload.json()['documentId'], 'printServerId': test_print_server.id,
        'settings': {'copies': 1}
    })
    assert response.status_code == 201
    return response.json()['id']


def test_gateway_failure_never_returns_invented_order(client, checkout_order, gateway, db_session):
    def unavailable(*args, **kwargs):
        raise ConnectionError('connection unavailable')
    gateway.order.create = unavailable
    response = client.post('/api/payments/create', json={'orderId': checkout_order})
    assert response.status_code == 502
    assert response.json()['error'] == 'GATEWAY_UNAVAILABLE'
    assert db_session.query(Payment).count() == 0
    assert db_session.query(PrintJob).count() == 0


def test_retry_reuses_gateway_order(client, checkout_order, gateway):
    first = client.post('/api/payments/create', json={'orderId': checkout_order})
    second = client.post('/api/payments/create', json={'orderId': checkout_order})
    assert first.json()['razorpayOrderId'] == second.json()['razorpayOrderId']
    assert len(gateway.orders) == 1
    assert first.json()['amountPaise'] == 400


def test_legacy_invented_order_is_repaired(client, checkout_order, gateway, db_session):
    db_session.add(Payment(id='legacy-payment', order_id=checkout_order,
                           razorpay_order_id='order_rzp_invented', amount=4,
                           currency='INR', status=PaymentStatus.PENDING))
    db_session.commit()
    response = client.post('/api/payments/create', json={'orderId': checkout_order})
    assert response.status_code == 201
    assert response.json()['razorpayOrderId'] in gateway.orders
    assert db_session.query(Payment).count() == 1


def test_invalid_signature_cannot_release_printing(client, checkout_order, gateway, db_session):
    payload = checkout_payload(client, gateway, checkout_order)
    payload['razorpaySignature'] = 'test_sig'
    response = client.post('/api/payments/verify', json=payload)
    assert response.status_code == 400
    assert response.json()['error'] == 'INVALID_SIGNATURE'
    assert db_session.query(Order).first().status == OrderStatus.CREATED
    assert db_session.query(OTP).count() == 0
    assert db_session.query(PrintJob).count() == 0


@pytest.mark.parametrize('field,value,code', [
    ('amount', 1, 'PAYMENT_MISMATCH'),
    ('currency', 'USD', 'PAYMENT_MISMATCH'),
    ('order_id', 'order_wrong', 'PAYMENT_MISMATCH'),
    ('status', 'authorized', 'PAYMENT_NOT_CAPTURED'),
    ('amount_refunded', 400, 'PAYMENT_REFUNDED'),
])
def test_capture_evidence_must_match(client, checkout_order, gateway, db_session, field, value, code):
    payload = checkout_payload(client, gateway, checkout_order)
    gateway.payments[payload['razorpayPaymentId']][field] = value
    response = client.post('/api/payments/verify', json=payload)
    assert response.status_code >= 400
    assert response.json()['error'] == code
    assert db_session.query(OTP).count() == 0


def test_repeat_confirmation_preserves_code_and_printing_state(client, checkout_order, gateway, db_session):
    payload = checkout_payload(client, gateway, checkout_order)
    assert client.post('/api/payments/verify', json=payload).status_code == 200
    first = client.get(f'/api/orders/{checkout_order}/otp').json()['otp']
    assert client.post('/api/payments/verify', json=payload).status_code == 200
    assert client.get(f'/api/orders/{checkout_order}/otp').json()['otp'] == first
    assert db_session.query(OTP).count() == 1
    assert db_session.query(PrintJob).count() == 1
    order = db_session.query(Order).first()
    order.status = OrderStatus.PRINTING
    db_session.commit()
    assert client.post('/api/payments/verify', json=payload).json()['status'] == 'PRINTING'
    assert db_session.query(OTP).count() == 1


def test_reconcile_recovers_a_missed_checkout_callback(client, checkout_order, gateway, db_session):
    checkout_payload(client, gateway, checkout_order)
    response = client.post('/api/payments/reconcile', json={'orderId': checkout_order})
    assert response.status_code == 200
    assert response.json()['paid'] is True
    assert db_session.query(PrintJob).count() == 1
    assert db_session.query(OTP).count() == 1
    assert client.post('/api/payments/reconcile', json={'orderId': checkout_order}).json()['paid'] is True
    assert db_session.query(OTP).count() == 1


def test_pending_reconcile_does_not_authorize_printing(client, checkout_order, db_session):
    client.post('/api/payments/create', json={'orderId': checkout_order})
    response = client.post('/api/payments/reconcile', json={'orderId': checkout_order})
    assert response.json()['paid'] is False
    assert db_session.query(OTP).count() == 0


def test_webhook_rejects_fake_signature_and_ignores_uncaptured_events(client, checkout_order, gateway, db_session):
    payload = checkout_payload(client, gateway, checkout_order)
    entity = gateway.payments[payload['razorpayPaymentId']]
    body = json.dumps({'event': 'payment.authorized', 'payload': {'payment': {'entity': entity}}}).encode()
    assert client.post('/api/payments/webhook', content=body,
                       headers={'X-Razorpay-Signature': 'test_sig'}).status_code == 400
    assert client.post('/api/payments/webhook', content=body,
                       headers={'X-Razorpay-Signature': sign_payload(body)}).json()['status'] == 'ignored'
    assert db_session.query(OTP).count() == 0


def test_cancelled_order_cannot_be_reactivated_by_confirmation(client, checkout_order, gateway, db_session):
    payload = checkout_payload(client, gateway, checkout_order)
    assert client.post(f'/api/orders/{checkout_order}/cancel').status_code == 200
    response = client.post('/api/payments/verify', json=payload)
    assert response.status_code == 409
    assert response.json()['error'] == 'ORDER_CLOSED'
    assert db_session.query(Order).first().status == OrderStatus.REFUNDED
    assert db_session.query(Payment).first().status == PaymentStatus.REFUNDED
    assert db_session.query(PrintJob).count() == 0
    assert db_session.query(OTP).count() == 0

@pytest.mark.parametrize('field,value', [('amount', 1), ('currency', 'USD'), ('payment_id', 'pay_wrong'), ('id', 'invalid')])
def test_refund_response_must_match_capture(client, checkout_order, gateway, db_session, field, value):
    from app.db.models.refund import Refund, RefundStatus
    payload = checkout_payload(client, gateway, checkout_order)
    assert client.post('/api/payments/verify', json=payload).status_code == 200
    original = gateway.payment.refund
    def wrong(*args, **kwargs):
        response = original(*args, **kwargs)
        response[field] = value
        return response
    gateway.payment.refund = wrong
    client.post(f'/api/orders/{checkout_order}/cancel')
    db_session.expire_all()
    assert db_session.query(Payment).first().status == PaymentStatus.CAPTURED
    assert db_session.query(Refund).first().status == RefundStatus.FAILED
    assert db_session.query(Order).first().status != OrderStatus.REFUNDED


def test_capture_storage_excludes_payer_details(client, checkout_order, gateway, db_session):
    payload = checkout_payload(client, gateway, checkout_order)
    gateway.payments[payload['razorpayPaymentId']].update(email='private@example.test', contact='9999999999', card={'last4': '1111'})
    assert client.post('/api/payments/verify', json=payload).status_code == 200
    saved = db_session.query(Payment).first().raw_payload
    assert saved['id'] == payload['razorpayPaymentId']
    assert not {'email', 'contact', 'card'} & saved.keys()


def test_stored_payment_amount_mismatch_blocks_release(client, checkout_order, gateway, db_session):
    payload = checkout_payload(client, gateway, checkout_order)
    db_session.query(Payment).first().amount = 1
    db_session.commit()
    assert client.post('/api/payments/verify', json=payload).status_code == 409
    assert db_session.query(OTP).count() == 0


def test_late_capture_webhook_refunds_once_without_printing(client, checkout_order, gateway, db_session):
    from unittest.mock import Mock
    payload = checkout_payload(client, gateway, checkout_order)
    assert client.post(f'/api/orders/{checkout_order}/cancel').status_code == 200
    gateway.payment.refund = Mock(wraps=gateway.payment.refund)
    body = json.dumps({'event': 'payment.captured', 'payload': {'payment': {
        'entity': gateway.payments[payload['razorpayPaymentId']]}}}).encode()
    for _ in range(2):
        assert client.post('/api/payments/webhook', content=body,
            headers={'X-Razorpay-Signature': sign_payload(body)}).status_code == 200
    assert gateway.payment.refund.call_count == 1
    assert db_session.query(Order).first().status == OrderStatus.REFUNDED
    assert db_session.query(OTP).count() == 0
    assert db_session.query(PrintJob).count() == 0


def test_worker_recovers_closed_tab_once(client, checkout_order, gateway, db_session):
    from app.services.payment_service import payment_service
    checkout_payload(client, gateway, checkout_order)
    payment_service.reconcile_pending(db_session)
    payment_service.reconcile_pending(db_session)
    assert db_session.get(Order, checkout_order).status == OrderStatus.WAITING_FOR_OTP
    assert db_session.query(PrintJob).count() == 1
    assert db_session.query(OTP).count() == 1


def test_retry_after_capture_does_not_reopen_checkout(client, checkout_order, gateway, db_session):
    checkout_payload(client, gateway, checkout_order)
    response = client.post('/api/payments/create', json={'orderId': checkout_order})
    assert response.status_code == 409
    assert response.json()['error'] == 'PAYMENT_ALREADY_CONFIRMED'
    assert len(gateway.orders) == 1
    assert db_session.query(PrintJob).count() == 1


def test_authorized_payment_blocks_retry(client, checkout_order, gateway, db_session):
    payload = checkout_payload(client, gateway, checkout_order)
    gateway.payments[payload['razorpayPaymentId']]['status'] = 'authorized'
    response = client.post('/api/payments/create', json={'orderId': checkout_order})
    assert response.status_code == 409
    assert response.json()['error'] == 'PAYMENT_PROCESSING'
    assert len(gateway.orders) == 1
    assert db_session.query(PrintJob).count() == 0


def test_gateway_outage_blocks_retry(client, checkout_order, gateway):
    client.post('/api/payments/create', json={'orderId': checkout_order})
    def unavailable(*args, **kwargs):
        raise TimeoutError()
    gateway.order.payments = unavailable
    assert client.post('/api/payments/create', json={'orderId': checkout_order}).status_code == 502
    assert len(gateway.orders) == 1


def test_concurrent_checkout_reuses_one_gateway_order(checkout_order, gateway, db_session, tmp_path):
    from concurrent.futures import ThreadPoolExecutor
    from threading import Barrier
    from sqlalchemy import create_engine, select
    from sqlalchemy.orm import sessionmaker
    from app.config.database import Base
    from app.services.payment_service import payment_service
    engine = create_engine('sqlite:///' + str(tmp_path / 'race.db'), connect_args={'timeout': 15})
    Base.metadata.create_all(engine)
    with engine.begin() as target:
        for table in Base.metadata.sorted_tables:
            rows = [dict(row) for row in db_session.execute(select(table)).mappings()]
            if rows:
                target.execute(table.insert(), rows)
    sessions = sessionmaker(bind=engine)
    barrier = Barrier(2)
    def checkout():
        with sessions() as db:
            barrier.wait()
            result = payment_service.create_payment(db, checkout_order)
            db.commit()
            return result.razorpayOrderId
    try:
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: checkout(), range(2)))
        assert results[0] == results[1]
        assert len(gateway.orders) == 1
        gateway.capture(results[0])
        def recover():
            with sessions() as db:
                barrier.wait()
                result = payment_service.reconcile_payment(db, checkout_order)
                db.commit()
                return result['paid']
        with ThreadPoolExecutor(max_workers=2) as pool:
            assert all(pool.map(lambda _: recover(), range(2)))
        with sessions() as db:
            assert db.query(PrintJob).filter_by(order_id=checkout_order).count() == 1
            assert db.query(OTP).filter_by(order_id=checkout_order).count() == 1
    finally:
        engine.dispose()


@pytest.mark.parametrize("matches", [True, False])
def test_lost_refund_response_recovers_only_matching_order(client, checkout_order, gateway, db_session, matches):
    from unittest.mock import Mock
    from app.db.models.refund import Refund, RefundStatus
    from app.services.refund_service import RefundService
    payload = checkout_payload(client, gateway, checkout_order)
    assert client.post('/api/payments/verify', json=payload).status_code == 200
    saved = []
    original = gateway.payment.refund

    def lost_response(payment_id, data, **kwargs):
        entity = original(payment_id, data, **kwargs)
        entity["notes"] = {"orderId": checkout_order if matches else "unrelated-order"}
        saved.append(entity)
        raise TimeoutError("Response lost")

    gateway.payment.refund = Mock(side_effect=lost_response)
    client.post(f'/api/orders/{checkout_order}/cancel')
    gateway.payment.fetch_multiple_refund = Mock(return_value={"items": saved})
    RefundService.reconcile_pending(db_session)
    RefundService.reconcile_pending(db_session)
    db_session.expire_all()
    refund = db_session.query(Refund).one()
    assert refund.status == (RefundStatus.COMPLETED if matches else RefundStatus.FAILED)
    assert gateway.payment.refund.call_count == 1
    assert db_session.query(Payment).one().status == (PaymentStatus.REFUNDED if matches else PaymentStatus.CAPTURED)


@pytest.mark.parametrize("provider_status,expected", [(None, "NOT_ATTEMPTED"), ("authorized", "AUTHORIZED"), ("failed", "FAILED")])
def test_payment_status_explains_provider_outcome(client, checkout_order, gateway, provider_status, expected):
    payment = client.post('/api/payments/create', json={'orderId': checkout_order}).json()
    if provider_status:
        entity = gateway.capture(payment['razorpayOrderId'])
        entity['status'] = provider_status
    result = client.post('/api/payments/reconcile', json={'orderId': checkout_order})
    assert result.status_code == 200
    assert result.json()['status'] == expected
    assert result.json()['paid'] is False


def test_payment_status_before_checkout_is_not_started(client, checkout_order):
    assert client.post('/api/payments/reconcile', json={'orderId': checkout_order}).json()['status'] == 'NOT_STARTED'


@pytest.mark.parametrize("same_owner", [True, False])
def test_checkout_recovers_lost_create_response(client, checkout_order, gateway, db_session, same_owner):
    create = gateway.order.create

    def lose_response(request, **kwargs):
        entity = create(request)
        if not same_owner:
            entity["notes"] = {"source_app": "other", "orderId": checkout_order}
        raise TimeoutError()

    gateway.order.create = lose_response
    result = client.post("/api/payments/create", json={"orderId": checkout_order})
    if same_owner:
        assert result.status_code == 201
        retry = client.post("/api/payments/create", json={"orderId": checkout_order})
        assert retry.json()["razorpayOrderId"] == result.json()["razorpayOrderId"]
    else:
        assert result.status_code == 502
        assert db_session.query(Payment).count() == 0
    assert len(gateway.orders) == 1
    assert db_session.query(OTP).count() == 0


def test_uncertain_attempt_blocks_checkout_and_is_reported_before_print(client, checkout_order, gateway, db_session):
    import io
    import openpyxl
    from app.services.export_service import ExportService

    payload = checkout_payload(client, gateway, checkout_order)
    gateway.payments[payload["razorpayPaymentId"]]["status"] = "created"
    retry = client.post("/api/payments/create", json={"orderId": checkout_order})
    assert retry.status_code == 409
    assert retry.json()["error"] == "PAYMENT_PROCESSING"
    result = client.post("/api/payments/reconcile", json={"orderId": checkout_order})
    assert result.json()["paid"] is False
    assert db_session.query(PrintJob).count() == 0
    sheet = openpyxl.load_workbook(io.BytesIO(ExportService.generate_excel_report(db_session)))["Payments"]
    headers, row = list(sheet.values)
    record = dict(zip(headers, row))
    assert record["Order ID"] == checkout_order
    assert payload["razorpayPaymentId"] in record["Gateway attempts"]
    assert record["Requested"] == 4 and record["Net captured"] == 0


def test_unsubmitted_refund_retries_same_request(client, checkout_order, gateway, db_session):
    from app.db.models.refund import Refund, RefundStatus
    from app.services.refund_service import RefundService
    payload = checkout_payload(client, gateway, checkout_order)
    assert client.post("/api/payments/verify", json=payload).status_code == 200
    submit = gateway.payment.refund
    requests = []

    def interrupted(payment_id, data, headers, **kwargs):
        requests.append((payment_id, data, headers.copy()))
        if len(requests) == 1:
            raise ConnectionError()
        return submit(payment_id, data)

    gateway.payment.refund = interrupted
    gateway.payment.fetch_multiple_refund = lambda *args, **kwargs: {"items": []}
    client.post(f"/api/orders/{checkout_order}/cancel")
    repeated_cancel = client.post(f"/api/orders/{checkout_order}/cancel")
    assert repeated_cancel.json()["refundRequired"] is True
    assert repeated_cancel.json()["refundStatus"] == "FAILED"
    RefundService.reconcile_pending(db_session)
    RefundService.reconcile_pending(db_session)
    assert len(requests) == 2 and requests[0] == requests[1]
    refund = db_session.query(Refund).one()
    assert requests[0][2]["X-Refund-Idempotency"] == refund.id
    assert refund.status == RefundStatus.COMPLETED
    assert db_session.query(Payment).one().status == PaymentStatus.REFUNDED


def test_late_capture_crash_before_refund_intent_is_recoverable(client, checkout_order, gateway, db_session, monkeypatch):
    from app.services.payment_service import payment_service
    from app.services.refund_service import refund_service
    payload = checkout_payload(client, gateway, checkout_order)
    assert client.post(f"/api/orders/{checkout_order}/cancel").status_code == 200

    def crash(*args, **kwargs):
        raise RuntimeError("Interrupted before recording refund")

    with monkeypatch.context() as patch:
        patch.setattr(refund_service, "process_refund", crash)
        with pytest.raises(RuntimeError):
            payment_service.reconcile_payment(db_session, checkout_order)
        db_session.rollback()
    assert db_session.query(Payment).one().status == PaymentStatus.PENDING
    payment_service.reconcile_pending(db_session)
    assert db_session.query(Payment).one().status == PaymentStatus.REFUNDED
    assert db_session.query(OTP).count() == 0


def test_gateway_mode_and_invalid_signature(client, checkout_order, gateway):
    assert client.get("/api/payments/capabilities").json() == {"paymentMode": "test"}
    payload = checkout_payload(client, gateway, checkout_order)
    payload["razorpaySignature"] = chr(0xE9) * 64
    response = client.post("/api/payments/verify", json=payload)
    assert response.status_code == 400 and response.json()["error"] == "INVALID_SIGNATURE"


def test_retry_rejects_changed_quote(client, checkout_order, gateway, db_session):
    client.post("/api/payments/create", json={"orderId": checkout_order})
    db_session.get(Order, checkout_order).amount = 10
    db_session.commit()
    retry = client.post("/api/payments/create", json={"orderId": checkout_order})
    assert retry.status_code == 409 and retry.json()["error"] == "PAYMENT_MISMATCH"
    assert len(gateway.orders) == 1

def test_report_distinguishes_refunded_payment_from_income(client, checkout_order, gateway, db_session):
    import io
    from datetime import datetime
    import openpyxl
    from app.services.export_service import ExportService

    payload = checkout_payload(client, gateway, checkout_order)
    assert client.post("/api/payments/verify", json=payload).status_code == 200
    assert client.post(f"/api/orders/{checkout_order}/cancel").status_code == 200
    payment = db_session.query(Payment).one()
    payment.created_at = datetime(2026, 11, 28, 20, 0, 0)
    db_session.commit()
    workbook = openpyxl.load_workbook(io.BytesIO(ExportService.generate_excel_report(db_session)))
    headers, row = list(workbook["Payments"].values)
    record = dict(zip(headers, row))
    assert record["Checkout created (IST)"] == "2026-11-29 01:30:00 IST"
    assert record["Captured payment ID"] == payload["razorpayPaymentId"]
    assert (record["Captured"], record["Refunded"], record["Net captured"]) == (4, 4, 0)
    assert record["Refund status"] == "COMPLETED"
    filtered = openpyxl.load_workbook(io.BytesIO(ExportService.generate_excel_report(db_session, user_id=-1)))
    assert filtered["Payments"].max_row == 1
