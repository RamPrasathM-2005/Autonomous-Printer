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
    db.commit()
    return job, doc


def test_completed_order_has_no_customer_reprint_endpoint(client, test_print_server, gateway, db_session):
    order_id = paid_order(client, test_print_server, gateway)
    complete(db_session, order_id)
    assert client.post(f"/api/orders/{order_id}/reprint", json={"confirm_not_received": True}).status_code in (404, 405)


def test_24_hour_retention_removes_active_files_without_erasing_payment(client, test_print_server, gateway, db_session):
    order_id = paid_order(client, test_print_server, gateway)
    order = db_session.get(Order, order_id)
    doc = db_session.get(Document, order.document_id)
    confirm_printer(client, order_id, "HP_LaserJet_400_M401dn_F36EC0")
    code = client.get(f"/api/orders/{order_id}/otp").json()["otp"]
    doc.created_at = datetime.now(timezone.utc) - timedelta(hours=25)
    db_session.commit()
    result = cleanup_service.run_storage_cleanup(db_session)
    assert result["deleted_documents"] >= 1
    db_session.refresh(doc)
    assert doc.status == DocumentStatus.EXPIRED
    assert db_session.query(Payment).filter_by(order_id=order_id).one().status == PaymentStatus.CAPTURED
    assert client.get(f"/api/orders/{order_id}/otp").status_code == 410
    released = client.post("/api/agent/release", headers={"Authorization": "Bearer test-agent-device-token-secret"}, json={"otp": code})
    assert released.status_code == 410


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
    assert client.post(path).status_code == 401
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
