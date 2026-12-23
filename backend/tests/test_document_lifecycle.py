from datetime import datetime, timedelta, timezone

import pytest
from pypdf import PdfReader, PdfWriter

from app.api.customer_access import check_owner
from app.config.security import guest_owner
from app.db.models.document import Document, DocumentStatus
from app.db.models.order import Order
from app.db.models.user import User, UserRole
from app.schemas.order import OrderCreateRequest
from app.services.admin_service import AdminService
from app.services.cleanup_service import cleanup_service
from app.services.order_service import OrderService
from app.services.security_migration import migrate_guest_owners
from app.services.storage_service import storage_service
from app.utils.document_inspector import merge
from app.utils.errors import AppException
from tests.conftest import sign_out
from tests.test_review_fixes_2026_12_06 import upload


def test_guest_upgrade_and_account_deletion(client, db_session, test_user, test_print_server):
    token = client.headers["X-Customer-Session"]
    sign_out(client)
    doc = db_session.get(Document, upload(client))
    # Guest orders made before sign-in was required are still in the database.
    order = OrderService.create_order(db_session, OrderCreateRequest(
        documentId=doc.id, printServerId=test_print_server.id), session_token=token)
    assert doc.session_token == order.print_settings["session_token"] == guest_owner(token)
    doc.session_token = token
    order.print_settings = {"session_token": token}
    db_session.commit()
    migrate_guest_owners(db_session)
    migrate_guest_owners(db_session)
    for record in (doc, order):
        check_owner(record, token, None)
        record.user_id = test_user.id
    admin = User(email="owner@example.invalid", role=UserRole.ADMIN)
    db_session.add(admin)
    db_session.commit()
    AdminService.delete_user(test_user.id, admin, db_session)
    for record in (doc, order):
        record.user_id = None  # Mirror production ON DELETE SET NULL in the SQLite fixture.
        with pytest.raises(AppException) as denied:
            check_owner(record, token, None)
        assert denied.value.status_code == 404


def test_cleanup_rechecks_hold_and_retries_failed_unlink(client, db_session, monkeypatch):
    doc = db_session.get(Document, upload(client))
    doc.created_at = datetime.now(timezone.utc) - timedelta(days=2)
    db_session.commit()
    path = storage_service.resolve_storage_key(doc.storage_key)
    original = cleanup_service._remove

    def payment_wins(db, document_id):
        db.query(Document).filter_by(id=document_id).update(
            {Document.retention_hold: True}, synchronize_session=False)
        assert not original(db, document_id)
        db.commit()
        return False

    with monkeypatch.context() as patch:
        patch.setattr(type(cleanup_service), "_remove", staticmethod(payment_wins))
        cleanup_service.run_storage_cleanup(db_session)
    assert path.exists()
    doc.retention_hold = False
    db_session.commit()

    def unavailable(key):
        raise PermissionError("busy")

    with monkeypatch.context() as patch:
        patch.setattr(storage_service, "delete_file", unavailable)
        assert cleanup_service.run_storage_cleanup(db_session)["failed_deletions"] == 1
    assert doc.status == DocumentStatus.EXPIRED and doc.deleted_at is None
    cleanup_service.run_storage_cleanup(db_session)
    assert doc.deleted_at and not path.exists()


def test_rotated_pages_keep_requested_visual_orientation(tmp_path):
    source = tmp_path / "source.pdf"
    output = tmp_path / "out.pdf"
    writer = PdfWriter()
    writer.add_blank_page(400, 600).rotate(90)
    writer.write(source)
    merge([dict(path=source, pages=[1], copies=1, sides="one-sided", orientation=orientation,
                is_image=False) for orientation in ("portrait", "landscape")], output)
    assert [page.rotation % 180 for page in PdfReader(output).pages] == [0, 90]
