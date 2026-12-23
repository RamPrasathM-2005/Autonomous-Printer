from contextlib import nullcontext
from datetime import datetime, timedelta, timezone

from app.config.settings import settings
from app.db.models.worker_heartbeat import WorkerHeartbeat
from app.services.worker_health import record_worker_pass, worker_status
from tests.conftest import sign_out


def test_worker_health_survives_session_restart_and_detects_stall(db_session):
    now = datetime.now(timezone.utc)
    assert worker_status(db_session, now)["status"] == "unhealthy"
    record_worker_pass(db_session, [], now)
    db_session.expunge_all()
    assert worker_status(db_session, now)["status"] == "healthy"
    stale = now + timedelta(seconds=settings.WORKER_HEALTH_TIMEOUT_SECONDS + 1)
    assert worker_status(db_session, stale)["status"] == "unhealthy"
    record_worker_pass(db_session, ["refunds"], stale)
    health = worker_status(db_session, stale)
    assert health["status"] == "unhealthy"
    assert health["failed_stages"] == ["refunds"]
    assert health["last_success_age_seconds"] == settings.WORKER_HEALTH_TIMEOUT_SECONDS + 1


def test_production_readiness_requires_worker_but_liveness_does_not(client, db_session, monkeypatch):
    sign_out(client)
    monkeypatch.setattr(settings, "ENVIRONMENT", "production")
    response = client.get("/health")
    assert response.status_code == 503
    assert response.json()["worker"]["status"] == "unhealthy"
    assert "pending_payments" not in response.json()["worker"]
    assert client.get("/health/live").status_code == 200
    record_worker_pass(db_session, [])
    assert client.get("/health").status_code == 200
    assert client.get("/api/admin/worker-status").status_code == 401


def test_worker_backlog_uses_creation_age_not_latest_retry(db_session, test_print_server):
    from app.db.models.order import Order, OrderStatus
    from app.db.models.payment import Payment, PaymentStatus
    from app.db.models.refund import Refund, RefundStatus
    now = datetime.now(timezone.utc)
    order = Order(id="health-order", document_id="health-document", print_server_id=test_print_server.id,
                  print_settings={}, total_pages=1, copies=1, amount=2, status=OrderStatus.CANCELLED)
    db_session.add(order)
    db_session.flush()
    payment = Payment(id="health-payment", order_id=order.id, razorpay_order_id="order_health",
                      amount=2, status=PaymentStatus.PENDING,
                      created_at=now - timedelta(hours=2), updated_at=now)
    db_session.add(payment)
    db_session.flush()
    db_session.add(Refund(id="health-refund", order_id=order.id, payment_id=payment.id, amount=2,
                         status=RefundStatus.FAILED, refund_requested_at=now - timedelta(hours=1)))
    db_session.commit()
    report = worker_status(db_session, now)
    assert report["pending_payments"] == {"count": 1, "oldest_age_seconds": 7200}
    assert report["unresolved_refunds"] == {"count": 1, "oldest_age_seconds": 3600}
    assert "order_health" not in str(report)


def test_failed_worker_stage_does_not_record_success(db_session, monkeypatch):
    import app.worker as worker
    from app.services.payment_service import payment_service
    from app.services.refund_service import refund_service
    from app.services import notification_service, storage_budget
    monkeypatch.setattr(worker, "SessionLocal", lambda: nullcontext(db_session))
    monkeypatch.setattr(payment_service, "reconcile_pending", lambda db: False)
    monkeypatch.setattr(refund_service, "reconcile_pending", lambda db: True)
    monkeypatch.setattr(notification_service, "deliver_notifications", lambda db: True)
    monkeypatch.setattr(worker.cleanup_service, "run_storage_cleanup", lambda db: None)
    monkeypatch.setattr(storage_budget, "cleanup_abandoned", lambda db: None)
    assert worker.run_once() is False
    heartbeat = db_session.get(WorkerHeartbeat, "reconciliation")
    assert heartbeat.last_success_at is None
    assert heartbeat.failed_stages == "payments"
    monkeypatch.setattr(payment_service, "reconcile_pending", lambda db: True)
    assert worker.run_once() is True
    assert worker_status(db_session)["status"] == "healthy"


def test_schema_upgrade_creates_worker_progress_table_without_touching_users(tmp_path):
    from sqlalchemy import create_engine, inspect, text
    from app.db.migrate import sync_schema
    from app.config.database import Base
    engine = create_engine(f"sqlite:///{tmp_path / 'upgrade.db'}")
    Base.metadata.create_all(engine)
    WorkerHeartbeat.__table__.drop(engine)
    with engine.begin() as connection:
        connection.execute(text("INSERT INTO users (email, full_name, role, is_active, auth_version, created_at, updated_at) VALUES ('preserved@nec.edu.in', 'Preserved', 'ADMIN', 0, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)"))
    sync_schema(engine)
    assert "worker_heartbeats" in inspect(engine).get_table_names()
    with engine.connect() as connection:
        assert connection.execute(text("SELECT is_active FROM users WHERE email='preserved@nec.edu.in'")).scalar() == 0
    engine.dispose()
