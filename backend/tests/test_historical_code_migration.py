from datetime import datetime, timedelta, timezone
import pytest
from cryptography.fernet import Fernet, InvalidToken
from app.db.models.order import Order, OrderStatus
from app.db.models.document import Document
from app.db.models.otp import OTP
from app.db.models.security_state import SecurityMigration
from app.services.security_migration import migrate_security_state
from tests.test_department_print_flow import checkout


@pytest.mark.parametrize('active', [False, True])
def test_old_unreadable_code_only_skipped_when_no_longer_recoverable(
        client, test_print_server, gateway, db_session, active):
    order_id, _ = checkout(client, test_print_server, gateway)
    order = db_session.get(Order, order_id)
    document = db_session.get(Document, order.document_id)
    document.created_at = datetime.now(timezone.utc) - timedelta(days=3)
    otp = db_session.query(OTP).filter_by(order_id=order_id).one()
    ciphertext = Fernet(Fernet.generate_key()).encrypt(b'123456').decode()
    otp.encrypted_value = ciphertext
    otp.active = active
    if not active:
        order.status = OrderStatus.COMPLETED
        # Completion releases the paid-order retention hold.
        document.retention_hold = False
    db_session.commit()
    if active:
        with pytest.raises(InvalidToken):
            migrate_security_state(db_session)
        db_session.rollback()
        assert db_session.get(SecurityMigration, '20261128_scoped_keys_v2') is None
    else:
        migrate_security_state(db_session)
        migrate_security_state(db_session)
        assert otp.encrypted_value == ciphertext
        assert order.status == OrderStatus.COMPLETED
        assert not otp.active
