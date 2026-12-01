"""Operational status without customer, gateway or credential payloads."""
from datetime import datetime, timezone

from sqlalchemy import func

from app.config.settings import settings
from app.db.models.worker_heartbeat import WorkerHeartbeat
from app.db.models.payment import Payment, PaymentStatus
from app.db.models.refund import Refund, RefundStatus
from app.db.models.email_notification import EmailNotification


def _utc(value):
    if value is None:
        return None
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)


def record_worker_pass(db, failed_stages, now=None):
    now = now or datetime.now(timezone.utc)
    heartbeat = db.get(WorkerHeartbeat, "reconciliation")
    if heartbeat is None:
        heartbeat = WorkerHeartbeat(name="reconciliation")
        db.add(heartbeat)
    heartbeat.last_finished_at = now
    heartbeat.failed_stages = ",".join(failed_stages)
    if not failed_stages:
        heartbeat.last_success_at = now
    db.commit()


def worker_status(db, now=None, include_backlog=True):
    now = _utc(now or datetime.now(timezone.utc))
    heartbeat = db.get(WorkerHeartbeat, "reconciliation")
    success = _utc(heartbeat.last_success_at) if heartbeat else None
    age = max(0, int((now - success).total_seconds())) if success else None
    healthy = bool(heartbeat and not heartbeat.failed_stages and age is not None
                   and age <= settings.WORKER_HEALTH_TIMEOUT_SECONDS)

    def backlog(model, date_column, *filters):
        count, oldest = db.query(func.count(), func.min(date_column)).select_from(model).filter(*filters).one()
        return {"count": count, "oldest_age_seconds":
                max(0, int((now - _utc(oldest)).total_seconds())) if oldest else None}

    result = {
        "status": "healthy" if healthy else "unhealthy",
        "last_success_at": success.isoformat() if success else None,
        "last_success_age_seconds": age,
        "failed_stages": heartbeat.failed_stages.split(",") if heartbeat and heartbeat.failed_stages else [],
    }
    if include_backlog:
        result.update({
        "pending_payments": backlog(Payment, Payment.created_at, Payment.status == PaymentStatus.PENDING),
        "unresolved_refunds": backlog(Refund, Refund.refund_requested_at,
                                     Refund.status.in_([RefundStatus.PENDING, RefundStatus.PROCESSING, RefundStatus.FAILED])),
        "pending_notifications": backlog(EmailNotification, EmailNotification.created_at),
        })
    return result


def main():
    """Read-only local probe for Docker and the operator's monitoring system."""
    import json
    import sys
    import app.db.base  # noqa: F401
    from app.config.database import SessionLocal
    try:
        with SessionLocal() as db:
            result = worker_status(db)
    except Exception:
        result = {"status": "unhealthy", "database": "unavailable"}
    print(json.dumps(result))
    sys.exit(0 if result["status"] == "healthy" else 1)


if __name__ == "__main__":
    main()
