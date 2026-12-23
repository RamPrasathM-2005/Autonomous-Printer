from tests.conftest import confirm_printer
from datetime import datetime, timedelta, timezone
import pytest
from app.db.models.order import Order, OrderStatus
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.db.models.document import Document, DocumentStatus
from app.db.models.payment import Payment, PaymentStatus
from app.services.cleanup_service import cleanup_service
from tests.test_non_expiring_order_codes import paid_order
from tests.test_audit_and_retry import admin_user, admin_token


def complete(db, order_id):
    order = db.get(Order, order_id)
    job = db.query(PrintJob).filter_by(order_id=order_id).one()
    order.status = OrderStatus.COMPLETED
    job.status = PrintJobStatus.COMPLETED
    job.cups_job_id = "printer-32"
    doc = db.get(Document, order.document_id)
    doc.status = DocumentStatus.CLEANUP_PENDING
    doc.retention_hold = False
    db.commit()
    return job, doc


def test_completed_order_has_no_customer_reprint_endpoint(client, test_print_server, gateway, db_session):
    order_id = paid_order(client, test_print_server, gateway)
    complete(db_session, order_id)
    assert client.post(f"/api/orders/{order_id}/reprint", json={"confirm_not_received": True}).status_code in (404, 405)


def test_unpaid_upload_expires_after_24_hours(client, db_session):
    from tests.conftest import create_sample_pdf
    doc_id = client.post("/api/documents/upload", files={"file": ("a.pdf", create_sample_pdf(1), "application/pdf")}).json()["documentId"]
    doc = db_session.get(Document, doc_id)
    doc.created_at = datetime.now(timezone.utc) - timedelta(hours=25)
    db_session.commit()
    assert cleanup_service.run_storage_cleanup(db_session)["deleted_documents"] >= 1
    db_session.refresh(doc)
    assert doc.status == DocumentStatus.EXPIRED


def test_paid_document_is_kept_until_printed_and_code_refreshes(client, test_print_server, gateway, db_session, monkeypatch):
    from unittest.mock import Mock
    from app.db.models.otp import OTP
    from app.services.storage_service import storage_service
    agent = {"Authorization": "Bearer test-agent-device-token-secret"}
    order_id = paid_order(client, test_print_server, gateway)
    order = db_session.get(Order, order_id)
    doc = db_session.get(Document, order.document_id)
    assert doc.retention_hold is True
    confirm_printer(client, order_id, "HP_LaserJet_400_M401dn_F36EC0")
    old_code = client.get(f"/api/orders/{order_id}/otp").json()["otp"]

    # Three days later: the file survives cleanup and the payment is untouched.
    doc.created_at = datetime.now(timezone.utc) - timedelta(days=3)
    otp = db_session.query(OTP).filter_by(order_id=order_id, active=True).one()
    otp.expires_at = datetime.now(timezone.utc) - timedelta(minutes=1)
    db_session.commit()
    cleanup_service.run_storage_cleanup(db_session)
    db_session.refresh(doc)
    assert doc.status == DocumentStatus.ACTIVE
    assert storage_service.resolve_storage_key(doc.storage_key).is_file()

    # The elapsed code is refused at the station; opening the order issues a new one.
    stale = client.post("/api/agent/release", headers=agent, json={"otp": old_code})
    assert stale.status_code == 400 and stale.json()["error"] == "OTP_EXPIRED"
    refreshed = client.get(f"/api/orders/{order_id}/otp").json()
    new_code = refreshed["otp"]
    assert new_code and new_code != old_code
    assert db_session.query(Payment).filter_by(order_id=order_id).count() == 1

    monkeypatch.setattr("requests.post", Mock(return_value=Mock(status_code=200)))
    released = client.post("/api/agent/release", headers=agent, json={"otp": new_code})
    assert released.status_code == 200, released.text
    job_id = released.json()["jobId"]
    assert client.post(f"/api/agent/jobs/{job_id}/claim", headers=agent).json()["claimed"] is True
    done = client.post(f"/api/agent/jobs/{job_id}/status", headers=agent, json={"status": "COMPLETED"})
    assert done.status_code == 200, done.text

    # After printing, the hold ends and the file is removed after the post-print window.
    db_session.refresh(doc)
    assert doc.retention_hold is False
    assert doc.status == DocumentStatus.CLEANUP_PENDING
    cleanup_service.run_storage_cleanup(db_session)
    db_session.refresh(doc)
    assert doc.status == DocumentStatus.CLEANUP_PENDING
    doc.expires_at = datetime.now(timezone.utc) - timedelta(seconds=1)
    db_session.commit()
    cleanup_service.run_storage_cleanup(db_session)
    db_session.refresh(doc)
    assert doc.status == DocumentStatus.EXPIRED
    assert not storage_service.resolve_storage_key(doc.storage_key).exists()


def test_paid_order_with_missing_file_keeps_code_and_recovers(client, test_print_server, gateway, db_session, monkeypatch):
    from unittest.mock import Mock
    from app.db.models.audit_log import AuditLog
    from app.services.storage_service import storage_service
    from tests.conftest import create_sample_pdf
    agent = {"Authorization": "Bearer test-agent-device-token-secret"}
    order_id = paid_order(client, test_print_server, gateway)
    confirm_printer(client, order_id, "HP_LaserJet_400_M401dn_F36EC0")
    code = client.get(f"/api/orders/{order_id}/otp").json()["otp"]
    order = db_session.get(Order, order_id)
    path = storage_service.resolve_storage_key(db_session.get(Document, order.document_id).storage_key)
    original_bytes = path.read_bytes()
    path.unlink()

    # The station refuses without consuming the code or the payment.
    monkeypatch.setattr("requests.post", Mock(return_value=Mock(status_code=200)))
    refused = client.post("/api/agent/release", headers=agent, json={"otp": code})
    assert refused.status_code == 409 and refused.json()["error"] == "DOCUMENT_MISSING"
    db_session.refresh(order)
    assert order.status == OrderStatus.WAITING_FOR_OTP
    assert db_session.query(AuditLog).filter_by(action="PAID_DOCUMENT_UNAVAILABLE", entity_id=order_id).count() == 1

    # The customer sees the problem instead of a code.
    assert client.get(f"/api/orders/{order_id}").json()["errorCode"] == "DOCUMENT_MISSING"
    recovery = client.get(f"/api/orders/active?order_id={order_id}").json()
    assert recovery["stage"] == "WAITING_FOR_OTP" and recovery["otp"] is None
    assert recovery["order"]["errorCode"] == "DOCUMENT_MISSING"
    assert client.get(f"/api/orders/{order_id}/otp").json()["error"] == "DOCUMENT_MISSING"

    # Re-uploading the same file restores the order; the same code then prints.
    same = client.post("/api/documents/upload", files={"file": ("same.pdf", original_bytes, "application/pdf")}).json()["documentId"]
    assert client.post(f"/api/orders/{order_id}/restore-document", json={"documentId": same}).status_code == 200
    assert db_session.get(Document, same).retention_hold is True
    assert client.get(f"/api/orders/{order_id}").json()["errorCode"] is None
    assert client.post("/api/agent/release", headers=agent, json={"otp": code}).status_code == 200


def test_paid_order_with_missing_file_can_be_cancelled_for_refund(client, test_print_server, gateway, db_session):
    from app.services.storage_service import storage_service
    order_id = paid_order(client, test_print_server, gateway)
    order = db_session.get(Order, order_id)
    storage_service.resolve_storage_key(db_session.get(Document, order.document_id).storage_key).unlink()
    result = client.post(f"/api/orders/{order_id}/cancel")
    assert result.status_code == 200, result.text
    assert result.json()["refundRequired"] is True


def test_restore_requires_identical_owned_file_and_preserves_paid_settings(client, test_print_server, gateway, db_session):
    from tests.conftest import create_sample_pdf
    from app.services.storage_service import storage_service
    order_id = paid_order(client, test_print_server, gateway)
    order = db_session.get(Order, order_id)
    original = db_session.get(Document, order.document_id)
    original_path = storage_service.resolve_storage_key(original.storage_key)
    original_bytes = original_path.read_bytes()
    original_path.unlink()
    different = client.post("/api/documents/upload", files={"file": ("wrong.pdf", create_sample_pdf(2), "application/pdf")}).json()["documentId"]
    assert client.post(f"/api/orders/{order_id}/restore-document", json={"documentId": different}).status_code == 409
    same = client.post("/api/documents/upload", files={"file": ("same.pdf", original_bytes, "application/pdf")}).json()["documentId"]
    before = dict(order.print_settings)
    result = client.post(f"/api/orders/{order_id}/restore-document", json={"documentId": same})
    assert result.status_code == 200, result.text
    db_session.refresh(order)
    assert order.document_id == same
    assert order.print_settings == before
    assert db_session.get(Document, same).expires_at is not None


def test_admin_cancels_queued_job_and_blocks_claimed_job(client, test_print_server, gateway, db_session, admin_token):
    order_id = paid_order(client, test_print_server, gateway)
    job = db_session.query(PrintJob).filter_by(order_id=order_id).one()
    path = f"/api/admin/jobs/{job.id}/cancel"
    assert client.post(path).status_code == 403
    assert client.post(path, headers={"Authorization": ""}).status_code == 401
    response = client.post(path, headers={"Authorization": f"Bearer {admin_token}"})
    assert response.status_code == 200, response.text
    db_session.refresh(job)
    assert job.status == PrintJobStatus.CANCELLED
    assert client.post(f"/api/agent/jobs/{job.id}/claim", headers={"Authorization": "Bearer test-agent-device-token-secret"}).json()["claimed"] is False
    other = paid_order(client, test_print_server, gateway)
    job2 = db_session.query(PrintJob).filter_by(order_id=other).one()
    job2.status = PrintJobStatus.PRINTING
    db_session.commit()
    assert client.post(f"/api/admin/jobs/{job2.id}/cancel", headers={"Authorization": f"Bearer {admin_token}"}).status_code == 409
