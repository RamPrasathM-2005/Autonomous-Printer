"""Idempotent upgrade preserving existing guest ownership and paid release codes."""
from copy import deepcopy
from datetime import datetime, timedelta, timezone
from app.db.models.security_state import GuestSession, PrinterReleaseCode, SecurityMigration
from app.db.models.document import Document
from app.db.models.order import Order
from app.db.models.otp import OTP
from app.config.security import hash_token
from app.utils.crypto import encrypt_value, decrypt_value, hash_release_code


def migrate_security_state(db):
    version = '20261128_scoped_keys_v2'
    if db.get(SecurityMigration, version):
        return
    for index in Document.__table__.indexes:
        index.create(bind=db.get_bind(), checkfirst=True)
    expires = datetime.now(timezone.utc) + timedelta(days=30)

    def preserve_session(token):
        if token and token.startswith('sess_'):
            key = hash_token(token)
            if not db.get(GuestSession, key):
                db.add(GuestSession(token_hash=key, expires_at=expires))
                db.flush()

    def batches(model):
        last = None
        while True:
            query = db.query(model).order_by(model.id)
            if last is not None:
                query = query.filter(model.id > last)
            rows = query.limit(200).all()
            if not rows:
                break
            last = rows[-1].id
            yield from rows

    for document in batches(Document):
        preserve_session(document.session_token)
    for order in batches(Order):
        config = deepcopy(order.print_settings or {})
        preserve_session(config.get('session_token'))
        otp = db.query(OTP).filter(OTP.order_id == order.id).first()
        from app.services.document_retention import expired
        # Historical, consumed codes cannot release a job and no longer need display
        # recovery after document retention. Preserve their ciphertext as recorded.
        needs_recovery = bool(otp and otp.active) or not expired(db.get(Document, order.document_id))
        if otp and otp.encrypted_value and needs_recovery:
            otp.otp_hash = hash_release_code(decrypt_value(otp.encrypted_value), order.print_server_id)
            otp.encrypted_value = encrypt_value(decrypt_value(otp.encrypted_value))
        db.query(PrinterReleaseCode).filter(PrinterReleaseCode.order_id == order.id).delete()
        for queue, item in config.get('printer_otps', {}).items():
            if not isinstance(item, dict):
                continue
            plaintext = item.pop('otp', None)
            if plaintext:
                item['encrypted_value'] = encrypt_value(str(plaintext))
            elif item.get('encrypted_value') and needs_recovery:
                plaintext = decrypt_value(item['encrypted_value'])
            if plaintext:
                item['encrypted_value'] = encrypt_value(str(plaintext))
                item['otp_hash'] = hash_release_code(str(plaintext), order.print_server_id)
                existing = db.get(PrinterReleaseCode, item['otp_hash'])
                if otp and otp.active and existing and existing.order_id != order.id:
                    raise RuntimeError('Release-code collision requires operator reconciliation before upgrade.')
                if otp and otp.active and not existing:
                    db.add(PrinterReleaseCode(code_hash=item['otp_hash'], order_id=order.id,
                                              cups_name=queue, expires_at=otp.expires_at))
                    db.flush()
        order.print_settings = config
    db.add(SecurityMigration(name=version))
    db.commit()
