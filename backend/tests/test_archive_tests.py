from contextlib import nullcontext

import pytest

from app import archive_tests
from app.db.base import AuditLog, Document, Order, Payment, PrintJob, Refund
from app.services.admin_service import admin_service
from app.services.order_service import order_service
from app.services.report_service import ReportService
from app.services.reconciliation_service import build_report
from app.services.settlement_sync import current_month


@pytest.fixture
def orders(db_session, test_user, test_print_server, monkeypatch):
    monkeypatch.setattr(archive_tests, "SessionLocal", lambda: nullcontext(db_session))
    db_session.add(Document(id="doc", original_filename="sample.pdf", stored_filename="sample.pdf",
                            storage_key="sample.pdf", mime_type="application/pdf", file_size=10,
                            sha256="b" * 64, page_count=1, session_token="fixture"))
    db_session.flush()
    for key, mode in (("trial", "test"), ("real", "live"), ("old", None), ("other", "live")):
        db_session.add(Order(id=key, user_id=test_user.id, document_id="doc", print_server_id=test_print_server.id,
                             total_pages=1, amount=2, status="COMPLETED", print_settings={}))
        db_session.flush()
        db_session.add(Payment(id=key, order_id=key, amount=2, razorpay_order_id="gateway_" + key,
                               gateway_mode=mode, status="CAPTURED"))
        db_session.add(PrintJob(id=key, order_id=key, server_id=test_print_server.id, status="COMPLETED"))
    db_session.commit()
    return db_session


def test_archive_preview_apply_and_restore(orders, test_user, monkeypatch, capsys):
    original = orders.get(Order, "trial").updated_at
    archive_tests.main([])
    output = capsys.readouterr().out
    assert "trial" in output and "real" not in output and "old" not in output
    assert orders.query(Order).filter(Order.test_archived_at.is_not(None)).count() == 0
    monkeypatch.setattr("builtins.input", lambda _: "ARCHIVE 1")
    archive_tests.main(["--apply"])
    assert orders.get(Order, "trial").updated_at == original
    assert {o.id for o in order_service.get_orders_for_user(orders, test_user.id)} == {"real", "old", "other"}
    assert ReportService.get_print_job_logs(orders).total == 3
    assert admin_service.get_dashboard_metrics(orders).total_print_jobs == 3
    assert orders.query(Payment).count() == orders.query(PrintJob).count() == 4
    monkeypatch.setattr("builtins.input", lambda _: "RESTORE trial")
    archive_tests.main(["--restore", "trial", "--apply"])
    assert ReportService.get_print_job_logs(orders).total == 4
    assert orders.query(AuditLog).filter_by(entity_id="trial").count() == 2


def test_live_requires_exact_id_and_confirmation(orders, monkeypatch):
    with pytest.raises(SystemExit):
        archive_tests.main(["--list-live", "--apply"])
    monkeypatch.setattr("builtins.input", lambda _: "ARCHIVE 1")
    with pytest.raises(SystemExit):
        archive_tests.main(["--live-order", "real", "--apply"])
    monkeypatch.setattr("builtins.input", lambda _: "ARCHIVE real")
    archive_tests.main(["--live-order", "real", "--apply"])
    assert orders.get(Order, "real").test_archived_at
    assert orders.get(Order, "other").test_archived_at is None
    assert orders.get(Order, "trial").test_archived_at is None
    assert orders.get(Payment, "real").status == "CAPTURED"


def test_reconciliation_keeps_real_money_and_hides_archived_sandbox_payments(orders, monkeypatch):
    monkeypatch.setattr(archive_tests.settings, "RAZORPAY_LEGACY_MODE", "live")
    monkeypatch.setattr(archive_tests.settings, "RAZORPAY_KEY_ID", "rzp_test_fixture")
    assert build_report(orders, current_month())["summary"]["collected"] == 2
    monkeypatch.setattr("builtins.input", lambda _: "ARCHIVE 1")
    archive_tests.main(["--apply"])
    assert build_report(orders, current_month())["summary"]["collected"] == 0
    monkeypatch.setattr("builtins.input", lambda _: "ARCHIVE old")
    archive_tests.main(["--live-order", "old", "--apply"])
    assert orders.get(Order, "old").test_archived_at
    monkeypatch.setattr(archive_tests.settings, "RAZORPAY_KEY_ID", "rzp_live_fixture")
    assert build_report(orders, current_month())["summary"]["collected"] == 6


@pytest.mark.parametrize("blocked", ["printing", "review", "refund", "pending", "unknown"])
def test_unsafe_orders_are_excluded(orders, blocked, monkeypatch):
    if blocked == "printing":
        orders.get(PrintJob, "trial").status = "PRINTING"
    elif blocked == "review":
        orders.get(Payment, "trial").review_code = "REVIEW"
    elif blocked == "refund":
        orders.add(Refund(order_id="trial", payment_id="trial", amount=2, status="PROCESSING"))
    elif blocked == "pending":
        orders.get(Payment, "trial").status = "PENDING"
    else:
        orders.get(Payment, "trial").gateway_mode = None
    orders.commit()
    monkeypatch.setattr("builtins.input", lambda _: pytest.fail("Must not prompt for blocked rows"))
    archive_tests.main(["--apply"])
    assert orders.get(Order, "trial").test_archived_at is None


def test_change_during_confirmation_aborts(orders, monkeypatch):
    def change(_):
        orders.get(Payment, "trial").gateway_mode = "live"
        orders.commit()
        return "ARCHIVE 1"
    monkeypatch.setattr("builtins.input", change)
    with pytest.raises(SystemExit):
        archive_tests.main(["--apply"])
    assert orders.get(Order, "trial").test_archived_at is None
    assert orders.query(AuditLog).count() == 0
