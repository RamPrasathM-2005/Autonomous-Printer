"""Background reconciliation worker for Achuppori Platform."""
import logging
import time

from app.config.settings import settings
from app.config.database import SessionLocal
import app.db.base  # noqa: F401 - ensure all models are registered with SQLAlchemy Base
from app.services.cleanup_service import cleanup_service

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s"
)
log = logging.getLogger("reconciliation")

def run_once():
    """Execute a single pass of reconciliation and maintenance."""
    with SessionLocal() as db:
        failed_stages = []
        try:
            from datetime import datetime, timezone
            from app.db.models.security_state import SecurityCounter, EmailChallenge, PrinterReleaseCode
            now = datetime.now(timezone.utc)
            for model in (SecurityCounter, EmailChallenge, PrinterReleaseCode):
                db.query(model).filter(model.expires_at < now).delete(synchronize_session=False)
            db.commit()
        except Exception:
            db.rollback()
            failed_stages.append("security_cleanup")
            log.warning('Security state cleanup failed')
        try:
            from app.services.payment_service import payment_service
            if payment_service.reconcile_pending(db) is False:
                failed_stages.append("payments")
        except Exception:
            db.rollback()
            failed_stages.append("payments")
            log.warning("Payment reconciliation pass failed")
        try:
            from app.services.notification_service import deliver_notifications
            if deliver_notifications(db) is False:
                failed_stages.append("notifications")
        except Exception:
            db.rollback()
            failed_stages.append("notifications")
            log.warning("Notification delivery pass failed")
        try:
            from app.services.refund_service import refund_unprinted_orders
            if refund_unprinted_orders(db) is False:
                failed_stages.append("auto_refunds")
        except Exception as exc:
            db.rollback()
            failed_stages.append("auto_refunds")
            log.warning("Unprinted order refund pass failed: %s", type(exc).__name__)
        try:
            from app.services.refund_service import refund_service
            if refund_service.reconcile_pending(db) is False:
                failed_stages.append("refunds")
        except Exception as exc:
            db.rollback()
            failed_stages.append("refunds")
            log.warning("Refund reconciliation pass failed: %s", type(exc).__name__)
        try:
            cleanup = cleanup_service.run_storage_cleanup(db)
            if cleanup and cleanup["failed_deletions"]:
                failed_stages.append("storage_cleanup")
            from app.services.storage_budget import cleanup_abandoned
            cleanup_abandoned(db)
        except Exception as exc:
            db.rollback()
            failed_stages.append("storage_cleanup")
            log.warning("Storage cleanup pass failed: %s", type(exc).__name__)
        from app.services.worker_health import record_worker_pass
        record_worker_pass(db, failed_stages)
        return not failed_stages

def main():
    log.info("Starting reconciliation worker...")
    interval = getattr(settings, "RECONCILE_INTERVAL_SECONDS", 15)
    while True:
        try:
            run_once()
        except Exception:
            log.warning("Unexpected error in reconciliation loop")
        time.sleep(interval)

if __name__ == "__main__":
    main()
