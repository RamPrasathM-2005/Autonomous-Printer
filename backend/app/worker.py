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
        try:
            from datetime import datetime, timezone
            from app.db.models.security_state import SecurityCounter, EmailChallenge, PrinterReleaseCode
            now = datetime.now(timezone.utc)
            for model in (SecurityCounter, EmailChallenge, PrinterReleaseCode):
                db.query(model).filter(model.expires_at < now).delete(synchronize_session=False)
            db.commit()
        except Exception:
            db.rollback()
            log.warning('Security state cleanup failed')
        try:
            from app.services.payment_service import payment_service
            payment_service.reconcile_pending(db)
        except Exception:
            db.rollback()
            log.warning("Payment reconciliation pass failed")
        try:
            from app.services.notification_service import deliver_notifications
            deliver_notifications(db)
        except Exception:
            db.rollback()
            log.warning("Notification delivery pass failed")
        try:
            from app.services.refund_service import refund_service
            refund_service.reconcile_pending(db)
        except Exception as exc:
            db.rollback()
            log.warning("Refund reconciliation pass failed: %s", type(exc).__name__)
        try:
            cleanup_service.run_storage_cleanup(db)
            from app.services.storage_budget import cleanup_abandoned
            cleanup_abandoned(db)
        except Exception as exc:
            db.rollback()
            log.warning("Storage cleanup pass failed: %s", type(exc).__name__)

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
