"""Regression tests for the 2026-12-06 failure-simulation review."""
from datetime import timedelta
from app.db.models.document import Document
from app.db.models.order import Order, OrderStatus
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.db.models.printer import Printer
from app.db.models.refund import Refund
from app.services.storage_service import storage_service
from tests.conftest import create_sample_pdf, checkout_payload, confirm_printer

AGENT = {"Authorization": "Bearer test-agent-device-token-secret"}
QUEUE = "HP_LaserJet_400_M401dn_F36EC0"


def upload(client, pages=2, name="f.pdf"):
    response = client.post("/api/documents/upload", files={"file": (name, create_sample_pdf(pages), "application/pdf")})
    assert response.status_code == 201
    return response.json()["documentId"]


def paid(client, gateway, station, document=None, **settings):
    response = client.post("/api/orders", json={"documentId": document or upload(client), "printServerId": station.id,
                                                "settings": settings})
    assert response.status_code == 201, response.text
    order_id = response.json()["id"]
    assert client.post("/api/payments/verify", json=checkout_payload(client, gateway, order_id)).status_code == 200
    return order_id


def released(client, gateway, station, **settings):
    order_id = paid(client, gateway, station, **settings)
    confirm_printer(client, order_id, QUEUE)
    response = client.post("/api/agent/release", headers=AGENT,
                           json={"otp": client.get(f"/api/orders/{order_id}/otp").json()["otp"]})
    assert response.status_code == 200, response.text
    return order_id, response.json()["jobId"]


def status(client, job, **body):
    return client.post(f"/api/agent/jobs/{job}/status", headers=AGENT, json=body)


def test_redelivered_failure_from_earlier_attempt_is_ignored(client, gateway, test_print_server, db_session):
    order_id, job = released(client, gateway, test_print_server)
    claim = f"/api/agent/jobs/{job}/claim"
    assert client.post(claim, headers=AGENT).json()["claimed"]
    stale = {"status": "FAILED", "errorCode": "FILE_NOT_FOUND", "eventId": "attempt-1-failed"}
    assert status(client, job, **stale).json()["status"] == "RELEASED"
    assert client.post(claim, headers=AGENT).json()["claimed"]
    assert status(client, job, status="PRINTING", cupsJobId="42", eventId="attempt-2-printing").is_success
    # The first attempt's failure arrives again, and a new pre-submission failure from it too.
    assert status(client, job, **stale).json()["status"] == "PRINTING"
    assert status(client, job, status="FAILED", errorCode="FILE_NOT_FOUND", eventId="late").json()["status"] == "PRINTING"
    assert db_session.query(Refund).filter_by(order_id=order_id).first() is None
    assert status(client, job, status="COMPLETED", cupsJobId="42", eventId="attempt-2-done").json()["status"] == "COMPLETED"
    db_session.expire_all()
    assert db_session.get(Order, order_id).status == OrderStatus.COMPLETED


def test_release_refused_when_printer_lost_duplex_after_payment(client, gateway, test_print_server, db_session):
    order_id = paid(client, gateway, test_print_server, sides="two-sided-long-edge")
    confirm_printer(client, order_id, QUEUE)
    code = client.get(f"/api/orders/{order_id}/otp").json()["otp"]
    db_session.get(Printer, "TEST-PRINTER-0").supports_duplex = False
    db_session.commit()
    assert client.get(f"/api/orders/{order_id}").json()["errorCode"] == "PRINTER_NO_LONGER_SUITABLE"
    response = client.post("/api/agent/release", headers=AGENT, json={"otp": code})
    assert response.status_code == 409
    assert response.json()["error"] == "PRINTER_NO_LONGER_SUITABLE"
    assert db_session.get(Order, order_id).status == OrderStatus.WAITING_FOR_OTP


def test_disabled_or_changed_printer_cannot_claim_released_job(client, gateway, test_print_server, db_session):
    _, job = released(client, gateway, test_print_server)
    printer = db_session.get(Printer, "TEST-PRINTER-0")
    printer.is_enabled = False
    db_session.commit()
    assert client.post(f"/api/agent/jobs/{job}/claim", headers=AGENT).json()["claimed"] is False
    assert db_session.get(PrintJob, job).status == PrintJobStatus.RELEASED
    printer.is_enabled = True
    db_session.commit()
    assert client.post(f"/api/agent/jobs/{job}/claim", headers=AGENT).json()["claimed"] is True


def test_released_duplex_job_not_claimed_after_duplex_lost(client, gateway, test_print_server, db_session):
    _, job = released(client, gateway, test_print_server, sides="two-sided-long-edge")
    db_session.get(Printer, "TEST-PRINTER-0").supports_duplex = False
    db_session.commit()
    assert client.post(f"/api/agent/jobs/{job}/claim", headers=AGENT).json()["claimed"] is False


def test_status_for_another_cups_job_is_rejected(client, gateway, test_print_server, db_session):
    _, job = released(client, gateway, test_print_server)
    client.post(f"/api/agent/jobs/{job}/claim", headers=AGENT)
    assert status(client, job, status="PRINTING", cupsJobId="42", eventId="p").is_success
    wrong = status(client, job, status="COMPLETED", cupsJobId="99", eventId="c")
    assert wrong.status_code == 409 and wrong.json()["error"] == "CUPS_JOB_MISMATCH"
    assert db_session.get(PrintJob, job).status == PrintJobStatus.PRINTING
    assert status(client, job, status="COMPLETED", cupsJobId="42", eventId="c2").json()["status"] == "COMPLETED"


def test_partial_print_counts_kept_revenue_and_printed_pages(client, gateway, test_print_server, db_session):
    from app.services.report_service import report_service
    order_id = paid(client, gateway, test_print_server, document=upload(client, 10))
    confirm_printer(client, order_id, QUEUE)
    job = client.post("/api/agent/release", headers=AGENT,
                      json={"otp": client.get(f"/api/orders/{order_id}/otp").json()["otp"]}).json()["jobId"]
    client.post(f"/api/agent/jobs/{job}/claim", headers=AGENT)
    status(client, job, status="PRINTING", cupsJobId="7", eventId="p")
    status(client, job, status="FAILED", cupsJobId="7", errorCode="PRINT_ERROR", pagesPrinted=3, eventId="f")
    assert float(db_session.get(Order, order_id).amount) == 20.0
    assert float(db_session.query(Refund).filter_by(order_id=order_id).one().amount) == 14.0
    row = next(r for r in report_service.generate_printer_level_reports(db_session) if r.printer_id == "TEST-PRINTER-0")
    assert row.total_pages == 3
    assert row.total_amount == 6.0

    from app.db.models.refund import RefundStatus
    from app.db.models.user import User
    from app.services.admin_service import AdminService
    customer = User(email="partial@example.invalid")
    db_session.add(customer)
    db_session.flush()
    db_session.get(Order, order_id).user_id = customer.id
    db_session.commit()
    dashboard = AdminService.get_dashboard_metrics(db_session)
    assert dashboard.total_pages_printed == 3
    assert dashboard.recent_activity[0].pages == 3
    users = AdminService.get_users(db_session, search=customer.email)
    assert users.pages_printed_total == 3 and users.spent_total == 6
    refund = db_session.query(Refund).filter_by(order_id=order_id).one()
    refund.status = RefundStatus.PROCESSING
    db_session.commit()
    assert AdminService.get_users(db_session, search=customer.email).spent_total == 20
    row = next(r for r in report_service.generate_printer_level_reports(db_session) if r.printer_id == "TEST-PRINTER-0")
    assert row.total_amount == 20


def test_mixed_paper_sizes_need_separate_orders(client, test_print_server, db_session):
    items = [{"documentId": upload(client), "settings": {"paperSize": "A4"}},
             {"documentId": upload(client), "settings": {"paperSize": "Legal"}}]
    response = client.post("/api/orders", json={"printServerId": test_print_server.id, "items": items})
    assert response.status_code == 400 and response.json()["error"] == "MIXED_PAPER_SIZE"
    same = [{"documentId": upload(client), "settings": {"paperSize": "Legal"}} for _ in range(2)]
    response = client.post("/api/orders", json={"printServerId": test_print_server.id, "items": same})
    assert response.status_code == 201
    assert db_session.get(Order, response.json()["id"]).print_settings["paperSize"] == "Legal"


def test_restoring_one_order_keeps_shared_document_held_for_the_other(client, gateway, test_print_server, db_session):
    document = upload(client, 2)
    first = paid(client, gateway, test_print_server, document=document)
    second = paid(client, gateway, test_print_server, document=document)
    original = db_session.get(Document, document)
    path = storage_service.resolve_storage_key(original.storage_key)
    data = path.read_bytes()
    path.unlink()
    copy = client.post("/api/documents/upload", files={"file": ("same.pdf", data, "application/pdf")}).json()["documentId"]
    assert client.post(f"/api/orders/{first}/restore-document", json={"documentId": copy}).status_code == 200
    db_session.refresh(original)
    assert original.retention_hold is True
    # A day later the second order can still be restored.
    original.created_at = original.created_at - timedelta(days=2)
    db_session.commit()
    again = client.post("/api/documents/upload", files={"file": ("same.pdf", data, "application/pdf")}).json()["documentId"]
    assert client.post(f"/api/orders/{second}/restore-document", json={"documentId": again}).status_code == 200


def test_malformed_order_items_are_validation_errors(client, test_print_server):
    for items in (["abc"], [None], [1, 2], [[]]):
        response = client.post("/api/orders", json={"printServerId": test_print_server.id, "items": items})
        assert response.status_code == 422, (items, response.status_code)


def test_repeated_completion_does_not_extend_document_retention(client, gateway, test_print_server, db_session):
    order_id, job = released(client, gateway, test_print_server)
    client.post(f"/api/agent/jobs/{job}/claim", headers=AGENT)
    status(client, job, status="COMPLETED", cupsJobId="5", eventId="c1")
    document = db_session.get(Document, db_session.get(Order, order_id).document_id)
    first_expiry = document.expires_at
    status(client, job, status="COMPLETED", cupsJobId="5", eventId="c2")
    db_session.refresh(document)
    assert document.expires_at == first_expiry
