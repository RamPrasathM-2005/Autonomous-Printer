from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from app.config.database import Base
from app.config.settings import settings
from app.services.storage_budget import reserve, release, ensure_budget, owner_key, cleanup_abandoned
from app.db.models.security_state import StorageBudget, StorageReservation
from app.utils.errors import AppException


def test_concurrent_reservations_cannot_overbook(tmp_path, monkeypatch):
    engine = create_engine('sqlite:///' + str(tmp_path / 'quota.db'), connect_args={'timeout': 15})
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine)
    monkeypatch.setattr(settings, 'STORAGE_ACCOUNT_MB', 1)
    with sessions() as db:
        ensure_budget(db, 'global')
        ensure_budget(db, owner_key(1, ''))
        db.commit()
    def attempt(_):
        with sessions() as db:
            try:
                return reserve(db, 768 * 1024, 1, '').id
            except AppException as exc:
                assert exc.error_code == 'STORAGE_QUOTA'
                return None
    with ThreadPoolExecutor(max_workers=2) as pool:
        outcomes = list(pool.map(attempt, range(2)))
    assert sum(value is not None for value in outcomes) == 1
    with sessions() as db:
        assert db.get(StorageBudget, 'global').bytes_used == 768 * 1024
        row = db.query(StorageReservation).one()
        release(db, row)
        release(db, row)
        db.commit()
        assert db.get(StorageBudget, 'global').bytes_used == 0
    engine.dispose()


def test_abandoned_reservation_releases_files_and_capacity(db_session):
    from app.services.storage_service import storage_service
    row = reserve(db_session, 1024, None, 'test-guest')
    path = storage_service.resolve_storage_key(row.temp_key)
    path.write_bytes(b'incomplete')
    row.expires_at = datetime.now(timezone.utc) - timedelta(minutes=1)
    db_session.commit()
    cleanup_abandoned(db_session)
    assert not path.exists()
    assert db_session.get(StorageBudget, 'global').bytes_used == 0
    cleanup_abandoned(db_session)
    assert db_session.get(StorageBudget, 'global').documents == 0


def test_failed_document_inspection_releases_reservation(client, db_session):
    response = client.post('/api/documents/upload', files={'file': ('bad.pdf', b'%PDF-corrupt', 'application/pdf')})
    assert response.status_code == 400
    assert db_session.get(StorageBudget, 'global').bytes_used == 0
    assert db_session.query(StorageReservation).filter_by(state='pending').count() == 0
