from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
from sqlalchemy import create_engine, select
from sqlalchemy.orm import sessionmaker
from app.config.database import Base
from app.db.models.otp import OTP
from app.db.models.print_job import PrintJob
from app.services.otp_service import OTPService
from app.utils.errors import AppException
from tests.test_department_print_flow import checkout


def test_simultaneous_release_consumes_once(client, test_print_server, gateway, db_session, tmp_path):
    order_id, _ = checkout(client, test_print_server, gateway)
    code = client.get(f'/api/orders/{order_id}/otp').json()['otp']
    engine = create_engine('sqlite:///' + str(tmp_path / 'race.db'), connect_args={'timeout': 20})
    Base.metadata.create_all(engine)
    with engine.begin() as connection:
        for table in Base.metadata.sorted_tables:
            rows = db_session.execute(select(table)).mappings().all()
            if rows:
                connection.execute(table.insert(), [dict(row) for row in rows])
    sessions = sessionmaker(bind=engine)
    barrier = Barrier(2)
    station_id = test_print_server.id

    def release():
        with sessions() as db:
            barrier.wait(timeout=10)
            try:
                job = OTPService.verify_and_release_job(db, station_id, code, 'concurrent-test')
                return ('released', job.id)
            except AppException as error:
                db.rollback()
                return ('rejected', error.status_code)

    try:
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: release(), range(2)))
        assert sum(result[0] == 'released' for result in results) == 1
        with sessions() as db:
            assert db.query(PrintJob).filter_by(order_id=order_id).count() == 1
            assert not db.query(OTP).filter_by(order_id=order_id).one().active
    finally:
        engine.dispose()
