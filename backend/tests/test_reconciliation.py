import io
import json
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import openpyxl
import pytest

from app.config.settings import settings
from app.db.models.audit_log import AuditLog
from app.db.models.order import Order, OrderStatus
from app.db.models.payment import Payment, PaymentStatus
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.db.models.refund import Refund, RefundStatus
from app.db.models.settlement import Settlement, SettlementItem, SettlementSync
from app.db.models.user import User, UserRole
from app.api.dependencies import get_current_admin
from app.main import app
from app.services import settlement_sync
from app.services.payment_service import payment_service
from app.services.reconciliation_service import build_report
from tests.conftest import sign_out, checkout_payload, confirm_printer, sign_payload
from tests.test_payment_gateway import checkout_order  # noqa: F401

NOW = datetime.now(timezone.utc)
MONTH = settlement_sync.current_month()
UTR = "AXISCN0987654321"


def epoch(value=None):
    return int((value or NOW).timestamp())


@pytest.fixture
def razorpay(gateway):
    """Settlement endpoints with the documented Razorpay response shape."""
    gateway.recon, gateway.batches = [], []

    def page(rows, data):
        return {"entity": "collection", "items": rows[data["skip"]:data["skip"] + data["count"]]}
    gateway.settlement = SimpleNamespace(
        report=lambda data, **kw: page(gateway.recon if f"{data['year']}-{data['month']:02d}" == MONTH else [], data),
        all=lambda data, **kw: page(gateway.batches, data),
        fetch=lambda settlement_id, **kw: next(b for b in gateway.batches if b["id"] == settlement_id))
    return gateway


def recon(entity_id, kind="payment", amount=400, fee=8, settlement="setl_one", **extra):
    credit = amount - fee if kind == "payment" else 0
    return {"entity_id": entity_id, "type": kind, "debit": 0 if kind == "payment" else amount, "credit": credit,
            "amount": amount, "currency": "INR", "fee": fee if kind == "payment" else 0, "tax": 0, "on_hold": False,
            "settled": True, "created_at": epoch(), "settled_at": epoch(), "settlement_id": settlement,
            "payment_id": None, "order_id": None, "order_receipt": None, **extra}


def settlement(amount, id="setl_one", status="processed", utr=UTR):
    return {"id": id, "entity": "settlement", "amount": amount, "status": status, "fees": 0, "tax": 0,
            "utr": utr, "created_at": epoch()}


@pytest.fixture
def admin(client, db_session):
    user = User(email="accounts@nec.edu.in", full_name="Accounts Admin", password_hash="x",
                role=UserRole.ADMIN, is_active=True)
    db_session.add(user)
    db_session.commit()
    app.dependency_overrides[get_current_admin] = lambda: user
    return user


@pytest.fixture
def paid(client, checkout_order, razorpay, db_session):  # noqa: F811
    payload = checkout_payload(client, razorpay, checkout_order)
    assert client.post("/api/payments/verify", json=payload).status_code == 200
    return db_session.query(Payment).one()


def report(client):
    response = client.get("/api/admin/reconciliation", params={"month": MONTH})
    assert response.status_code == 200, response.text
    assert response.headers["cache-control"] == "no-store"
    return response.json()


def codes(client):
    return [issue["code"] for issue in report(client)["issues"]]


def upload(client, content, name="statement.csv"):
    return client.post("/api/admin/reconciliation/statement", files={"file": (name, content)})


def statement(*rows, header="Txn Date,Description,Ref No,Debit,Credit,Balance"):
    return "\n".join(["Account Name,National Engineering College", "", header, *rows]).encode()


def today():
    return settlement_sync.datetime.now(settlement_sync.IST).strftime("%d/%m/%Y")


@pytest.mark.parametrize("method,path", [
    ("get", ""), ("get", f"/transactions?month={MONTH}"), ("get", f"/export?month={MONTH}"), ("post", "/sync"),
    ("post", "/statement"), ("put", "/settlements/setl_one/bank"), ("delete", "/settlements/setl_one/bank"),
    ("post", "/reviews")])
def test_every_endpoint_requires_an_administrator(client, method, path):
    sign_out(client)
    assert getattr(client, method)("/api/admin/reconciliation" + path).status_code == 401


def test_payment_is_followed_from_order_to_bank_credit(client, admin, paid, razorpay, db_session):
    assert report(client)["summary"] == {"collected": 4.0, "refunded": 0, "fees": 0, "bank_verified": 0,
                                         "settled": 0, "awaiting": 4.0, "open_issues": 0}
    # Another college system shares the merchant account and this settlement.
    razorpay.recon = [recon(paid.razorpay_payment_id, order_id=paid.razorpay_order_id),
                      recon("pay_SchoolFees1", amount=5000000, fee=0, order_receipt="fee_123")]
    razorpay.batches = [settlement(5000392), settlement(700, id="setl_other", utr="OTHERUTR123456")]
    assert settlement_sync.sync_month(db_session, MONTH) is True
    assert [item.entity_id for item in db_session.query(SettlementItem)] == [paid.razorpay_payment_id]
    assert [record.id for record in db_session.query(Settlement)] == ["setl_one"]
    data = report(client)
    assert data["summary"]["settled"] == 3.92 and data["summary"]["fees"] == 0.08 and data["issues"] == []
    assert data["settlements"][0]["printing_net"] == 3.92 and not data["settlements"][0]["bank_verified"]

    response = upload(client, statement(
        f'{today()},PRIVATE SALARY TRANSFER,SAL998877,"2,50,000.00",,"10,00,000.00"',
        f'{today()},"NEFT CR-{UTR}-RAZORPAY SOFTWARE",0987,,"50,003.92","10,50,003.92"'))
    assert response.json() == {"verified": 1, "different": 0, "unchanged": 0}
    data = report(client)
    batch = data["settlements"][0]
    assert data["summary"]["bank_verified"] == 3.92 and data["summary"]["settled"] == 0
    assert batch["bank_verified"] and batch["checked_by"] == "Accounts Admin" and batch["bank_source"] == "STATEMENT"
    assert UTR in batch["bank_reference"]
    audit = " ".join(str(entry.meta_data) for entry in db_session.query(AuditLog))
    assert "SALARY" not in audit and "SALARY" not in str(data)
    assert upload(client, statement(f"{today()},{UTR},,,50003.92,")).json()["unchanged"] == 1


def test_statement_amount_difference_is_reported_not_verified(client, admin, paid, razorpay, db_session):
    razorpay.recon = [recon(paid.razorpay_payment_id)]
    razorpay.batches = [settlement(392)]
    settlement_sync.sync_month(db_session, MONTH)
    assert upload(client, statement(f"{today()},NEFT {UTR},,,3.00,9")).json()["different"] == 1
    data = report(client)
    assert [issue["code"] for issue in data["issues"]] == ["BANK_AMOUNT"]
    assert data["issues"][0]["amount"] == -0.92 and data["summary"]["bank_verified"] == 0
    # A debit line that mentions the UTR is not a credit.
    db_session.query(Settlement).update({"bank_source": None, "bank_amount_paise": None})
    assert upload(client, statement(f"{today()},NEFT {UTR},,3.92,,9")).json() == {
        "verified": 0, "different": 0, "unchanged": 0}


def test_statement_formats(client, admin, paid, razorpay, db_session):
    razorpay.recon = [recon(paid.razorpay_payment_id)]
    razorpay.batches = [settlement(392)]
    settlement_sync.sync_month(db_session, MONTH)

    def reset():
        db_session.query(Settlement).update({"bank_source": None, "bank_amount_paise": None})
        db_session.commit()
    book = openpyxl.Workbook()
    book.active.append(["Statement of account"])
    book.active.append(["Value Date", "Narration", "Amount (INR)", "Dr / Cr"])
    book.active.append([NOW.replace(tzinfo=None), f"RTGS/{UTR.lower()}/RAZORPAY", 3.92, "CR"])
    stream = io.BytesIO()
    book.save(stream)
    tabbed = f"Date\tParticulars\tWithdrawal Amt.\tDeposit Amt.\r\n{today()}\tNEFT {UTR}\t\t3.92\r\n"
    for content, name in ((stream.getvalue(), "a.xlsx"), (tabbed.encode(), "b.xls"), (tabbed.encode("utf-16"), "c.xls"),
                          (f"Date,Type,Amount,Details\n{today()},Credit,₹ 3.92,{UTR}".encode(), "d.csv")):
        reset()
        assert upload(client, content, name).json() == {"verified": 1, "different": 0, "unchanged": 0}, name
        assert db_session.query(Settlement).one().bank_credited_on is not None
    reset()
    assert upload(client, f"Date,Type,Amount,Details\n{today()},Debit,3.92,{UTR}".encode()).json()["verified"] == 0
    for bad in (b"%PDF-1.7", b"\xd0\xcf\x11\xe0legacy", b"PK\x03\x04broken", b"hello,world\n1,2", b"x" * (5 * 1024 * 1024 + 1)):
        response = upload(client, bad)
        assert response.status_code == 422 and response.json()["error"] == "INVALID_STATEMENT"


def test_manual_verification_is_audited_and_cleared_when_razorpay_changes(client, admin, paid, razorpay, db_session):
    razorpay.recon = [recon(paid.razorpay_payment_id)]
    razorpay.batches = [settlement(392)]
    settlement_sync.sync_month(db_session, MONTH)
    url = "/api/admin/reconciliation/settlements/setl_one/bank"
    day = datetime.strptime(today(), "%d/%m/%Y").date()
    assert client.put(url, json={"credited_on": str(day + timedelta(days=1)), "reference": UTR}).status_code == 422
    assert client.put(url, json={"credited_on": str(day), "reference": "  "}).status_code == 422
    assert client.put(url.replace("one", "none"), json={"credited_on": str(day), "reference": UTR}).status_code == 404
    assert client.put(url, json={"credited_on": str(day), "reference": UTR}).status_code == 204
    assert report(client)["settlements"][0]["bank_verified"]
    settlement_sync.sync_month(db_session, MONTH)
    assert report(client)["settlements"][0]["bank_verified"]
    razorpay.batches = [settlement(391)]
    settlement_sync.sync_month(db_session, MONTH)
    data = report(client)
    assert not data["settlements"][0]["bank_verified"]
    assert [issue["code"] for issue in data["issues"]] == ["SETTLEMENT_TOTAL"]
    assert client.delete(url).status_code == 204
    actions = [entry.action for entry in db_session.query(AuditLog)]
    assert "SETTLEMENT_BANK_VERIFIED" in actions and "SETTLEMENT_BANK_CLEARED" in actions


def test_differences_between_razorpay_and_orders(client, admin, checkout_order, razorpay, db_session):  # noqa: F811
    client.post("/api/payments/create", json={"orderId": checkout_order})
    pending = db_session.query(Payment).one()
    razorpay.recon = [
        recon("pay_unconfirmed", order_id=pending.razorpay_order_id, order_receipt="printer_abc"),
        recon("pay_unknown", order_receipt="printer_lost"),
        recon("rfnd_unknown", kind="refund", payment_id="pay_unknown")]
    razorpay.batches = [settlement(384)]
    assert settlement_sync.sync_month(db_session, MONTH)
    assert sorted(codes(client)) == ["PAYMENT_NOT_CONFIRMED", "PAYMENT_NOT_RECORDED", "REFUND_NOT_RECORDED"]
    key = "PAYMENT_NOT_RECORDED:pay_unknown"
    assert client.post("/api/admin/reconciliation/reviews", json={"key": "X:1", "note": "checked"}).status_code == 422
    assert client.post("/api/admin/reconciliation/reviews",
                       json={"key": key, "note": "=Refunded by the accounts office"}).status_code == 204
    data = report(client)
    assert data["summary"]["open_issues"] == 2
    assert data["issues"][-1]["key"] == key and data["issues"][-1]["review_note"]
    export = client.get("/api/admin/reconciliation/export", params={"month": MONTH})
    book = openpyxl.load_workbook(io.BytesIO(export.content))
    assert book.sheetnames == ["Summary", "Differences", "Settlements", "Transactions"]
    assert book["Differences"]["F4"].value == "'=Refunded by the accounts office"


def test_missing_settlement_is_reported_only_with_fresh_live_data(client, admin, paid, db_session, monkeypatch):
    paid.created_at = paid.captured_at = NOW - timedelta(days=20)
    db_session.commit()
    month = (paid.created_at.replace(tzinfo=timezone.utc).astimezone(settlement_sync.IST)).strftime("%Y-%m")

    def missing():
        return [issue["code"] for issue in build_report(db_session, month)["issues"]]
    assert missing() == []
    for value in {month, settlement_sync.shift_month(month, 1)}:
        db_session.add(SettlementSync(month=value, status="SUCCESS", succeeded_at=settlement_sync.utcnow()))
    db_session.commit()
    assert missing() == []  # Test-mode payments never settle.
    monkeypatch.setattr(settings, "RAZORPAY_KEY_ID", "rzp_live_unit")
    paid.gateway_mode = "live"
    db_session.commit()
    assert missing() == ["PAYMENT_NOT_SETTLED"]


def test_failed_sync_keeps_previous_records(client, admin, paid, razorpay, db_session):
    razorpay.recon = [recon(paid.razorpay_payment_id)]
    razorpay.batches = [settlement(392)]
    assert settlement_sync.sync_month(db_session, MONTH)
    for broken in ([{**recon("pay_x"), "amount": "400"}], [{**recon("pay_x"), "currency": "USD"}],
                   [recon("pay_x"), recon("pay_x")], ["text"]):
        razorpay.recon = broken
        assert settlement_sync.sync_month(db_session, MONTH) is False
        data = report(client)
        assert data["sync"]["status"] == "FAILED" and data["sync"]["succeeded_at"] and data["sync"]["error"]
        assert data["summary"]["settled"] == 3.92


def test_requested_sync_runs_in_the_worker(client, admin, razorpay, db_session, monkeypatch):
    ran = []
    monkeypatch.setattr(settlement_sync, "sync_month", lambda db, month: ran.append(month))
    previous = settlement_sync.shift_month(MONTH, -1)
    settlement_sync.run_due_syncs(db_session)
    assert ran == [previous, MONTH]
    for value in (previous, MONTH):
        db_session.add(SettlementSync(month=value, status="SUCCESS", started_at=settlement_sync.utcnow()))
    db_session.commit()
    settlement_sync.run_due_syncs(db_session)
    assert len(ran) == 2
    older = settlement_sync.shift_month(MONTH, -5)
    assert client.post("/api/admin/reconciliation/sync", json={"month": older}).status_code == 202
    settlement_sync.run_due_syncs(db_session)
    assert sorted(ran[2:]) == [older, settlement_sync.shift_month(older, 1)]
    for bad in ("2026-13", "2999-01", "", "2026-1"):
        assert client.post("/api/admin/reconciliation/sync", json={"month": bad}).status_code == 422


@pytest.mark.parametrize("source", ["webhook", "settlement"])
@pytest.mark.parametrize("unused_intent", [False, True])
def test_dashboard_refund_stops_the_print(client, paid, razorpay, db_session, source, unused_intent):
    order_id, payment_id = paid.order_id, paid.razorpay_payment_id
    if unused_intent:
        db_session.add(Refund(order_id=order_id, payment_id=paid.id, amount=paid.amount,
                              status=RefundStatus.NOT_REQUIRED))
        db_session.commit()
    refund = {"id": "rfnd_dashboard", "payment_id": payment_id, "amount": 400, "currency": "INR", "status": "processed"}
    razorpay.payment.refund = lambda *args, **kw: pytest.fail("A second refund must not be submitted.")
    if source == "webhook":
        body = json.dumps({"event": "refund.processed", "payload": {"refund": {"entity": refund}}}).encode()
        assert client.post("/api/payments/webhook", content=body,
                           headers={"X-Razorpay-Signature": "bad"}).status_code == 400
        for expected in ("success", "ignored"):
            response = client.post("/api/payments/webhook", content=body,
                                   headers={"X-Razorpay-Signature": sign_payload(body)})
            assert response.json()["status"] == expected
    else:
        razorpay.recon = [recon(payment_id), recon("rfnd_dashboard", kind="refund", payment_id=payment_id)]
        razorpay.batches = [settlement(0)]
        assert settlement_sync.sync_month(db_session, MONTH)
    assert db_session.get(Order, order_id).status == OrderStatus.CANCELLED
    assert db_session.query(PrintJob).one().status == PrintJobStatus.CANCELLED
    razorpay.refund = SimpleNamespace(fetch=lambda refund_id, **kw: refund)
    from app.services.refund_service import refund_service
    assert refund_service.reconcile_pending(db_session) is True
    db_session.expire_all()
    assert db_session.get(Order, order_id).status == OrderStatus.REFUNDED
    assert db_session.query(Refund).one().status == RefundStatus.COMPLETED
    assert db_session.query(Payment).one().status == PaymentStatus.REFUNDED


def test_contradictory_payment_is_flagged_without_failing_the_worker(client, admin, checkout_order, razorpay,  # noqa: F811
                                                                     db_session):
    payload = checkout_payload(client, razorpay, checkout_order)
    razorpay.payments[payload["razorpayPaymentId"]]["amount_refunded"] = 400
    assert payment_service.reconcile_pending(db_session) is True
    assert payment_service.reconcile_pending(db_session) is True
    payment = db_session.query(Payment).one()
    assert payment.review_code == "PAYMENT_REFUNDED" and payment.status == PaymentStatus.PENDING
    assert db_session.query(AuditLog).filter_by(action="PAYMENT_REVIEW_REQUIRED").count() == 1
    assert codes(client) == ["PAYMENT_REVIEW"]


def test_abandoned_checkouts_are_retired(client, checkout_order, razorpay, db_session):  # noqa: F811
    client.post("/api/payments/create", json={"orderId": checkout_order})
    payment, calls = db_session.query(Payment).one(), []
    razorpay.order.payments = lambda order_id, **kw: calls.append(order_id) or {"items": []}

    def age(created, checked):
        db_session.query(Payment).update({"created_at": NOW - created, "updated_at": NOW - checked})
        db_session.commit()
        calls.clear()
        assert payment_service.reconcile_pending(db_session) is True
        return len(calls)
    assert payment.status == PaymentStatus.PENDING
    assert age(timedelta(hours=1), timedelta(seconds=15)) == 1
    assert age(timedelta(days=3), timedelta(hours=1)) == 0
    assert age(timedelta(days=3), timedelta(hours=7)) == 1
    assert age(timedelta(days=16), timedelta(days=1)) == 0


def test_gateway_outage_still_fails_the_worker_stage(client, checkout_order, razorpay, db_session):  # noqa: F811
    client.post("/api/payments/create", json={"orderId": checkout_order})

    def down(*args, **kwargs):
        raise ConnectionError("down")
    razorpay.order.payments = down
    assert payment_service.reconcile_pending(db_session) is False


def test_test_keys_skip_old_live_checkout(client, checkout_order, razorpay, db_session, monkeypatch):  # noqa: F811
    payload = checkout_payload(client, razorpay, checkout_order)
    payment = db_session.query(Payment).one()
    assert payment.gateway_mode == "test"
    payment.gateway_mode = None
    db_session.commit()
    monkeypatch.setattr(settings, "RAZORPAY_LEGACY_MODE", "live")
    razorpay.order.payments = lambda *a, **kw: pytest.fail("Live order sent to test gateway")
    assert payment_service.reconcile_pending(db_session)
    assert client.post("/api/payments/create", json={"orderId": checkout_order}).status_code == 409
    assert client.post("/api/payments/verify", json=payload).status_code == 409
    assert db_session.query(Payment).one().status == PaymentStatus.PENDING


def test_switching_mode_isolates_refunds_and_reconciliation(client, paid, admin, db_session, monkeypatch):
    from app.services.refund_service import refund_service
    db_session.add(Refund(order_id=paid.order_id, payment_id=paid.id, amount=paid.amount,
                          status=RefundStatus.PENDING))
    db_session.commit()
    monkeypatch.setattr(settings, "RAZORPAY_KEY_ID", "rzp_live_unit")
    assert refund_service.reconcile_pending(db_session)
    assert db_session.query(Refund).one().status == RefundStatus.PENDING
    assert report(client)["summary"]["collected"] == 0


def test_statement_rejects_ambiguous_credits(client, admin, paid, razorpay, db_session):
    razorpay.recon = [recon(paid.razorpay_payment_id)]
    razorpay.batches = [settlement(392)]
    assert settlement_sync.sync_month(db_session, MONTH)
    for kind, amount, reference in [
        ("Credit", "3.92", UTR + "9"), ("CR", "3.92", "X" + UTR),
        ("Charge", "3.92", UTR), ("Deposit reversal", "3.92", UTR),
        ("Credit", "3.924", UTR), ("Credit", "NaN", UTR),
        ("Credit", "3.92 DR", UTR), ("Credit", '"3,92"', UTR),
    ]:
        content = f"Date,Type,Amount,Details\n{today()},{kind},{amount},{reference}".encode()
        assert upload(client, content).json() == {"verified": 0, "different": 0, "unchanged": 0}
    mixed = f"Date,Type,Credit,Details\n{today()},Charge,3.92,{UTR}".encode()
    assert upload(client, mixed).json()["verified"] == 0
    assert db_session.query(Settlement).one().bank_source is None
    assert upload(client, statement(f"{today()},NEFT/{UTR}/BANK,,,3.92,")).json()["verified"] == 1


def test_one_credit_must_identify_one_settlement(client, admin, paid, razorpay, db_session):
    razorpay.recon = [recon(paid.razorpay_payment_id)]
    razorpay.batches = [settlement(392)]
    assert settlement_sync.sync_month(db_session, MONTH)
    other = Settlement(id="setl_second", amount_paise=392, status="processed", utr="SECOND1234", created_at=NOW)
    db_session.add(other)
    db_session.commit()
    assert upload(client, statement(f"{today()},{UTR}/SECOND1234,,,3.92,")).json()["verified"] == 0
    other.utr = UTR
    db_session.commit()
    assert upload(client, statement(f"{today()},{UTR},,,3.92,")).json()["verified"] == 0


def test_capture_month_survives_replay_and_refund(client, admin, paid, razorpay, db_session):
    start, _ = settlement_sync.month_bounds(MONTH)
    previous = settlement_sync.shift_month(MONTH, -1)
    assert paid.captured_at is not None
    paid.created_at = start - timedelta(seconds=1)
    paid.captured_at = start
    db_session.commit()
    entity = razorpay.payments[paid.razorpay_payment_id]
    body = json.dumps({"event": "payment.captured", "payload": {"payment": {"entity": entity}}}).encode()
    assert client.post("/api/payments/webhook", content=body,
                       headers={"X-Razorpay-Signature": sign_payload(body)}).status_code == 200
    db_session.refresh(paid)
    assert paid.captured_at == start
    assert build_report(db_session, previous)["summary"]["collected"] == 0
    assert report(client)["summary"]["collected"] == 4
    paid.status = PaymentStatus.REFUNDED
    db_session.commit()
    assert report(client)["summary"]["collected"] == 4


def test_delayed_capture_event_corrects_month_without_duplicate_job(client, admin, paid, razorpay, db_session):
    start, _ = settlement_sync.month_bounds(MONTH)
    paid.created_at = start - timedelta(minutes=2)
    db_session.commit()
    entity = razorpay.payments[paid.razorpay_payment_id]
    event_time = int(start.replace(tzinfo=timezone.utc).timestamp()) - 1
    body = json.dumps({"event": "payment.captured", "created_at": event_time,
                       "payload": {"payment": {"entity": entity}}}).encode()
    for _ in range(2):
        assert client.post("/api/payments/webhook", content=body,
                           headers={"X-Razorpay-Signature": sign_payload(body)}).status_code == 200
    assert db_session.query(PrintJob).count() == 1
    assert report(client)["summary"]["collected"] == 0
    assert build_report(db_session, settlement_sync.shift_month(MONTH, -1))["summary"]["collected"] == 4


def test_legacy_capture_uses_gateway_transaction_month(client, admin, paid, razorpay, db_session):
    paid.created_at = settlement_sync.month_bounds(MONTH)[0] - timedelta(seconds=1)
    paid.captured_at = None
    db_session.commit()
    previous = settlement_sync.shift_month(MONTH, -1)
    assert build_report(db_session, previous)["summary"]["collected"] == 4
    razorpay.recon = [recon(paid.razorpay_payment_id)]
    razorpay.batches = [settlement(392)]
    assert settlement_sync.sync_month(db_session, MONTH)
    assert build_report(db_session, previous)["summary"]["collected"] == 0
    assert report(client)["summary"]["collected"] == 4


def test_dashboard_refund_rolls_back_with_cancellation(paid, razorpay, db_session, monkeypatch):
    from app.services.order_service import order_service

    entity = {"id": "rfnd_interrupted", "payment_id": paid.razorpay_payment_id,
              "amount": 400, "currency": "INR", "status": "processed"}
    razorpay.payment.refund = lambda *a, **kw: pytest.fail("Duplicate refund")

    def interrupt(*args, **kwargs):
        assert db_session.query(Refund).one().razorpay_refund_id == entity["id"]
        raise RuntimeError("Interrupted before cancellation")

    with monkeypatch.context() as patch:
        patch.setattr(order_service, "cancel_order", interrupt)
        with pytest.raises(RuntimeError, match="Interrupted"):
            payment_service.record_gateway_refund(db_session, entity)
    db_session.rollback()
    assert db_session.query(Refund).count() == 0
    assert db_session.query(AuditLog).filter_by(action="GATEWAY_REFUND_RECORDED").count() == 0
    assert payment_service.record_gateway_refund(db_session, entity)
    assert not payment_service.record_gateway_refund(db_session, entity)
    assert db_session.query(Refund).count() == 1
    assert db_session.query(PrintJob).one().status == PrintJobStatus.CANCELLED


@pytest.mark.parametrize("repair", ["webhook", "worker", "completed"])
def test_stranded_dashboard_refund_blocks_release_and_recovers(
        client, paid, db_session, razorpay, test_print_server, repair):
    from app.services.otp_service import otp_service
    from app.services.refund_service import refund_service
    from app.utils.errors import AppException

    order_id = paid.order_id
    confirm_printer(client, order_id)
    code = client.get(f"/api/orders/{order_id}/otp").json()["otp"]
    entity = {"id": "rfnd_stranded", "payment_id": paid.razorpay_payment_id,
              "amount": 400, "currency": "INR", "status": "processed"}
    razorpay.payment.refund = lambda *a, **kw: pytest.fail("Duplicate refund")
    razorpay.refund = SimpleNamespace(fetch=lambda *a, **kw: entity)
    # Simulate a refund committed by the old release with a live OTP.
    state = RefundStatus.PROCESSING
    if repair == "completed":
        paid.status, state = PaymentStatus.REFUNDED, RefundStatus.COMPLETED
    db_session.add(Refund(order_id=order_id, payment_id=paid.id, amount=paid.amount,
                          razorpay_refund_id=entity["id"], status=state))
    db_session.commit()
    with pytest.raises(AppException) as error:
        otp_service.verify_and_release_job(db_session, test_print_server.id, code)
    assert error.value.error_code == "PAYMENT_REFUNDED"
    db_session.rollback()
    if repair == "webhook":
        assert payment_service.record_gateway_refund(db_session, entity)
        assert db_session.get(Order, order_id).status == OrderStatus.CANCELLED
    assert refund_service.reconcile_pending(db_session)
    assert db_session.query(Refund).one().status == RefundStatus.COMPLETED
    assert db_session.get(Order, order_id).status == OrderStatus.REFUNDED
    assert db_session.query(PrintJob).one().status == PrintJobStatus.CANCELLED
