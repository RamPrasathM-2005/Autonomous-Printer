"""Durable capacity reservations; every increment is a conditional SQL update."""
import shutil
import uuid
from datetime import datetime, timedelta, timezone
from sqlalchemy import update
from sqlalchemy.exc import IntegrityError
from app.config.settings import settings
from app.config.security import hash_token
from app.db.models.security_state import StorageBudget, StorageReservation, SecurityMigration
from app.db.models.document import Document
from app.services.storage_service import storage_service
from app.utils.errors import AppException

MB = 1024 * 1024


def owner_key(user_id, session):
    return hash_token(f'user:{user_id}' if user_id is not None else f'guest:{session}')


def ensure_budget(db, key):
    if db.get(StorageBudget, key) is None:
        try:
            with db.begin_nested():
                db.add(StorageBudget(key=key, bytes_used=0, documents=0))
                db.flush()
        except IntegrityError:
            pass


def reserve(db, amount, user_id, session, maximum=None):
    if amount == 0:
        raise AppException(400, 'INVALID_FILE', 'Uploaded file is empty.')
    if not isinstance(amount, int) or not 0 < amount <= (maximum or settings.MAX_UPLOAD_MB * MB):
        raise AppException(413, 'FILE_TOO_LARGE', 'File exceeds the upload limit.')
    key = owner_key(user_id, session)
    for target in ('global', key):
        ensure_budget(db, target)
    # Rows always lock in the same order to avoid global/owner lock inversion.
    global_limit = settings.STORAGE_GLOBAL_MB * MB
    limits = [('global', global_limit, 1000000),
              (key, (settings.STORAGE_ACCOUNT_MB if user_id is not None else settings.STORAGE_GUEST_MB) * MB,
               settings.STORAGE_OWNER_DOCUMENTS)]
    try:
        for target, byte_limit, count_limit in limits:
            changed = db.execute(update(StorageBudget).where(
                StorageBudget.key == target, StorageBudget.bytes_used <= byte_limit - amount,
                StorageBudget.documents < count_limit
            ).values(bytes_used=StorageBudget.bytes_used + amount,
                     documents=StorageBudget.documents + 1)).rowcount
            if changed != 1:
                from app.utils.security_events import emit
                emit("storage_quota", bytes=amount, limit=byte_limit)
                raise AppException(429, 'STORAGE_QUOTA', 'Storage limit reached. Remove unused documents or try later.')
        # The global row serializes this check and accounts for pending writes.
        from sqlalchemy import func
        pending = db.query(func.coalesce(func.sum(StorageReservation.amount), 0)).filter(
            StorageReservation.state == 'pending').scalar()
        if shutil.disk_usage(storage_service.storage_root).free < pending + amount + settings.STORAGE_RESERVE_MB * MB:
            from app.utils.security_events import emit
            emit('storage_pressure', bytes=amount)
            raise AppException(503, 'STORAGE_FULL', 'Document storage is temporarily unavailable.')
        identifier = uuid.uuid4().hex
        reservation = StorageReservation(id=identifier, owner_key=key, amount=amount,
            document_id='doc_' + identifier[:12], temp_key=f'temp/upload_{identifier}.tmp',
            state='pending', expires_at=datetime.now(timezone.utc) + timedelta(minutes=10))
        db.add(reservation)
        db.commit()
        return reservation
    except BaseException:
        db.rollback()
        raise


def release(db, reservation):
    changed = db.execute(update(StorageReservation).where(
        StorageReservation.id == reservation.id, StorageReservation.state != 'released'
    ).values(state='released')).rowcount
    if changed:
        for key in ('global', reservation.owner_key):
            db.execute(update(StorageBudget).where(StorageBudget.key == key).values(
                bytes_used=StorageBudget.bytes_used - reservation.amount,
                documents=StorageBudget.documents - 1))


def release_document(db, document_id):
    reservation = db.query(StorageReservation).filter_by(document_id=document_id).first()
    if reservation:
        release(db, reservation)


def cleanup_abandoned(db):
    now = datetime.now(timezone.utc)
    rows = db.query(StorageReservation).filter(StorageReservation.state == 'pending',
        StorageReservation.expires_at < now).limit(200).with_for_update().all()
    for row in rows:
        if db.get(Document, row.document_id):
            row.state = 'stored'
            continue
        for key in (row.temp_key, row.storage_key):
            if key:
                storage_service.delete_file(key)
        release(db, row)
    db.commit()
    db.query(StorageReservation).filter(StorageReservation.state == 'released',
        StorageReservation.expires_at < now - timedelta(days=1)).delete(synchronize_session=False)
    db.commit()


def migrate_storage_budget(db):
    version = '20261127_storage_budget_v1'
    if db.get(SecurityMigration, version):
        return
    ensure_budget(db, 'global')
    last = None
    while True:
        query = db.query(Document).filter(Document.deleted_at.is_(None)).order_by(Document.id)
        if last is not None:
            query = query.filter(Document.id > last)
        rows = query.limit(200).all()
        if not rows:
            break
        last = rows[-1].id
        for doc in rows:
            if db.query(StorageReservation).filter_by(document_id=doc.id).first():
                continue
            key = owner_key(doc.user_id, doc.session_token)
            ensure_budget(db, key)
            for target in ('global', key):
                db.execute(update(StorageBudget).where(StorageBudget.key == target).values(
                    bytes_used=StorageBudget.bytes_used + doc.file_size,
                    documents=StorageBudget.documents + 1))
            db.add(StorageReservation(id=uuid.uuid4().hex, owner_key=key, amount=doc.file_size,
                document_id=doc.id, storage_key=doc.storage_key, state='stored', expires_at=doc.created_at))
    db.add(SecurityMigration(name=version))
    db.commit()


def settle(db, reservation, actual):
    if actual < 0 or actual > reservation.amount:
        raise AppException(413, 'STORAGE_QUOTA', 'Document output exceeds reserved capacity.')
    difference = reservation.amount - actual
    for key in ('global', reservation.owner_key):
        db.execute(update(StorageBudget).where(StorageBudget.key == key).values(
            bytes_used=StorageBudget.bytes_used - difference))
    reservation.amount = actual
    reservation.state = 'stored'
